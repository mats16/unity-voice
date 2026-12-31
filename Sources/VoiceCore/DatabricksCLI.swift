import CryptoKit
import Foundation

public enum DatabricksCLI {
    public static let version = "1.21.0"
    #if arch(arm64)
    private static let architecture = "arm64"
    private static let checksum = "5c899a18bb280a33cb1814418fd1352a6a6e5487a2d9eb850c573114885c2f83"
    #elseif arch(x86_64)
    private static let architecture = "amd64"
    private static let checksum = "968946e53e0b197870931c34d103e2e4317002314db6e04a11495af2554415c3"
    #endif

    private static let userBin = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin")

    public static var executable: URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return find(in: path.split(separator: ":").map(String.init) +
                    ["/opt/homebrew/bin", "/usr/local/bin", userBin.path])
    }

    static func find(in directories: [String]) -> URL? {
        for directory in directories where directory.hasPrefix("/") {
            let url = URL(filePath: directory).appending(path: "databricks")
            var isDirectory = ObjCBool(false)
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
               !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    public static func install() async throws {
        guard executable == nil else { return }
        let name = "databricks_cli_\(version)_darwin_\(architecture).zip"
        let url = URL(string: "https://github.com/databricks/cli/releases/download/v\(version)/\(name)")!
        let (archive, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: archive) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw VoiceError("GitHub から Databricks CLI を取得できませんでした。")
        }
        try await unpack(archive, to: userBin)
    }

    static func unpack(_ archive: URL, to directory: URL) async throws {
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == checksum else { throw VoiceError("配布ファイルの検証に失敗しました。インストールを中止しました。") }

        let files = FileManager.default
        let temp = directory.appending(path: ".univo-" + UUID().uuidString)
        try files.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: temp) }

        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/unzip")
        unzip.arguments = ["-qq", archive.path, "databricks", "-d", temp.path]
        unzip.environment = [:]
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            unzip.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try unzip.run() } catch { continuation.resume(throwing: error) }
        }
        guard status == 0 else { throw VoiceError("Databricks CLI の展開に失敗しました。") }
        let binary = temp.appending(path: "databricks")
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        try Task.checkCancellation()
        // A hard link publishes the complete binary only if the destination is still free.
        try files.linkItem(at: binary, to: directory.appending(path: "databricks"))
    }
}
