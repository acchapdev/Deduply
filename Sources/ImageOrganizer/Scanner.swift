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

        for i in records.indices {
            try Task.checkCancellation()
            if i % 10 == 0 { await report(.hashed(i, of: records.count)) }
            autoreleasepool {
                records[i].sha256 = ImageHasher.sha256(of: records[i].url) ?? ""
                if let hash = ImageHasher.dHash(of: records[i].url) {
                    records[i].dHash = hash
                    records[i].hasPerceptualHash = true
                }
            }
        }

        try Task.checkCancellation()
        await report(.grouping)
        let groups = group(records: records, settings: settings)
        try Task.checkCancellation()   // `group` stops early when cancelled
        return ScanResult(records: records, groups: groups, skippedDestination: skippedDestination)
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
        var parent = Array(0..<records.count)
        func find(_ x: Int) -> Int { parent[x] == x ? x : { parent[x] = find(parent[x]); return parent[x] }() }
        func union(_ a: Int, _ b: Int) { let (ra, rb) = (find(a), find(b)); if ra != rb { parent[rb] = ra } }

        var exactPairs = Set<[Int]>()
        if settings.mode != .perceptual {
            var byHash: [String: [Int]] = [:]
            for (i, r) in records.enumerated() where !r.sha256.isEmpty { byHash[r.sha256, default: []].append(i) }
            for indices in byHash.values where indices.count > 1 {
                for j in indices.dropFirst() { union(indices[0], j); exactPairs.insert([indices[0], j].sorted()) }
            }
        }
        if settings.mode != .exact {
            // O(n²) Hamming comparison — fine for thousands of photos; for
            // 100k+ files add a first-16-bits blocking pass here first.
            let hashed = records.indices.filter { records[$0].hasPerceptualHash }
            for aPos in hashed.indices {
                if Task.isCancelled { break }
                for bPos in hashed.indices.dropFirst(aPos + 1) {
                    let a = hashed[aPos], b = hashed[bPos]
                    if ImageHasher.hamming(records[a].dHash, records[b].dHash) <= settings.perceptualThreshold {
                        union(a, b)
                    }
                }
            }
        }
        var buckets: [Int: [ImageRecord]] = [:]
        for (i, r) in records.enumerated() { buckets[find(i), default: []].append(r) }
        return buckets.values.filter { $0.count > 1 }.map { members in
            let sorted = members.sorted { // keeper suggestion: largest, then earliest path
                $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.path < $1.path
            }
            let allSameHash = Set(sorted.map(\.sha256).filter { !$0.isEmpty }).count <= 1 && !sorted[0].sha256.isEmpty
            return DuplicateGroup(members: sorted, kind: allSameHash ? .exact : .perceptual, keeperID: sorted.first?.id)
        }.sorted { $0.wastedBytes > $1.wastedBytes }
    }
}
