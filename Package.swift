// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ImageOrganizer",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Image Organizer", targets: ["ImageOrganizer"])
    ],
    targets: [
        .executableTarget(name: "ImageOrganizer"),
        .testTarget(name: "ImageOrganizerTests", dependencies: ["ImageOrganizer"])
    ]
)
