import CryptoKit
import Foundation

public enum DatabricksCLI {
    public static let version = "1.21.0"
    #if arch(arm64)
    private static let architecture = "arm64"
    private static let cpuType = kCFBundleExecutableArchitectureARM64
    private static let checksum = "5c899a18bb280a33cb1814418fd1352a6a6e5487a2d9eb850c573114885c2f83"
    #elseif arch(x86_64)
    private static let architecture = "amd64"
    private static let cpuType = kCFBundleExecutableArchitectureX86_64
    private static let checksum = "968946e53e0b197870931c34d103e2e4317002314db6e04a11495af2554415c3"
    #endif

    private static let userBin = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin")

    private static var searchPaths: [String] {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", userBin.path]
    }

    public static var executable: URL? { find(in: searchPaths) }

    static func find(in directories: [String]) -> URL? {
        if let cli = find("databricks", in: directories) { return cli }
        for directory in directories {
            guard let brew = find("brew", in: [directory]) else { continue }
            for bin in homebrewBins(brew) {
                // Homebrew keeps the opt link even if linking into bin failed.
                let opt = bin.deletingLastPathComponent().appending(path: "opt/databricks/bin")
                if let cli = nativeCLI(in: bin) ?? nativeCLI(in: opt) { return cli }
            }
        }
        return nil
    }

    private static func nativeCLI(in directory: URL) -> URL? {
        guard let cli = find("databricks", in: [directory.path]),
              let architectures = CFBundleCopyExecutableArchitecturesForURL(cli as CFURL) as? [Int],
              architectures.contains(cpuType) else { return nil }
        return cli
    }

    private static func homebrewBins(_ brew: URL) -> [URL] {
        // Homebrew derives its prefix from the physical directory of the invoked command.
        // Keep a separate bin/brew link (e.g. Intel Homebrew) ahead of its repository.
        let directory = brew.deletingLastPathComponent().resolvingSymlinksInPath()
        let target = brew.resolvingSymlinksInPath()
        var bins = directory.lastPathComponent == "bin" ? [directory] : []
        let bin = target.deletingLastPathComponent()
        if target.lastPathComponent == "brew", bin.lastPathComponent == "bin", bin != directory {
            bins.append(bin)
        }
        return bins
    }

    private static func find(_ name: String, in directories: [String]) -> URL? {
        for directory in directories where directory.hasPrefix("/") {
            let url = URL(filePath: directory).appending(path: name)
            var isDirectory = ObjCBool(false)
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
               !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    public static func install() async throws {
        try await install(in: searchPaths, fromArchive: installArchive)
    }

    static func supportsInstallation(_ brew: URL) -> Bool {
        let path = brew.resolvingSymlinksInPath().path
        #if arch(arm64)
        return path != "/usr/local/bin/brew" && path != "/usr/local/Homebrew/bin/brew"
        #else
        return path != "/opt/homebrew/bin/brew"
        #endif
    }

    static func install(in directories: [String], fromArchive: () async throws -> Void) async throws {
        guard find(in: directories) == nil else { return }
        let brew = directories.lazy.compactMap { find("brew", in: [$0]) }.first(where: supportsInstallation)
        if let brew {
            // A link conflict can leave a usable CLI in opt even when brew fails.
            await installWithHomebrew(brew)
            if find(in: directories) != nil { return }
        }
        try Task.checkCancellation()
        try await fromArchive()
        guard find(in: directories) != nil else {
            throw VoiceError("Databricks CLI が見つかりません。「CLI を再確認」を押してください。")
        }
    }

    private static func installArchive() async throws {
        let name = "databricks_cli_\(version)_darwin_\(architecture).zip"
        let url = URL(string: "https://github.com/databricks/cli/releases/download/v\(version)/\(name)")!
        let (archive, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: archive) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw VoiceError("GitHub から Databricks CLI を取得できませんでした。")
        }
        if executable == nil { try await unpack(archive, to: userBin) }
    }

    private static func installWithHomebrew(_ brew: URL) async {
        let process = Process()
        process.executableURL = homebrewBins(brew).first?.appending(path: "brew") ?? brew
        process.arguments = ["install", "databricks/tap/databricks"]
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("DATABRICKS_") }
        process.environment?["GIT_TERMINAL_PROMPT"] = "0"
        process.environment?["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        process.environment?["HOMEBREW_NO_INSTALL_UPGRADE"] = "1"
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        _ = try? await runInstaller(process)
    }

    private static func runInstaller(_ process: Process) async throws -> Int32 {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + 240) { [weak process] in
                    if let process, process.isRunning { process.terminate() }
                }
            } catch { continuation.resume(throwing: error) }
        }
    }

    static func unpack(_ archive: URL, to directory: URL) async throws {
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == checksum else { throw VoiceError("配布ファイルの検証に失敗しました。インストールを中止しました。") }

        let files = FileManager.default
        let temp = directory.appending(path: ".unity-voice-" + UUID().uuidString)
        try files.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: temp) }

        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/unzip")
        unzip.arguments = ["-qq", archive.path, "databricks", "-d", temp.path]
        unzip.environment = [:]
        guard try await runInstaller(unzip) == 0 else { throw VoiceError("Databricks CLI の展開に失敗しました。") }
        let binary = temp.appending(path: "databricks")
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        try Task.checkCancellation()
        // A hard link publishes the complete binary only if the destination is still free.
        try files.linkItem(at: binary, to: directory.appending(path: "databricks"))
    }

    static func run(_ arguments: [String], body: Data? = nil, host: String? = nil, seconds: Double = 25,
                    beforeSend: () async throws -> Void = {}) async throws -> Data {
        let process = Process()
        guard let executable = executable else {
            throw VoiceError("Databricks CLI が見つかりません。設定画面でインストールしてください。")
        }
        process.executableURL = executable
        process.environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("DATABRICKS_") || $0.key == "DATABRICKS_CONFIG_FILE"
        }
        if let host { process.environment?["DATABRICKS_HOST"] = host }
        process.arguments = arguments + ["-o", "json"]
        let output = Pipe()
        let input = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = input
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try await beforeSend()
        try Task.checkCancellation()
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            if process.isRunning { process.terminate() }
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        defer { if process.isRunning { process.terminate() } }
                        if let body {
                            let writer = input.fileHandleForWriting
                            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
                            try writer.write(contentsOf: body)
                        }
                        try input.fileHandleForWriting.close()
                        let data = try output.fileHandleForReading.readToEnd() ?? Data()
                        guard exited.wait(timeout: .now() + 2) == .success, process.terminationStatus == 0 else {
                            if arguments.starts(with: ["auth", "token"]) {
                                throw VoiceError("Databricks の認証情報を取得できません。接続を確認してログインし直してください。")
                            }
                            if arguments.starts(with: ["auth", "login"]) {
                                throw VoiceError("ログインが完了しませんでした。URL とブラウザの認証を確認してください。")
                            }
                            if arguments.starts(with: ["current-user", "me"]) {
                                throw VoiceError("Databricks のユーザーを確認できません。ログインし直すか、プロファイルの認証情報を確認してください。")
                            }
                            if arguments.starts(with: ["auth", "profiles"]) {
                                throw VoiceError("プロファイルを読み込めません。Databricks の設定ファイルを確認してください。")
                            }
                            throw VoiceError("Databricks に接続できません。ログイン、モデル、effort と実行権限を確認してください。")
                        }
                        continuation.resume(returning: data)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
