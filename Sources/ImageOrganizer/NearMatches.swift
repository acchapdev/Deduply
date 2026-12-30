/// Disjoint sets of indices, used to merge matching images into groups.
struct UnionFind {
    private var parent: [Int]

    init(count: Int) { parent = Array(0..<count) }

    mutating func find(_ index: Int) -> Int {
        var i = index
        while parent[i] != i {
            parent[i] = parent[parent[i]]
            i = parent[i]
        }
        return i
    }

    mutating func union(_ a: Int, _ b: Int) {
        let (rootA, rootB) = (find(a), find(b))
        if rootA != rootB { parent[rootB] = rootA }
    }
}

enum NearMatches {
    /// Calls `match` with index pairs that link every two hashes within
    /// `threshold` bits of each other. Equal hashes are linked through their
    /// first occurrence, so not every matching pair is reported, but the
    /// resulting groups are the same as comparing everything with everything.
    /// Stops early if the task is cancelled.
    static func forEach(in hashes: [UInt64], threshold: Int, match: (Int, Int) -> Void) {
        var firstIndex: [UInt64: Int] = [:]
        var unique: [(hash: UInt64, index: Int)] = []
        for (i, hash) in hashes.enumerated() {
            if let first = firstIndex[hash] { match(first, i) }
            else { firstIndex[hash] = i; unique.append((hash, i)) }
        }
        guard threshold > 0 else { return }

        func compare(_ candidates: [(hash: UInt64, index: Int)]) {
            for a in candidates.indices {
                if Task.isCancelled { return }
                for b in (a + 1)..<candidates.count
                where (candidates[a].hash ^ candidates[b].hash).nonzeroBitCount <= threshold {
                    match(candidates[a].index, candidates[b].index)
                }
            }
        }

        // Cut each hash into threshold + 1 bands. Two hashes that differ in at
        // most `threshold` bits must agree on at least one whole band, so only
        // hashes sharing a band need comparing. Above 12 the bands are too
        // short to narrow anything down.
        guard threshold <= 12 else { compare(unique); return }
        let bands = threshold + 1
        for band in 0..<bands {
            let low = band * 64 / bands, high = (band + 1) * 64 / bands
            let mask: UInt64 = (1 << UInt64(high - low)) - 1
            for candidates in Dictionary(grouping: unique, by: { ($0.hash >> UInt64(low)) & mask }).values {
                compare(candidates)
            }
        }
    }
}
