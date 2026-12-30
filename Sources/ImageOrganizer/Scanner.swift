import Foundation
import SwiftUI

@MainActor
final class Scanner: ObservableObject {
    @Published var records: [ImageRecord] = []
    @Published var groups: [DuplicateGroup] = []
    @Published var isScanning = false
    @Published var progressText = ""
    @Published var scannedCount = 0
    @Published var foundCount = 0
    @Published var errorMessage: String?

    private var task: Task<Void, Never>?

    /// Stops after the current file. The scan itself clears `isScanning`, so a
    /// new scan can't overlap it.
    func cancel() {
        guard isScanning else { return }
        task?.cancel()
        progressText = "Cancelling…"
    }

    @discardableResult
    func scan(settings: ScanSettings) -> Task<Void, Never>? {
        guard !isScanning else { return nil }
        guard !settings.roots.isEmpty else { errorMessage = "Pick at least one folder first."; return nil }
        isScanning = true; records = []; groups = []; scannedCount = 0; foundCount = 0; errorMessage = nil
        progressText = "Looking for images…"
        let run = Task {
            do {
                let result = try await Self.analyze(settings: settings) { self.show($0) }
                records = result.records
                groups = result.groups
                foundCount = records.count
                scannedCount = records.count
                progressText = "Done — \(records.count) images, \(groups.count) duplicate groups."
                    + (result.skippedDestination ? " The destination folder was skipped." : "")
            } catch is CancellationError {
                progressText = "Scan cancelled."
            } catch {
                progressText = ""
                errorMessage = error.localizedDescription
            }
            isScanning = false
        }
        task = run
        return run
    }

    // MARK: - Progress

    private enum Progress: Sendable {
        case found(Int)
        case hashed(Int, of: Int)
        case grouping
    }

    private func show(_ progress: Progress) {
        guard task?.isCancelled != true else { return }   // keep "Cancelling…" on screen
        switch progress {
        case .found(let count):
            foundCount = count
            progressText = "Found \(count) images…"
        case .hashed(let count, let total):
            foundCount = total
            scannedCount = count
            progressText = "Hashing \(count) of \(total)…"
        case .grouping:
            progressText = "Grouping duplicates…"
        }
    }

    // MARK: - Scanning (off the main actor)

    private struct ScanResult: Sendable {
        var records: [ImageRecord]
        var groups: [DuplicateGroup]
        var skippedDestination: Bool
    }

    /// Walks, hashes and groups. `nonisolated` and `async`, so it runs off the
    /// main actor while still being cancelled along with the calling task.
    private nonisolated static func analyze(
        settings: ScanSettings, report: @escaping @MainActor @Sendable (Progress) -> Void
    ) async throws -> ScanResult {
        #if DEBUG
        dispatchPrecondition(condition: .notOnQueue(.main))
        #endif
        var (records, skippedDestination) = try await findImages(settings: settings, report: report)

        try await hash(&records, report: report)
        try Task.checkCancellation()
        await report(.grouping)
        let groups = group(records: records, settings: settings)
        try Task.checkCancellation()   // `group` stops early when cancelled
        return ScanResult(records: records, groups: groups, skippedDestination: skippedDestination)
    }

    /// Fills in both hashes, a few files at a time. The limit keeps memory in
    /// check (each photo is decoded in full) and avoids flooding a NAS.
    private nonisolated static func hash(
        _ records: inout [ImageRecord], report: @MainActor @Sendable (Progress) -> Void
    ) async throws {
        let maxConcurrent = 4
        let urls = records.map(\.url)
        await report(.hashed(0, of: urls.count))
        try await withThrowingTaskGroup(of: (index: Int, sha256: String?, dHash: UInt64?).self) { group in
            var next = 0
            func startNext() {
                guard next < urls.count else { return }
                let index = next, url = urls[next]
                next += 1
                group.addTask {
                    try Task.checkCancellation()
                    return autoreleasepool { (index, ImageHasher.sha256(of: url), ImageHasher.dHash(of: url)) }
                }
            }
            for _ in 0..<maxConcurrent { startNext() }
            var done = 0
            while let result = try await group.next() {
                records[result.index].sha256 = result.sha256 ?? ""
                if let dHash = result.dHash {
                    records[result.index].dHash = dHash
                    records[result.index].hasPerceptualHash = true
                }
                done += 1
                if done % 10 == 0 { await report(.hashed(done, of: urls.count)) }
                startNext()
            }
        }
    }

    /// Every image under the roots, once each even if roots overlap. A
    /// destination inside a root is skipped, as it holds copies made by this
    /// app; a destination that is itself a root was chosen on purpose.
    private nonisolated static func findImages(
        settings: ScanSettings, report: @MainActor @Sendable (Progress) -> Void
    ) async throws -> (records: [ImageRecord], skippedDestination: Bool) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let destination = settings.destination?.canonicalPath
        var found: [ImageRecord] = []
        var seen: Set<String> = []
        var skippedDestination = false

        for root in settings.roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: Array(keys),
                options: settings.includeHidden ? [] : [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            while let url = enumerator.nextObject() as? URL {
                try Task.checkCancellation()
                let values = try? url.resourceValues(forKeys: keys)
                if values?.isDirectory == true {
                    if let destination, url.canonicalPath == destination {
                        enumerator.skipDescendants()
                        skippedDestination = true
                    }
                    continue
                }
                guard ImageHasher.imageExtensions.contains(url.pathExtension.lowercased()),
                      values?.isRegularFile == true,
                      let size = values?.fileSize,
                      let modified = values?.contentModificationDate,
                      seen.insert(url.canonicalPath).inserted else { continue }
                autoreleasepool {
                    let (width, height) = ImageHasher.pixelSize(of: url)
                    found.append(ImageRecord(url: url, sizeBytes: Int64(size), modificationDate: modified,
                                             captureDate: ImageHasher.captureDate(of: url),
                                             pixelWidth: width, pixelHeight: height))
                }
                if found.count % 25 == 0 { await report(.found(found.count)) }
            }
        }
        return (found, skippedDestination)
    }

    // MARK: - Grouping (union-find)

    nonisolated static func group(records: [ImageRecord], settings: ScanSettings) -> [DuplicateGroup] {
        var sets = UnionFind(count: records.count)
        if settings.mode != .perceptual {
            var firstIndex: [String: Int] = [:]
            for (i, record) in records.enumerated() where !record.sha256.isEmpty {
                if let first = firstIndex[record.sha256] { sets.union(first, i) }
                else { firstIndex[record.sha256] = i }
            }
        }
        if settings.mode != .exact {
            let hashed = records.indices.filter { records[$0].hasPerceptualHash }
            NearMatches.forEach(in: hashed.map { records[$0].dHash }, threshold: settings.perceptualThreshold) {
                sets.union(hashed[$0], hashed[$1])
            }
        }
        var buckets: [Int: [ImageRecord]] = [:]
        for (i, r) in records.enumerated() { buckets[sets.find(i), default: []].append(r) }
        return buckets.values.filter { $0.count > 1 }.map { members in
            let sorted = members.sorted { // keeper suggestion: largest, then earliest path
                $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.path < $1.path
            }
            let allSameHash = Set(sorted.map(\.sha256).filter { !$0.isEmpty }).count <= 1 && !sorted[0].sha256.isEmpty
            return DuplicateGroup(members: sorted, kind: allSameHash ? .exact : .perceptual, keeperID: sorted.first?.id)
        }.sorted { $0.wastedBytes > $1.wastedBytes }
    }
}
