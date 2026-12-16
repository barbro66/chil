// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "TranscriptViewer",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "TranscriptViewer", path: "Sources/TranscriptViewer")]
)
