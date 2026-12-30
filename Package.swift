// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Deduply",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Deduply", targets: ["Deduply"])
    ],
    targets: [
        .executableTarget(name: "Deduply"),
        .testTarget(name: "DeduplyTests", dependencies: ["Deduply"])
    ]
)
