// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "mac-transcoder",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "TranscoderCore",
            path: "Sources/TranscoderCore"
        ),
        .executableTarget(
            name: "TranscoderApp",
            dependencies: ["TranscoderCore"],
            path: "Sources/TranscoderApp"
        ),
        .testTarget(
            name: "TranscoderCoreTests",
            dependencies: ["TranscoderCore"],
            path: "Tests/TranscoderCoreTests"
        ),
    ]
)
