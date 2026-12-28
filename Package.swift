// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "iScreenshot",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "iScreenshot"),
        .testTarget(name: "iScreenshotTests", dependencies: ["iScreenshot"]),
    ]
)
