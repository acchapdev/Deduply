// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ImageOrganizer",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Image Organizer", targets: ["ImageOrganizer"])
    ],
    targets: [
        .executableTarget(name: "ImageOrganizer")
    ]
)
