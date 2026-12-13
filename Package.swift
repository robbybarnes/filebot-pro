// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FileBotNative",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FileBotMac", targets: ["FileBotMac"]),
        .executable(name: "filebot-native", targets: ["FileBotCLI"]),
    ],
    targets: [
        .target(name: "MediaCore"),
        .executableTarget(name: "FileBotMac", dependencies: ["MediaCore"]),
        .executableTarget(name: "FileBotCLI", dependencies: ["MediaCore"]),
        .testTarget(name: "MediaCoreTests", dependencies: ["MediaCore"]),
    ]
)
