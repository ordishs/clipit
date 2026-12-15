// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ClipIt",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ClipIt", path: "Sources/ClipIt"),
        .testTarget(name: "ClipItTests", dependencies: ["ClipIt"], path: "Tests/ClipItTests"),
    ],
    swiftLanguageModes: [.v5]
)
