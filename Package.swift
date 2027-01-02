// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UnityVoice", platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.2")
    ],
    targets: [
        .target(name: "VoiceCore"),
        .executableTarget(name: "UnityVoice", dependencies: ["VoiceCore", "Sparkle"], resources: [.process("Resources")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "VoiceBench", dependencies: ["VoiceCore"]),
        .testTarget(name: "VoiceBenchTests", dependencies: ["VoiceBench"]),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"]),
        .testTarget(name: "UnityVoiceTests", dependencies: ["UnityVoice", "VoiceCore"])
    ]
)
