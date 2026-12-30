import XCTest
@testable import ImageOrganizer

final class NearMatchesTests: XCTestCase {
    /// The fast search must give the same groups as comparing every pair.
    func testGroupsMatchComparingEveryPairAtEveryThreshold() {
        var random = SeededRandom(state: 42)
        var hashes: [UInt64] = [0, .max]
        for _ in 0..<60 {
            let base = UInt64.random(in: .min ... .max, using: &random)
            hashes += [base, base]   // equal hashes too
            for flips in 1...17 {
                hashes.append((0..<64).shuffled(using: &random).prefix(flips).reduce(base) { $0 ^ (1 << UInt64($1)) })
            }
        }
        for threshold in 0...16 {
            var expected = UnionFind(count: hashes.count), actual = expected
            for a in hashes.indices {
                for b in hashes.indices.dropFirst(a + 1) where ImageHasher.hamming(hashes[a], hashes[b]) <= threshold {
                    expected.union(a, b)
                }
            }
            NearMatches.forEach(in: hashes, threshold: threshold) { actual.union($0, $1) }
            XCTAssertEqual(groups(&actual, hashes.count), groups(&expected, hashes.count), "threshold \(threshold)")
        }
    }

    private func groups(_ sets: inout UnionFind, _ count: Int) -> Set<[Int]> {
        var members: [Int: [Int]] = [:]
        for i in 0..<count { members[sets.find(i), default: []].append(i) }
        return Set(members.values)
    }
}

/// SplitMix64, so a failure is repeatable.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
