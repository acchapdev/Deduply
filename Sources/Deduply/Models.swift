import Foundation

enum DuplicateMode: String, CaseIterable, Identifiable, Codable {
    case exact = "Exact only (SHA-256)"
    case perceptual = "Near-duplicates only (perceptual hash)"
    case both = "Both"
    var id: String { rawValue }
}

enum DateFolderLayout: String, CaseIterable, Identifiable, Codable {
    case yearMonthDay = "YYYY / MM / DD"
    case yearMonth = "YYYY / MM"
    case flat = "YYYY-MM-DD (flat)"
    var id: String { rawValue }

    func folder(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let y = String(format: "%04d", c.year ?? 0)
        let m = String(format: "%02d", c.month ?? 1)
        let d = String(format: "%02d", c.day ?? 1)
        switch self {
        case .yearMonthDay: return "\(y)/\(m)/\(d)"
        case .yearMonth: return "\(y)/\(m)"
        case .flat: return y + "-" + m + "-" + d
        }
    }
}

struct ScanSettings: Codable {
    var roots: [URL] = []
    var destination: URL? = nil
    var mode: DuplicateMode = .both
    var perceptualThreshold: Int = 6   // max Hamming distance, 0...64
    var layout: DateFolderLayout = .yearMonthDay
    var copyKeepersOnly: Bool = true   // when organizing, skip culled duplicates
    var includeHidden: Bool = false
}

struct ImageRecord: Identifiable, Hashable, Codable {
    var id = UUID()
    var url: URL
    var fileName: String { url.lastPathComponent }
    var path: String { url.path }
    var fileExtension: String { url.pathExtension.lowercased() }
    var sizeBytes: Int64
    var modificationDate: Date
    var captureDate: Date?          // EXIF DateTimeOriginal, else nil
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
    var sha256: String = ""
    var dHash: UInt64 = 0
    var hasPerceptualHash: Bool = false

    /// Date used for organizing and display: EXIF capture date first.
    var bestDate: Date { captureDate ?? modificationDate }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

struct DuplicateGroup: Identifiable {
    let id = UUID()
    var members: [ImageRecord]      // sorted: keeper suggestion first
    var kind: GroupKind
    var keeperID: UUID?             // nil = not decided; default = first member

    enum GroupKind: String { case exact, perceptual, mixed }

    var keeper: ImageRecord? {
        if let keeperID, let found = members.first(where: { $0.id == keeperID }) { return found }
        return members.first
    }
    var culled: [ImageRecord] {
        guard let keeper else { return [] }
        return members.filter { $0.id != keeper.id }
    }
    var wastedBytes: Int64 { culled.reduce(0) { $0 + $1.sizeBytes } }
    var isExact: Bool { kind == .exact }
}

struct LibraryEntry: Identifiable, Codable {
    var id = UUID()
    var url: URL
    var fileName: String
    var date: Date
    var sizeBytes: Int64
    var pixelWidth: Int
    var pixelHeight: Int
    var sha256: String
    var dHash: UInt64

    /// Lowercase file extension, with alternative spellings merged.
    var format: String {
        switch url.pathExtension.lowercased() {
        case "jpeg": return "jpg"
        case "tiff": return "tif"
        case let other: return other
        }
    }
}

extension ImageRecord {
    func toLibraryEntry(at url: URL) -> LibraryEntry {
        LibraryEntry(url: url, fileName: url.lastPathComponent, date: bestDate,
                     sizeBytes: sizeBytes, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                     sha256: sha256, dHash: dHash)
    }
}

extension URL {
    /// The path as stored on disk, so names differing only in case compare
    /// equal on case-insensitive volumes. Falls back to `path`.
    var canonicalPath: String {
        (try? resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? path
    }
}
