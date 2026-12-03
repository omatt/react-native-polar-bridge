// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PolarBridgeTests",
    platforms: [.macOS(.v12)],
    targets: [
        .target(name: "PolarRecordings", path: "ios/recordings"),
        .testTarget(name: "PolarRecordingsTests", dependencies: ["PolarRecordings"], path: "tests/ios")
    ]
)
