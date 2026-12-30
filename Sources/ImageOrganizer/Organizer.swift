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

    nonisolated static var defaultIndexURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ImageOrganizer", isDirectory: true)
            .appendingPathComponent("index.json")
    }

    init(indexURL: URL = Organizer.defaultIndexURL) {
        self.indexURL = indexURL
        try? fm.createDirectory(at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func cancel() { task?.cancel(); isCopying = false }

    /// Copy-only: sources are never moved or deleted. Culled duplicates are
    /// excluded when `settings.copyKeepersOnly` is on; everything else is
    /// copied into `destination/YYYY/MM/DD/…` by capture (or file) date.
    @discardableResult
    func organize(records: [ImageRecord], groups: [DuplicateGroup], settings: ScanSettings) -> Task<Void, Never>? {
        guard let dest = settings.destination else { errorMessage = "Pick a destination folder first."; return nil }
        cancel()
        isCopying = true; copied = 0; skipped = 0; errorMessage = nil
        let culledIDs: Set<UUID> = settings.copyKeepersOnly
            ? Set(groups.flatMap(\.culled).map(\.id)) : []
        let toCopy = records.filter { !culledIDs.contains($0.id) }
        let run = Task {
            do {
                var entries: [LibraryEntry] = []
                for record in toCopy {
                    try Task.checkCancellation()
                    let folder = dest.appendingPathComponent(settings.layout.folder(for: record.bestDate), isDirectory: true)
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = uniqueTarget(in: folder, for: record)
                    if fm.fileExists(atPath: target.path) {
                        // Same name already there: skip if same size (already copied).
                        let attrs = try? fm.attributesOfItem(atPath: target.path)
                        if (attrs?[.size] as? NSNumber)?.int64Value == record.sizeBytes {
                            skipped += 1; continue
                        }
                    }
                    try fm.copyItem(at: record.url, to: target)
                    copied += 1
                    entries.append(record.toLibraryEntry(at: target))
                    if copied % 20 == 0 { progressText = "Copied \(copied) of \(toCopy.count)…" }
                }
                library = entries.sorted { $0.date > $1.date }
                saveIndex(entries)
                // Also drop a searchable copy of the index beside the photos.
                try? fm.copyItem(at: indexURL, to: dest.appendingPathComponent("index.json"))
                progressText = "Done — copied \(copied), skipped \(skipped) already-present, \(culledIDs.count) culled duplicates excluded. Sources untouched."
                isCopying = false
            } catch is CancellationError {
                isCopying = false; progressText = "Copy cancelled — partial results kept, sources untouched."
            } catch {
                isCopying = false; errorMessage = error.localizedDescription
            }
        }
        task = run
        return run
    }

    private func uniqueTarget(in folder: URL, for record: ImageRecord) -> URL {
        let name = record.fileName
        var candidate = folder.appendingPathComponent(name)
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        repeat {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)")
            n += 1
        } while fm.fileExists(atPath: candidate.path)
        return candidate
    }

    func saveIndex(_ entries: [LibraryEntry]) {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: indexURL, options: .atomic) }
    }

    func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let entries = try? JSONDecoder().decode([LibraryEntry].self, from: data) else { return }
        library = entries
    }
}
