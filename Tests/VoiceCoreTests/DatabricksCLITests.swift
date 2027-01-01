import Foundation
import Testing
@testable import VoiceCore

@Test func searchPrefersFirstExecutableOnAnAbsolutePath() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let first = root.appending(path: "path with spaces")
    let second = root.appending(path: "fallback")
    for dir in [first, second] {
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    let paths = ["", ".", "relative", first.path, second.path]
    let a = first.appending(path: "databricks")
    let b = second.appending(path: "databricks")
    try Data().write(to: a)
    #expect(DatabricksCLI.find(in: paths) == nil)
    try files.createSymbolicLink(at: b, withDestinationURL: URL(filePath: "/usr/bin/true"))
    #expect(DatabricksCLI.find(in: paths)?.path == b.path)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: a.path)
    #expect(DatabricksCLI.find(in: paths)?.path == a.path)
}

@Test func installUsesArchiveWithoutAnExecutableBrew() async throws {
    let files = FileManager.default
    let bin = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: bin) }
    try files.createDirectory(at: bin, withIntermediateDirectories: true)
    try Data().write(to: bin.appending(path: "brew"))
    try await DatabricksCLI.install(in: [bin.path]) {
        try files.createSymbolicLink(at: bin.appending(path: "databricks"), withDestinationURL: URL(filePath: "/usr/bin/true"))
    }
    #expect(DatabricksCLI.find(in: [bin.path]) != nil)
}

@Test func installUsesHomebrewWhenAvailableAndSkipsAnExistingCLI() async throws {
    let files = FileManager.default
    let bin = files.temporaryDirectory.appending(path: "test brew " + UUID().uuidString)
    defer { try? files.removeItem(at: bin) }
    try files.createDirectory(at: bin, withIntermediateDirectories: true)
    let brew = bin.appending(path: "brew")
    func stub(_ script: String) throws {
        try ("#!/bin/sh\n" + script).write(to: brew, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
    }
    func install() async throws {
        try await DatabricksCLI.install(in: [bin.path]) {
            Issue.record("Homebrew がある場合は ZIP をダウンロードしない")
        }
    }

    try stub("exit 1")
    await #expect(throws: VoiceError.self) { try await install() }
    try stub("exit 0")
    await #expect(throws: VoiceError.self) { try await install() }
    try stub("""
    [ "$#" = 2 ] && [ "$1" = install ] && [ "$2" = databricks/tap/databricks ] || exit 1
    [ "$HOMEBREW_NO_INSTALL_UPGRADE" = 1 ] && [ "$HOMEBREW_NO_INSTALL_CLEANUP" = 1 ] || exit 1
    /bin/ln -s /usr/bin/true "${0%/*}/databricks"
    """)
    try await install()
    #expect(DatabricksCLI.find(in: [bin.path])?.path == bin.appending(path: "databricks").path)
    try stub("exit 1")
    try await install()
}

@Test func rejectsCorruptArchiveBeforeWriting() async throws {
    let files = FileManager.default
    let archive = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: archive) }
    try Data("corrupted".utf8).write(to: archive)
    let target = archive.appendingPathExtension("bin")
    await #expect(throws: VoiceError.self) { try await DatabricksCLI.unpack(archive, to: target) }
    #expect(!files.fileExists(atPath: target.path))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_CLI_ZIP"] != nil))
func officialArchivePreservesExistingBinary() async throws {
    let zip = URL(filePath: try #require(ProcessInfo.processInfo.environment["VOICE_TEST_CLI_ZIP"]))
    let files = FileManager.default
    let bin = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: bin) }
    try await DatabricksCLI.install(in: [bin.path]) {
        try await DatabricksCLI.unpack(zip, to: bin)
    }
    let cli = try #require(DatabricksCLI.find(in: [bin.path]))
    let version = Pipe()
    let process = Process()
    process.executableURL = cli
    process.arguments = ["--version"]
    process.environment = ["PATH": "/usr/bin:/bin", "HOME": bin.path]
    process.standardOutput = version
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    #expect(String(decoding: version.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .contains(DatabricksCLI.version))
    let original = Data("do not overwrite".utf8)
    try original.write(to: cli)
    await #expect(throws: (any Error).self) { try await DatabricksCLI.unpack(zip, to: bin) }
    #expect(try Data(contentsOf: cli) == original)
    #expect(try files.contentsOfDirectory(atPath: bin.path) == ["databricks"])
}
