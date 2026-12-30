import XCTest
@testable import ImageOrganizer

@MainActor
final class OrganizerTests: TemporaryFolderTestCase {
    private var destination: URL { folder.appendingPathComponent("out", isDirectory: true) }
    private var indexURL: URL { folder.appendingPathComponent("support/index.json") }

    private func source(_ path: String, _ text: String, on day: Date = date(2024, 3, 7)) throws -> ImageRecord {
        let url = try write(text, to: "in/\(path)")
        return ImageRecord(url: url, sizeBytes: Int64(text.utf8.count), modificationDate: day,
                           sha256: try XCTUnwrap(ImageHasher.sha256(of: url)))
    }

    @discardableResult
    private func organize(_ records: [ImageRecord], groups: [DuplicateGroup] = [], keepersOnly: Bool = true) async -> Organizer {
        let organizer = Organizer(indexURL: indexURL)
        let settings = ScanSettings(destination: destination, copyKeepersOnly: keepersOnly)
        await organizer.organize(records: records, groups: groups, settings: settings)?.value
        return organizer
    }

    /// Relative path → contents for every regular file under a folder.
    private func contents(of root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let url = root.appendingPathComponent(path)
            if !url.hasDirectoryPath, let data = try? Data(contentsOf: url) { result[path] = String(decoding: data, as: UTF8.self) }
        }
        return result
    }

    private func photos() throws -> [String: String] {
        try contents(of: destination).filter { $0.key != "index.json" }
    }

    func testCopiesIntoDateFoldersAndLeavesSourcesUnchanged() async throws {
        let records = [try source("a.jpg", "one"), try source("b.jpg", "two", on: date(2023, 12, 1))]
        let before = try contents(of: folder.appendingPathComponent("in"))
        let organizer = await organize(records)
        XCTAssertNil(organizer.errorMessage)
        XCTAssertFalse(organizer.isCopying)
        XCTAssertEqual(try photos(), ["2024/03/07/a.jpg": "one", "2023/12/01/b.jpg": "two"])
        XCTAssertEqual(try contents(of: folder.appendingPathComponent("in")), before)
    }

    func testCulledDuplicatesAreExcludedOnlyWhenAsked() async throws {
        let keep = try source("a.jpg", "same"), cull = try source("b.jpg", "same")
        let group = DuplicateGroup(members: [keep, cull], kind: .exact, keeperID: keep.id)
        await organize([keep, cull], groups: [group])
        XCTAssertEqual(try photos().keys.sorted(), ["2024/03/07/a.jpg"])
        await organize([cull], groups: [group], keepersOnly: false)
        XCTAssertEqual(try photos().keys.sorted(), ["2024/03/07/a.jpg", "2024/03/07/b.jpg"])
    }

    func testDifferentPhotosWithTheSameNameAreBothKept() async throws {
        // Same size on purpose: size alone must never cause a skip.
        await organize([try source("x/a.jpg", "one"), try source("y/a.jpg", "two")])
        XCTAssertEqual(try photos(), ["2024/03/07/a.jpg": "one", "2024/03/07/a (2).jpg": "two"])
    }
}
