import XCTest
import ImageIO
@testable import ImageOrganizer

final class ImageHasherTests: TemporaryFolderTestCase {
    private func wave(_ x: Double, _ y: Double) -> Double { 0.5 + 0.5 * sin(x * 9 + y * 5) }

    func testSHA256MatchesKnownValue() throws {
        let url = try write("abc", to: "abc.jpg")
        XCTAssertEqual(ImageHasher.sha256(of: url), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertNil(ImageHasher.sha256(of: folder.appendingPathComponent("missing.jpg")))
    }

    func testResizedCopyHashesCloseAndDifferentImageDoesNot() throws {
        let original = folder.appendingPathComponent("a.png"), resized = folder.appendingPathComponent("b.png")
        let mirrored = folder.appendingPathComponent("c.png")
        try writePNG(to: original, width: 360, height: 320, brightness: wave)
        try writePNG(to: resized, width: 180, height: 160, brightness: wave)
        try writePNG(to: mirrored, width: 360, height: 320) { x, y in 1 - self.wave(x, y) }
        let hash = try XCTUnwrap(ImageHasher.dHash(of: original))
        XCTAssertLessThanOrEqual(ImageHasher.hamming(hash, try XCTUnwrap(ImageHasher.dHash(of: resized))), 6)
        XCTAssertGreaterThan(ImageHasher.hamming(hash, try XCTUnwrap(ImageHasher.dHash(of: mirrored))), 16)
    }

    func testReadsPixelSizeAndCaptureDate() throws {
        let url = folder.appendingPathComponent("a.png")
        let exif = [kCGImagePropertyExifDateTimeOriginal: "2021:05:06 12:00:00"]
        try writePNG(to: url, width: 30, height: 20, properties: [kCGImagePropertyExifDictionary: exif], brightness: wave)
        XCTAssertEqual(ImageHasher.captureDate(of: url), date(2021, 5, 6))
        XCTAssertTrue(ImageHasher.pixelSize(of: url) == (30, 20))
    }

    func testFlatImagesHaveNoPerceptualHash() throws {
        for (name, level) in [("black", 0.0), ("grey", 0.5), ("white", 1.0)] {
            let url = folder.appendingPathComponent("\(name).png")
            try writePNG(to: url, width: 90, height: 80) { _, _ in level }
            XCTAssertNil(ImageHasher.dHash(of: url), name)
        }
    }

    func testLowContrastImageStillHasAPerceptualHash() throws {
        let url = folder.appendingPathComponent("fog.png")
        try writePNG(to: url, width: 90, height: 80) { x, y in 0.5 + 0.1 * (self.wave(x, y) - 0.5) }
        XCTAssertNotNil(ImageHasher.dHash(of: url))
    }

    func testThumbnailIsSmallAndRotated() throws {
        let url = folder.appendingPathComponent("a.png")
        // Orientation 6: stored on its side, shown as portrait.
        try writePNG(to: url, width: 800, height: 400, properties: [kCGImagePropertyOrientation: 6], brightness: wave)
        let thumbnail = try XCTUnwrap(ImageHasher.thumbnail(of: url, maxPixelSize: 100))
        XCTAssertEqual([thumbnail.width, thumbnail.height], [50, 100])
    }

    func testNonImageHasNoPerceptualHash() throws {
        XCTAssertNil(ImageHasher.dHash(of: try write("not an image", to: "a.jpg")))
    }
}
