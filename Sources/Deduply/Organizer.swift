import Foundation
import SwiftUI

@MainActor
final class Organizer: ObservableObject {
    @Published var isCopying = false
    @Published var progressText = ""
    @Published var copied = 0
    @Published var skipped = 0
    @Published var library: [LibraryEntry] = []
    @Published var errorMessage: String?

    private var task: Task<Void, Never>?
    private let fm = FileManager.default

    /// Where the library index is stored. Tests pass a temporary location.
    let indexURL: URL

    /// An index from before the app was renamed, copied over on first launch.
    private let legacyIndexURL: URL?

    nonisolated static var defaultIndexURL: URL { supportIndex(in: "Deduply") }
    nonisolated static var defaultLegacyIndexURL: URL { supportIndex(in: "ImageOrganizer") }

    private nonisolated static func supportIndex(in folder: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("index.json")
    }

    init(indexURL: URL = Organizer.defaultIndexURL, legacyIndexURL: URL? = nil) {
        self.indexURL = indexURL
        self.legacyIndexURL = legacyIndexURL
    }

    /// Stops after the current file. The run itself clears `isCopying` once it
    /// has saved the index, so a new run can't overlap it.
    func cancel() { task?.cancel() }

    /// Copy-only: sources are never moved or deleted. Culled duplicates are
    /// excluded when `settings.copyKeepersOnly` is on; everything else is
    /// copied into `destination/YYYY/MM/DD/…` by capture (or file) date.
    @discardableResult
    func organize(records: [ImageRecord], groups: [DuplicateGroup], settings: ScanSettings) -> Task<Void, Never>? {
        guard !isCopying else { return nil }
        guard let dest = settings.destination else { errorMessage = "Pick a destination folder first."; return nil }
        // A remembered destination may be on a drive that isn't connected.
        // Don't create a new folder in its place.
        guard fm.fileExists(atPath: dest.path) else {
            errorMessage = "The destination isn't available: \(dest.path). Connect the drive or choose another folder."
            return nil
        }
        isCopying = true; copied = 0; skipped = 0; errorMessage = nil; progressText = ""
        let culledIDs: Set<UUID> = settings.copyKeepersOnly
            ? Set(groups.flatMap(\.culled).map(\.id)) : []
        let toCopy = records.filter { !culledIDs.contains($0.id) }
        let run = Task {
            var entries: [LibraryEntry] = []
            var claimed: Set<String> = []   // destination files already matched to a record in this run
            var problems: [String] = []
            do {
                for record in toCopy {
                    try Task.checkCancellation()
                    let folder = dest.appendingPathComponent(settings.layout.folder(for: record.bestDate), isDirectory: true)
                    let alreadyClaimed = claimed
                    // File work happens off the main actor.
                    let placed = try await Task.detached(priority: .userInitiated) {
                        try Self.place(record, in: folder, claimed: alreadyClaimed)
                    }.value
                    claimed.insert(placed.url.canonicalPath)
                    entries.append(record.toLibraryEntry(at: placed.url))
                    if placed.wasCopied { copied += 1 } else { skipped += 1 }
                    if (copied + skipped) % 20 == 0 { progressText = "Processed \(copied + skipped) of \(toCopy.count)…" }
                }
                progressText = "Done — copied \(copied), skipped \(skipped) already-present, \(culledIDs.count) culled duplicates excluded. Sources untouched."
            } catch is CancellationError {
                progressText = "Copy cancelled — partial results kept, sources untouched."
            } catch {
                progressText = "Copy stopped — partial results kept, sources untouched."
                problems.append(error.localizedDescription)
            }
            // Also after a cancel or failure, so files already copied are searchable.
            if !entries.isEmpty { problems += updateIndexes(with: entries, destination: dest) }
            errorMessage = problems.isEmpty ? nil : problems.joined(separator: "\n")
            isCopying = false
        }
        task = run
        return run
    }

    // MARK: - Placing files

    /// Copies a record into `folder`, or finds the identical file already there.
    /// Tries `name`, `name (2)`, `name (3)`…: an identical file is reused, a
    /// different one is stepped over, and the first free name gets the copy.
    /// Files in `claimed` belong to another record of this run and are stepped over.
    private nonisolated static func place(_ record: ImageRecord, in folder: URL,
                                          claimed: Set<String>) throws -> (url: URL, wasCopied: Bool) {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = (record.fileName as NSString).deletingPathExtension
        let ext = (record.fileName as NSString).pathExtension
        var target = folder.appendingPathComponent(record.fileName)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            if !claimed.contains(target.canonicalPath), isIdentical(target, to: record) { return (target, false) }
            target = folder.appendingPathComponent(ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)")
            n += 1
        }
        // Copy under a temporary name first, so an interrupted copy never
        // leaves a partial photo under its final name.
        let partial = folder.appendingPathComponent(".\(UUID().uuidString).partial")
        do {
            try fm.copyItem(at: record.url, to: partial)
            try fm.moveItem(at: partial, to: target)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        return (target, true)
    }

    /// Size is only a cheap first check; different photos can share a size.
    private nonisolated static func isIdentical(_ url: URL, to record: ImageRecord) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard !record.sha256.isEmpty,
              (attributes?[.size] as? NSNumber)?.int64Value == record.sizeBytes else { return false }
        return ImageHasher.sha256(of: url) == record.sha256
    }

    // MARK: - Index

    /// Merges entries into the library index and the destination's own
    /// `index.json`. Returns a message for each index that couldn't be saved.
    private func updateIndexes(with entries: [LibraryEntry], destination: URL) -> [String] {
        let destinationIndex = destination.appendingPathComponent("index.json")
        let root = destination.path.hasSuffix("/") ? destination.path : destination.path + "/"
        var problems: [String] = []
        var known: [LibraryEntry] = []

        // An index that exists but can't be read is left alone, not replaced.
        var writable: [URL] = []
        for url in [destinationIndex, indexURL] {
            do {
                known += try Self.readIndex(url).filter { url == indexURL || $0.url.path.hasPrefix(root) }
                writable.append(url)
            } catch {
                problems.append("Index not updated because the existing file can't be read: \(url.path)")
            }
        }

        let byPath = Dictionary((known + entries).map { ($0.url.path, $0) }, uniquingKeysWith: { $1 })
        library = byPath.values.sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.path < $1.url.path }
        for url in writable {
            do {
                let contents = url == indexURL ? library : library.filter { $0.url.path.hasPrefix(root) }
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(contents).write(to: url, options: .atomic)
            } catch {
                problems.append("Couldn't save the index at \(url.path): \(error.localizedDescription)")
            }
        }
        return problems
    }

    /// Empty when there is no index yet; throws when there is one but it can't be read.
    private static func readIndex(_ url: URL) throws -> [LibraryEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([LibraryEntry].self, from: Data(contentsOf: url))
    }

    /// Leaves the old file in place, and never replaces a newer index.
    private func copyLegacyIndexIfNeeded() throws {
        guard let legacyIndexURL, fm.fileExists(atPath: legacyIndexURL.path),
              !fm.fileExists(atPath: indexURL.path) else { return }
        try fm.createDirectory(at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: legacyIndexURL, to: indexURL)
    }

    func loadIndex() {
        do {
            try copyLegacyIndexIfNeeded()
            library = try Self.readIndex(indexURL)
        } catch { errorMessage = "Couldn't read the library index at \(indexURL.path): \(error.localizedDescription)" }
    }
}
