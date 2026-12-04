// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ReaderCorePackages",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SigmaCore", targets: ["SigmaCore"]),
        .library(name: "SourceCore", targets: ["SourceCore"])
    ],
    targets: [
        .target(name: "SigmaCore"),
        .target(name: "SourceCore", dependencies: ["SigmaCore"]),
        .testTarget(name: "SourceCoreTests", dependencies: ["SourceCore", "SigmaCore"])
    ]
)
