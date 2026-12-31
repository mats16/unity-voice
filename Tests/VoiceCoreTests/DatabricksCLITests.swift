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
    try await DatabricksCLI.unpack(zip, to: bin)
    let cli = try #require(DatabricksCLI.find(in: [bin.path]))
    let original = Data("do not overwrite".utf8)
    try original.write(to: cli)
    await #expect(throws: (any Error).self) { try await DatabricksCLI.unpack(zip, to: bin) }
    #expect(try Data(contentsOf: cli) == original)
    #expect(try files.contentsOfDirectory(atPath: bin.path) == ["databricks"])
}
