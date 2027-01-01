import Foundation

public struct Workspace: Codable, Hashable, Sendable {
    public let name: String
    public let host: String

    init(name: String, host: String) {
        self.name = name
        if let (hostname, id) = try? Self.profileAddress(host) {
            self.host = "https://" + hostname + (id.map { "?w=" + $0 } ?? "")
        } else {
            self.host = host
        }
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(name: fields.decode(String.self, forKey: .name), host: fields.decode(String.self, forKey: .host))
    }

    public func matches(_ profiles: [Workspace]) -> Bool {
        profiles.filter { $0.name == name } == [self]
    }

    public func resolvedAfterLogin(in profiles: [Workspace]) -> Workspace? {
        let candidates = profiles.filter { $0.name == name }
        guard candidates.count == 1, let saved = candidates.first else { return nil }
        if saved == self { return saved }
        guard let requested = try? Self.destination(host), requested.id == nil,
              let resolved = try? Self.destination(saved.host), resolved.host == requested.host,
              resolved.id != nil else { return nil }
        return saved
    }

    public static func profiles() async throws -> [Workspace] {
        try await connections().map(\.workspace)
    }

    @MainActor public static func clearTokens() {
        DatabricksTokenCache.shared.clear()
    }

    static func connections() async throws -> [(workspace: Workspace, oauth: Bool)] {
        let env = ProcessInfo.processInfo.environment
        let config = env["DATABRICKS_CONFIG_FILE"] ?? (env["HOME"] ?? NSHomeDirectory()) + "/.databrickscfg"
        let path = (config as NSString).expandingTildeInPath
        guard await DatabricksTokenCache.shared.checkConfig(path) else { return [] }
        let data = try await DatabricksCLI.run(["auth", "profiles", "--skip-validate"])
        return try connections(from: data, config: String(contentsOfFile: path, encoding: .utf8))
    }

    private static func configuredHosts(_ config: String) -> [String: String] {
        var hosts: [String: String] = [:]
        var section = "DEFAULT"
        for line in config.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("["), let end = text.firstIndex(of: "]") {
                section = String(text[..<end].dropFirst())
            } else if let separator = text.firstIndex(where: { $0 == "=" || $0 == ":" }),
                      text[..<separator].trimmingCharacters(in: .whitespaces) == "host" {
                var value = text[text.index(after: separator)...].trimmingCharacters(in: .whitespaces)
                if let comment = value.firstMatch(of: /\s+[;#]/) {
                    value = String(value[..<comment.range.lowerBound])
                }
                if let quote = value.first, "\"'`".contains(quote), value.last == quote {
                    value = String(value.dropFirst().dropLast())
                }
                hosts[section] = hosts[section] == nil ? value : ""
            }
        }
        return hosts
    }

    private static func routingID(_ parts: URLComponents, explicit: String? = nil, pasted: Bool = false) throws -> String? {
        let items = parts.queryItems ?? []
        let routing = items.filter { ["o", "w", "workspace_id"].contains($0.name) }
        var ids = Set(routing.map { $0.value ?? "" })
        if let explicit, !explicit.isEmpty { ids.insert(explicit) }
        guard pasted || (routing.count == items.count && parts.fragment == nil && (parts.path.isEmpty || parts.path == "/")),
              ids.count <= 1, ids.allSatisfy({ $0.wholeMatch(of: /[0-9]+/) != nil && (Int64($0) ?? 0) > 0 }) else {
            throw VoiceError("URL とワークスペース ID を確認してください。")
        }
        return ids.first
    }

    static func connections(from data: Data, config: String) throws -> [(workspace: Workspace, oauth: Bool)] {
        struct Profile: Decodable {
            let name: String
            let host, workspace_id, auth_type: String?
        }
        struct List: Decodable { let profiles: [Profile]? }
        let hosts = configuredHosts(config)
        return (try JSONDecoder().decode(List.self, from: data).profiles ?? []).compactMap { profile in
            guard let raw = profile.host, raw.hasPrefix("https://"), !raw.hasPrefix("https://accounts."),
                  var parts = URLComponents(string: raw) else { return nil }
            do {
                parts.query = try routingID(parts, explicit: profile.workspace_id).map { "w=" + $0 }
            } catch { return nil }
            guard let host = parts.string else { return nil }
            let listed = Workspace(name: profile.name, host: host)
            guard profile.auth_type == "databricks-cli" else { return (listed, false) }
            guard let configured = hosts[profile.name], let source = try? profileAddress(configured),
                  let target = try? profileAddress(listed.host), source.host == target.host,
                  source.id == nil || target.id == nil || source.id == target.id else { return nil }
            return (source.id == nil ? listed : Workspace(name: profile.name, host: configured), true)
        }
    }

    func accessToken(rejecting rejected: String?) async throws -> String {
        if rejected != nil { try await validateOAuthProfile() }
        return try await DatabricksTokenCache.shared.token(for: self, rejecting: rejected, load: fetchToken)
    }

    private func fetchToken(refresh: Bool) async throws -> DatabricksToken {
        let arguments = ["auth", "token", "--profile", name] + (refresh ? ["--force-refresh"] : [])
        let token = try DatabricksToken(await DatabricksCLI.run(arguments))
        try Task.checkCancellation()
        try await validateOAuthProfile()
        return token
    }

    private func validateOAuthProfile() async throws {
        let current = try await Self.connections().filter { $0.workspace.name == name }
        guard current.count == 1, current.first?.workspace == self, current.first?.oauth == true else {
            throw VoiceError("接続先が変更されました。プロファイルを選び直してください。")
        }
    }

    private static func profileAddress(_ url: String, pasted: Bool = false) throws -> (host: String, id: String?) {
        guard let parts = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443,
              let host = parts.host?.lowercased(), !host.hasPrefix("accounts."),
              host.wholeMatch(of: /[a-z0-9-]+(\.[a-z0-9-]+)+/) != nil else {
            throw VoiceError("https:// で始まる Databricks ワークスペースの URL を入力してください。")
        }
        return (host, try routingID(parts, pasted: pasted))
    }

    static func destination(_ url: String, pasted: Bool = false) throws -> (host: String, id: String?) {
        let address = try profileAddress(url, pasted: pasted)
        let suffixes = [".cloud.databricks.com", ".gcp.databricks.com", ".azuredatabricks.net",
                        ".cloud.databricks.us", ".databricks.azure.us", ".databricks.azure.cn"]
        guard suffixes.contains(where: address.host.hasSuffix) else {
            throw VoiceError("このドメインは univo の Databricks 認証に対応していません。別のプロファイルを選択してください。")
        }
        return address
    }

    public static func newProfile(url: String) throws -> Workspace {
        let (host, id) = try destination(url, pasted: true)
        let address = "https://" + host + (id.map { "?w=" + $0 } ?? "")
        let name = "univo-\(host.prefix(while: { $0 != "." }))-\(UUID().uuidString.prefix(8))"
        return Workspace(name: name, host: address)
    }

    var loginArguments: [String] {
        ["auth", "login", "--host", host, "--profile", name, "--client-id", "databricks-cli", "--timeout", "3m"]
    }

    public func login() async throws {
        _ = try Self.destination(host)
        await Self.clearTokens()
        _ = try await DatabricksCLI.run(loginArguments, seconds: 185)
        await Self.clearTokens()
    }
}
