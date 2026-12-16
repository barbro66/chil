// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TranscriptViewer",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Whisper speech recognition and speaker turns that run on the Mac (models are downloaded when the user turns them on)
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "0.9.0")
    ],
    targets: [
        .executableTarget(
            name: "TranscriptViewer",
            dependencies: [.product(name: "WhisperKit", package: "argmax-oss-swift"),
                           .product(name: "SpeakerKit", package: "argmax-oss-swift")],
            path: "Sources/TranscriptViewer")
    ]
)
