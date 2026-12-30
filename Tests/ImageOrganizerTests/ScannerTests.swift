import Combine
import XCTest
@testable import ImageOrganizer

@MainActor
final class ScannerTests: TemporaryFolderTestCase {
    private let scanner = Scanner()

    private func scan(_ settings: ScanSettings) async -> [String] {
        await scanner.scan(settings: settings)?.value
        XCTAssertFalse(scanner.isScanning)
        return scanner.records.map(\.fileName).sorted()
    }

    func testFindsHashesAndGroupsImages() async throws {
        _ = try write("same", to: "a.jpg")
        _ = try write("same", to: "sub/b.JPG")
        _ = try write("other", to: "c.png")
        _ = try write("same", to: "notes.txt")
        _ = try write("same", to: ".hidden.jpg")
        let names = await scan(ScanSettings(roots: [folder]))
        XCTAssertEqual(names, ["a.jpg", "b.JPG", "c.png"])
        XCTAssertEqual(scanner.scannedCount, 3)
        XCTAssertEqual(scanner.groups.count, 1)
        XCTAssertEqual(Set(scanner.groups[0].members.map(\.fileName)), ["a.jpg", "b.JPG"])
    }

    func testEachFileGetsItsOwnHashes() async throws {
        for i in 1...50 { _ = try write("photo \(i)", to: "\(i).jpg") }
        _ = await scan(ScanSettings(roots: [folder]))
        XCTAssertEqual(scanner.records.count, 50)
        for record in scanner.records { XCTAssertEqual(record.sha256, ImageHasher.sha256(of: record.url)) }
    }

    func testIncludesHiddenFilesWhenAsked() async throws {
        _ = try write("x", to: ".hidden.jpg")
        let names = await scan(ScanSettings(roots: [folder], includeHidden: true))
        XCTAssertEqual(names, [".hidden.jpg"])
    }

    func testSkipsDestinationInsideScannedFolder() async throws {
        _ = try write("x", to: "a.jpg")
        _ = try write("x", to: "out/2024/a.jpg")
        _ = try write("y", to: "outside/b.jpg")   // shares a prefix with "out"
        let destination = folder.appendingPathComponent("out", isDirectory: true)
        let names = await scan(ScanSettings(roots: [folder], destination: destination))
        XCTAssertEqual(names, ["a.jpg", "b.jpg"])
    }

    func testScansDestinationWhenItIsChosenAsAFolder() async throws {
        _ = try write("x", to: "a.jpg")
        let names = await scan(ScanSettings(roots: [folder], destination: folder))
        XCTAssertEqual(names, ["a.jpg"])
    }

    func testOverlappingFoldersDoNotMakeAFileItsOwnDuplicate() async throws {
        _ = try write("x", to: "sub/a.jpg")
        let names = await scan(ScanSettings(roots: [folder, folder.appendingPathComponent("sub", isDirectory: true)]))
        XCTAssertEqual(names, ["a.jpg"])
        XCTAssertTrue(scanner.groups.isEmpty)
    }

    func testCancelStopsHashingAndScannerCanBeReused() async throws {
        for i in 1...60 { _ = try write("photo \(i)", to: "\(i).jpg") }
        let scanner = self.scanner
        let observer = scanner.$progressText.sink { if $0.hasPrefix("Hashing") { scanner.cancel() } }
        let names = await scan(ScanSettings(roots: [folder]))
        observer.cancel()
        XCTAssertEqual(names, [])
        XCTAssertLessThan(scanner.scannedCount, 60)
        XCTAssertEqual(scanner.progressText, "Scan cancelled.")
        let again = await scan(ScanSettings(roots: [folder]))
        XCTAssertEqual(again.count, 60)
    }
}
