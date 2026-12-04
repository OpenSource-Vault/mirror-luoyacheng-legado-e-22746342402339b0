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
        .library(name: "RuleEngine", targets: ["RuleEngine"]),
        .library(name: "JavaScriptRuntime", targets: ["JavaScriptRuntime"]),
        .library(name: "JavaScriptBridge", targets: ["JavaScriptBridge"]),
        .library(name: "JavaCompat", targets: ["JavaCompat"]),
        .library(name: "ScriptContextCore", targets: ["ScriptContextCore"]),
        .library(name: "ScriptNetworkCore", targets: ["ScriptNetworkCore"]),
        .library(name: "WebLoginCore", targets: ["WebLoginCore"]),
        .library(name: "BookSearchCore", targets: ["BookSearchCore"]),
        .library(name: "ContentCore", targets: ["ContentCore"]),
        .library(name: "TypographyCore", targets: ["TypographyCore"])
    ],
    dependencies: [.package(url: "https://github.com/tid-kijyun/Kanna.git", exact: "6.0.0"),
        .package(url: "https://github.com/zqqf16/QuickJS-Swift.git", revision: "50eb132d6bc89736f478cf8336948fb62133a264")],
    targets: [
        .target(name: "SigmaCore"),
        .target(name: "SourceCore", dependencies: ["SigmaCore"]),
        .systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "StorageCore", dependencies: ["CSQLite", "SourceCore", "SigmaCore"]),
        .target(name: "NetworkCore"),
        .target(name: "ContentCore", dependencies: ["SigmaCore","SourceCore","NetworkCore","BookSearchCore","RuleEngine",.product(name: "Kanna",package:"Kanna")]),
        .target(name: "TypographyCore"),
        .testTarget(name: "ContentCoreTests", dependencies: ["ContentCore","SourceCore","SigmaCore","NetworkCore","BookSearchCore"]),
        .testTarget(name: "TypographyCoreTests", dependencies: ["TypographyCore"]),
        .target(name: "BookSearchCore", dependencies: ["SigmaCore","SourceCore","NetworkCore","RuleEngine"]),
        .testTarget(name: "BookSearchCoreTests", dependencies: ["BookSearchCore","SourceCore","NetworkCore","SigmaCore"]),
        .target(name: "WebLoginCore", dependencies: ["NetworkCore", "SourceCore", "SigmaCore"]),
        .testTarget(name: "WebLoginCoreTests", dependencies: ["WebLoginCore", "NetworkCore", "SourceCore"]),
        .target(name: "JavaCompat"),
        .target(name: "ScriptContextCore", dependencies: ["SigmaCore", "JavaScriptRuntime", "JavaScriptBridge", "StorageCore"]),
        .target(name: "ScriptNetworkCore", dependencies: ["ScriptContextCore", "JavaScriptRuntime", "NetworkCore", "RuleEngine", "SigmaCore"]),
        .testTarget(name: "ScriptIntegrationTests", dependencies: ["ScriptContextCore", "ScriptNetworkCore", "JavaScriptRuntime", "SigmaCore", "NetworkCore", "StorageCore"]),
        .target(name: "JavaScriptRuntime", dependencies: ["SigmaCore", .product(name: "QuickJS", package: "QuickJS-Swift")]),
        .target(name: "JavaScriptBridge", dependencies: ["JavaScriptRuntime", "JavaCompat", "SigmaCore"]),
        .testTarget(name: "JavaScriptBridgeTests", dependencies: ["JavaScriptBridge", "JavaScriptRuntime", "JavaCompat", "SigmaCore"]),
        .target(name: "RuleEngine", dependencies: ["SigmaCore", "NetworkCore", .product(name: "Kanna", package: "Kanna")]),
        .testTarget(name: "RuleEngineTests", dependencies: ["RuleEngine", "NetworkCore"]),
        .testTarget(name: "SourceCoreTests", dependencies: ["SourceCore", "SigmaCore"]),
        .testTarget(name: "StorageCoreTests", dependencies: ["StorageCore", "SourceCore", "SigmaCore"]),
        .testTarget(name: "NetworkCoreTests", dependencies: ["NetworkCore"])
    ]
)
