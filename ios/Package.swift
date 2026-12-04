// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ReaderCorePackages",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SigmaCore", targets: ["SigmaCore"]),
        .library(name: "SourceCore", targets: ["SourceCore"]),
        .library(name: "StorageCore", targets: ["StorageCore"]),
        .library(name: "NetworkCore", targets: ["NetworkCore"]),
        .library(name: "RuleEngine", targets: ["RuleEngine"])
    ],
    dependencies: [.package(url: "https://github.com/tid-kijyun/Kanna.git", exact: "6.0.0")],
    targets: [
        .target(name: "SigmaCore"),
        .target(name: "SourceCore", dependencies: ["SigmaCore"]),
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3", providers: [.brew(["sqlite3"]), .apt(["libsqlite3-dev"])]),
        .target(name: "StorageCore", dependencies: ["CSQLite", "SourceCore", "SigmaCore"]),
        .target(name: "NetworkCore"),
        .target(name: "RuleEngine", dependencies: ["SigmaCore", .product(name: "Kanna", package: "Kanna")]),
        .testTarget(name: "RuleEngineTests", dependencies: ["RuleEngine"]),
        .testTarget(name: "SourceCoreTests", dependencies: ["SourceCore", "SigmaCore"]),
        .testTarget(name: "StorageCoreTests", dependencies: ["StorageCore", "SourceCore", "SigmaCore"]),
        .testTarget(name: "NetworkCoreTests", dependencies: ["NetworkCore"])
    ]
)
