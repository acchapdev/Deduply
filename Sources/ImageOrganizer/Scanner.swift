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

    func cancel() { task?.cancel(); isScanning = false; progressText = "" }

    func scan(settings: ScanSettings) {
        cancel()
        guard !settings.roots.isEmpty else { errorMessage = "Pick at least one folder first."; return }
        isScanning = true; records = []; groups = []; scannedCount = 0; foundCount = 0; errorMessage = nil
        let roots = settings.roots; let includeHidden = settings.includeHidden
        task = Task {
            do {
                var found: [ImageRecord] = []
                for root in roots {
                    try Task.checkCancellation()
                    progressText = "Walking \(root.path)…"
                    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
                    guard let enumerator = FileManager.default.enumerator(
                        at: root, includingPropertiesForKeys: Array(keys),
                        options: includeHidden ? [] : [.skipsHiddenFiles, .skipsPackageDescendants]
                    ) else { continue }
                    for case let url as URL in enumerator {
                        try Task.checkCancellation()
                        guard ImageHasher.imageExtensions.contains(url.pathExtension.lowercased()) else { continue }
                        let values = try? url.resourceValues(forKeys: keys)
                        guard values?.isRegularFile == true,
                              let size = values?.fileSize,
                              let modified = values?.contentModificationDate else { continue }
                        foundCount += 1
                        if foundCount % 25 == 0 { progressText = "Found \(foundCount) images…" }
                        let (w, h) = ImageHasher.pixelSize(of: url)
                        found.append(ImageRecord(url: url, sizeBytes: Int64(size),
                                                 modificationDate: modified,
                                                 captureDate: ImageHasher.captureDate(of: url),
                                                 pixelWidth: w, pixelHeight: h))
                    }
                }
                // Hash off the main actor.
                let hashed = await Task.detached(priority: .userInitiated) {
                    var out: [ImageRecord] = []
                    for var r in found {
                        r.sha256 = ImageHasher.sha256(of: r.url) ?? ""
                        if let h = ImageHasher.dHash(of: r.url) { r.dHash = h; r.hasPerceptualHash = true }
                        out.append(r)
                    }
                    return out
                }.value
                try Task.checkCancellation()
                records = hashed
                scannedCount = hashed.count
                progressText = "Grouping duplicates…"
                groups = Self.group(records: hashed, settings: settings)
                progressText = "Done — \(hashed.count) images, \(groups.count) duplicate groups."
                isScanning = false
            } catch is CancellationError {
                isScanning = false; progressText = "Scan cancelled."
            } catch {
                isScanning = false; errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Grouping (union-find)

    static func group(records: [ImageRecord], settings: ScanSettings) -> [DuplicateGroup] {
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
