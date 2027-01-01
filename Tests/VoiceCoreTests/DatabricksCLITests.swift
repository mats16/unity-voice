import Foundation
import MachO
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

@Test func homebrewInstallSkipsTheOtherArchitecturesPrefix() {
    let arm = URL(filePath: "/opt/homebrew/bin/brew")
    let intel = URL(filePath: "/usr/local/Homebrew/bin/brew")
    #if arch(arm64)
    let (native, other) = (arm, intel)
    #else
    let (native, other) = (intel, arm)
    #endif
    #expect([other, native].filter(DatabricksCLI.supportsInstallation) == [native])
    #expect(!DatabricksCLI.supportsInstallation(other))
}

@Test(arguments: [false, true])
func unlinkedHomebrewCLIIsReusedAfterNormalSearchPaths(directoryAlias: Bool) async throws {
    let files = FileManager.default
    let prefix = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: prefix) }
    let physicalBin = prefix.appending(path: "bin")
    let opt = prefix.appending(path: "opt/databricks/bin")
    for directory in [physicalBin, opt] {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let bin = directoryAlias ? prefix.appending(path: "alias") : physicalBin
    if directoryAlias { try files.createSymbolicLink(at: bin, withDestinationURL: physicalBin) }
    let brew = bin.appending(path: "brew")
    try """
    #!/bin/sh
    echo install >> "$0.calls"
    /bin/ln -s /usr/bin/true "${0%/*}/../opt/databricks/bin/databricks"
    exit 1
    """.write(to: brew, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
    let cli = opt.appending(path: "databricks")
    var header = mach_header_64()
    header.magic = MH_MAGIC_64
    header.filetype = UInt32(MH_EXECUTE)
    #if arch(arm64)
    header.cputype = CPU_TYPE_X86_64
    #else
    header.cputype = CPU_TYPE_ARM64
    #endif
    try withUnsafeBytes(of: &header) { try Data($0).write(to: cli) }
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
    #expect(DatabricksCLI.find(in: [bin.path]) == nil)
    try files.removeItem(at: cli)
    try await DatabricksCLI.install(in: [bin.path]) {
        Issue.record("opt に CLI がある場合は ZIP をダウンロードしない")
    }
    try await DatabricksCLI.install(in: [bin.path]) {
        Issue.record("既存の CLI を使う場合はダウンロードしない")
    }
    #expect(try String(contentsOf: bin.appending(path: "brew.calls"), encoding: .utf8) == "install\n")
    #expect(DatabricksCLI.find(in: [bin.path])?.path == cli.path)
    let other = prefix.appending(path: "databricks")
    try files.createSymbolicLink(at: other, withDestinationURL: cli)
    #expect(DatabricksCLI.find(in: [bin.path, prefix.path])?.path == other.path)
}

@Test(arguments: ["bin", "opt/databricks/bin"])
func standaloneBrewSymlinkReusesRelocatedCLI(_ location: String) async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let shim = root.appending(path: "shims")
    let prefix = root.appending(path: "relocated")
    let brew = prefix.appending(path: "bin/brew")
    let cli = prefix.appending(path: location).appending(path: "databricks")
    for directory in [shim, brew.deletingLastPathComponent(), cli.deletingLastPathComponent()] {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    try """
    #!/bin/sh
    echo install >> "$0.calls"
    /bin/ln -s /usr/bin/true "${0%/*}/../\(location)/databricks"
    """.write(to: brew, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
    try files.createSymbolicLink(at: shim.appending(path: "brew"), withDestinationURL: brew)
    for _ in 0..<2 {
        try await DatabricksCLI.install(in: [shim.path]) {
            Issue.record("移設先に CLI がある場合は ZIP をダウンロードしない")
        }
        #expect(DatabricksCLI.find(in: [shim.path])?.path == cli.path)
    }
    #expect(try String(contentsOf: brew.appendingPathExtension("calls"), encoding: .utf8) == "install\n")

    // A bin/brew link can have a prefix distinct from its repository, as on Intel.
    let bin = root.appending(path: "bin")
    try files.createDirectory(at: bin, withIntermediateDirectories: true)
    try files.createSymbolicLink(at: bin.appending(path: "brew"), withDestinationURL: brew)
    #expect(DatabricksCLI.find(in: [bin.path])?.path == cli.path)
    let local = root.appending(path: "opt/databricks/bin/databricks")
    try files.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.createSymbolicLink(at: local, withDestinationURL: cli)
    #expect(DatabricksCLI.find(in: [bin.path])?.path == local.path)
}

@Test(arguments: ["", "#!/bin/sh\nexit 1", "#!/bin/sh\nexit 0", "#!/nonexistent/brew"])
func installUsesArchiveWhenBrewCannotInstall(_ script: String) async throws {
    let files = FileManager.default
    let bin = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: bin) }
    try files.createDirectory(at: bin, withIntermediateDirectories: true)
    let brew = bin.appending(path: "brew")
    try script.write(to: brew, atomically: true, encoding: .utf8)
    if !script.isEmpty { try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path) }
    await #expect(throws: VoiceError.self) { try await DatabricksCLI.install(in: [bin.path]) {} }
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
    try """
    #!/bin/sh
    echo install >> "$0.calls"
    [ "$#" = 2 ] && [ "$1" = install ] && [ "$2" = databricks/tap/databricks ] || exit 1
    [ "$HOMEBREW_NO_INSTALL_UPGRADE" = 1 ] && [ "$HOMEBREW_NO_INSTALL_CLEANUP" = 1 ] || exit 1
    /bin/ln -s /usr/bin/true "${0%/*}/databricks"
    """.write(to: brew, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
    for _ in 0..<2 {
        try await DatabricksCLI.install(in: [bin.path]) {
            Issue.record("Homebrew で CLI を導入できた場合は ZIP をダウンロードしない")
        }
    }
    #expect(try String(contentsOf: bin.appending(path: "brew.calls"), encoding: .utf8) == "install\n")
    #expect(DatabricksCLI.find(in: [bin.path])?.path == bin.appending(path: "databricks").path)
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
