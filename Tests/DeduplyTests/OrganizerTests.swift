import Combine
import XCTest
@testable import Deduply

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
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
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

    func testMissingDestinationIsReportedAndNotCreated() async throws {
        let organizer = Organizer(indexURL: indexURL)
        let run = organizer.organize(records: [try source("a.jpg", "one")], groups: [],
                                     settings: ScanSettings(destination: destination))
        XCTAssertNil(run)
        XCTAssertNotNil(organizer.errorMessage)
        XCTAssertFalse(organizer.isCopying)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testFormatMergesSpellings() throws {
        let formats = try ["a.JPEG", "b.jpg", "c.tiff", "d.CR3"].map { name in
            let record = try source(name, "x")
            return record.toLibraryEntry(at: record.url).format
        }
        XCTAssertEqual(formats, ["jpg", "jpg", "tif", "cr3"])
    }

    // MARK: Re-running

    func testRerunSkipsFilesAlreadyPresent() async throws {
        let records = [try source("x/a.jpg", "one"), try source("y/a.jpg", "two")]
        await organize(records)
        let first = try photos()
        let organizer = await organize(records)
        XCTAssertEqual(try photos(), first)
        XCTAssertEqual(organizer.copied, 0)
        XCTAssertEqual(organizer.skipped, 2)
    }

    func testIdenticalFilesInOneRunAreAllCopiedWhenNotCulling() async throws {
        let records = [try source("x/a.jpg", "same"), try source("y/a.jpg", "same")]
        for _ in 1...2 {
            await organize(records, keepersOnly: false)
            XCTAssertEqual(try photos(), ["2024/03/07/a.jpg": "same", "2024/03/07/a (2).jpg": "same"])
        }
    }

    // MARK: Index

    private func indexedNames(_ url: URL) throws -> [String] {
        try JSONDecoder().decode([LibraryEntry].self, from: Data(contentsOf: url)).map(\.fileName).sorted()
    }

    private var destinationIndex: URL { destination.appendingPathComponent("index.json") }

    func testIndexesKeepEarlierRunsWithoutRepeats() async throws {
        let a = try source("a.jpg", "one"), b = try source("b.jpg", "two")
        await organize([a])
        let organizer = await organize([a, b])
        XCTAssertEqual(try indexedNames(indexURL), ["a.jpg", "b.jpg"])
        XCTAssertEqual(try indexedNames(destinationIndex), ["a.jpg", "b.jpg"])
        XCTAssertEqual(organizer.library.count, 2)
    }

    func testSkippedFilesRestoreALostIndex() async throws {
        let a = try source("a.jpg", "one")
        await organize([a])
        try FileManager.default.removeItem(at: indexURL)
        try FileManager.default.removeItem(at: destinationIndex)
        await organize([a])
        XCTAssertEqual(try indexedNames(indexURL), ["a.jpg"])
    }

    func testDestinationIndexListsOnlyItsOwnFiles() async throws {
        await organize([try source("a.jpg", "one")])
        let other = folder.appendingPathComponent("out2", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        await Organizer(indexURL: indexURL).organize(records: [try source("b.jpg", "two")], groups: [],
                                                    settings: ScanSettings(destination: other))?.value
        XCTAssertEqual(try indexedNames(indexURL), ["a.jpg", "b.jpg"])
        XCTAssertEqual(try indexedNames(other.appendingPathComponent("index.json")), ["b.jpg"])
    }

    func testFailureStillIndexesFilesAlreadyCopied() async throws {
        let a = try source("a.jpg", "one"), missing = try source("b.jpg", "two")
        try FileManager.default.removeItem(at: missing.url)
        let organizer = await organize([a, missing])
        XCTAssertNotNil(organizer.errorMessage)
        XCTAssertFalse(organizer.isCopying)
        XCTAssertEqual(try indexedNames(indexURL), ["a.jpg"])
        XCTAssertEqual(try photos().keys.sorted(), ["2024/03/07/a.jpg"])   // no temporary file left
    }

    func testCancelStopsCopyingAndIndexesFilesAlreadyCopied() async throws {
        let records = try (1...5).map { try source("\($0).jpg", "photo \($0)") }
        let organizer = Organizer(indexURL: indexURL)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let observer = organizer.$copied.sink { if $0 == 1 { organizer.cancel() } }
        defer { observer.cancel() }
        await organizer.organize(records: records, groups: [], settings: ScanSettings(destination: destination))?.value
        XCTAssertFalse(organizer.isCopying)
        XCTAssertEqual(try photos().count, 1)
        XCTAssertEqual(try indexedNames(indexURL), ["1.jpg"])
    }

    func testIndexFromBeforeTheRenameIsCopiedOnce() async throws {
        await organize([try source("a.jpg", "one")])
        let legacy = folder.appendingPathComponent("old/index.json")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: indexURL, to: legacy)

        let organizer = Organizer(indexURL: indexURL, legacyIndexURL: legacy)
        organizer.loadIndex()
        XCTAssertEqual(organizer.library.map(\.fileName), ["a.jpg"])
        XCTAssertEqual(try indexedNames(indexURL), ["a.jpg"])
        XCTAssertEqual(try indexedNames(legacy), ["a.jpg"])

        // A newer index is never replaced by the old one.
        _ = try write("[]", to: "support/index.json")
        organizer.loadIndex()
        XCTAssertTrue(organizer.library.isEmpty)
    }

    func testUnreadableIndexesAreNeverOverwritten() async throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        _ = try write("not ours", to: "out/index.json")
        _ = try write("damaged", to: "support/index.json")
        let organizer = await organize([try source("a.jpg", "one")])
        XCTAssertNotNil(organizer.errorMessage)
        XCTAssertEqual(try photos().count, 1)
        XCTAssertEqual(try String(contentsOf: destinationIndex, encoding: .utf8), "not ours")
        XCTAssertEqual(try String(contentsOf: indexURL, encoding: .utf8), "damaged")
    }
}
