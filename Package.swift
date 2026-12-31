// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Leafglide", platforms: [.macOS(.v14)],
    products: [.executable(name: "Leafglide", targets: ["Leafglide"]),
               .executable(name: "ReaderPreview", targets: ["QuickLook"])],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0"),
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.9.0"),
        .package(url: "https://github.com/mgriebling/SwiftMath.git", exact: "1.8.0"),
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.4.1"),
    ],
    targets: [
        .target(
            name: "ReaderCore",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
                .product(name: "Yams", package: "Yams"),
            ]),
        .target(name: "CImageHTTP", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "ReaderRendering", dependencies: ["ReaderCore", "SwiftMath", "CImageHTTP"]),
        .target(name: "ReaderMarks", dependencies: ["ReaderCore"]),
        .executableTarget(name: "Leafglide", dependencies: ["ReaderRendering", "ReaderCore", "ReaderPreview", "ReaderMarks"]),
        .target(name: "ReaderPreview", dependencies: ["ReaderCore", "ReaderRendering"]),
        .executableTarget(
            name: "QuickLook", dependencies: ["ReaderPreview"],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-application-extension"])
            ]),
        .executableTarget(name: "LeafglideParser", dependencies: ["ReaderCore"]),
        .executableTarget(name: "Measure", dependencies: ["ReaderCore"]),
        .testTarget(name: "ReaderTests", dependencies: ["ReaderCore", "ReaderRendering", "ReaderPreview", "ReaderMarks"]),
    ])
