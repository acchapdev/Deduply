import XCTest
@testable import ImageOrganizer

@MainActor
final class GroupingTests: XCTestCase {
    private func groups(_ records: [ImageRecord], _ mode: DuplicateMode, threshold: Int = 6) -> [DuplicateGroup] {
        Scanner.group(records: records, settings: ScanSettings(mode: mode, perceptualThreshold: threshold))
    }

    private func names(_ group: DuplicateGroup?) -> Set<String> { Set(group?.members.map(\.fileName) ?? []) }

    func testExactModeGroupsOnlyMatchingSHA() {
        let result = groups([fakeRecord("a", sha: "x", dHash: 0), fakeRecord("b", sha: "x", dHash: .max),
                             fakeRecord("c", sha: "y", dHash: 0)], .exact)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(names(result.first), ["a", "b"])
        XCTAssertEqual(result.first?.kind, .exact)
    }

    func testUnreadableFilesAreNotExactDuplicates() {
        XCTAssertTrue(groups([fakeRecord("a"), fakeRecord("b")], .both).isEmpty)
    }

    func testPerceptualModeHonoursThreshold() {
        let records = [fakeRecord("a", sha: "x", dHash: 0), fakeRecord("b", sha: "y", dHash: 0b11_1111)]
        XCTAssertEqual(groups(records, .perceptual, threshold: 6).first?.kind, .perceptual)
        XCTAssertTrue(groups(records, .perceptual, threshold: 5).isEmpty)
    }

    func testNearMatchesAreTransitive() {
        // a–b and b–c are 6 bits apart, a–c is 12.
        let result = groups([fakeRecord("a", sha: "1", dHash: 0), fakeRecord("b", sha: "2", dHash: 0x3F),
                             fakeRecord("c", sha: "3", dHash: 0xFFF)], .perceptual)
        XCTAssertEqual(names(result.first), ["a", "b", "c"])
    }

    func testBothModeJoinsExactAndNearMatches() {
        // c has no perceptual hash, so only its SHA links it to a.
        let result = groups([fakeRecord("a", sha: "x", dHash: 0), fakeRecord("b", sha: "y", dHash: 1),
                             fakeRecord("c", sha: "x")], .both)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(names(result.first), ["a", "b", "c"])
    }

    func testLargestIsTheDefaultKeeperAndChoiceCanChange() throws {
        let small = fakeRecord("a", size: 10, sha: "1", dHash: 0), large = fakeRecord("b", size: 20, sha: "2", dHash: 0)
        var group = try XCTUnwrap(groups([small, large], .perceptual).first)
        XCTAssertEqual(group.keeper?.id, large.id)
        XCTAssertEqual(group.wastedBytes, 10)
        group.keeperID = small.id
        XCTAssertEqual(group.culled.map(\.id), [large.id])
    }

    func testFolderLayouts() {
        let day = date(2024, 3, 7)
        XCTAssertEqual(DateFolderLayout.yearMonthDay.folder(for: day), "2024/03/07")
        XCTAssertEqual(DateFolderLayout.yearMonth.folder(for: day), "2024/03")
        XCTAssertEqual(DateFolderLayout.flat.folder(for: day), "2024-03-07")
    }
}
