// swift-tools-version: 5.9
import PackageDescription

// Xcode includes both directories in the iOS app and its hosted test suite.
let package = Package(
    name: "MoonBit365",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MoonBit365", path: "MoonBit365/Core"),
        .testTarget(
            name: "MoonBit365Tests",
            dependencies: ["MoonBit365"],
            path: "MoonBit365Tests/Core"
        )
    ]
)
