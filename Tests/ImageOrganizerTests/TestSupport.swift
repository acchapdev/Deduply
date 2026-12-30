import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import ImageOrganizer

/// A test case with its own temporary folder, removed afterwards.
class TemporaryFolderTestCase: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageOrganizerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func write(_ text: String, to path: String) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
}

func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

/// A record that exists only in memory, for grouping tests.
func fakeRecord(_ name: String, size: Int64 = 100, sha: String = "", dHash: UInt64? = nil) -> ImageRecord {
    ImageRecord(url: URL(fileURLWithPath: "/fake/\(name)"), sizeBytes: size, modificationDate: date(2024, 1, 1),
                sha256: sha, dHash: dHash ?? 0, hasPerceptualHash: dHash != nil)
}

/// Writes a grayscale PNG. `brightness` maps x and y in 0..<1 to 0...1.
func writePNG(to url: URL, width: Int, height: Int, properties: [CFString: Any] = [:],
              brightness: (Double, Double) -> Double) throws {
    var pixels = [UInt8](repeating: 0, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            pixels[y * width + x] = UInt8(255 * brightness(Double(x) / Double(width), Double(y) / Double(height)))
        }
    }
    let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
    let image = try XCTUnwrap(CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(output, image, properties as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(output))
}
