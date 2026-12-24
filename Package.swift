// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FrameNote",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FrameCore"),
        .executableTarget(name: "FrameNote", dependencies: ["FrameCore"]),
        .testTarget(name: "FrameCoreTests", dependencies: ["FrameCore"]),
        .testTarget(name: "FrameNoteTests", dependencies: ["FrameNote"])
    ]
)
