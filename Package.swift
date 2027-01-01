// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "univo", platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.2")
    ],
    targets: [
        .target(name: "VoiceCore"),
        .executableTarget(name: "univo", dependencies: ["VoiceCore", "Sparkle"], resources: [.process("Resources")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "VoiceBench", dependencies: ["VoiceCore"]),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"]),
        .testTarget(name: "univoTests", dependencies: ["univo", "VoiceCore"])
    ]
)
