// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "univo", platforms: [.macOS(.v26)],
    targets: [
        .target(name: "VoiceCore"),
        .executableTarget(name: "univo", dependencies: ["VoiceCore"], resources: [.process("Resources")]),
        .executableTarget(name: "VoiceBench", dependencies: ["VoiceCore"]),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"]),
        .testTarget(name: "univoTests", dependencies: ["univo", "VoiceCore"])
    ]
)
