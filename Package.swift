// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TranscriptViewer",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Whisper speech recognition that runs on the Mac (the models are downloaded when the user chooses Whisper)
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "0.9.0")
    ],
    targets: [
        .executableTarget(
            name: "TranscriptViewer",
            dependencies: [.product(name: "WhisperKit", package: "argmax-oss-swift")],
            path: "Sources/TranscriptViewer")
    ]
)
