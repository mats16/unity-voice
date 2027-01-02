import CryptoKit
import Foundation
import Synchronization

public enum ChatGPTError: LocalizedError {
    case signIn, logoutRequired, permission, restricted, unsupported, limit, unavailable, interrupted

    public var errorDescription: String? {
        switch self {
        case .signIn: "アカウント画面から ChatGPT にログインし直してください。"
        case .logoutRequired: "別のアカウントを使うには、先に現在の ChatGPT アカウントからログアウトしてください。"
        case .permission: "ChatGPT プランの利用が許可されていません。アカウント画面から利用を許可してください。"
        case .restricted: "このアカウント、ワークスペースまたは地域では ChatGPT プランを利用できません。"
        case .unsupported: "ChatGPT がリクエストを受け付けませんでした。設定の「開発者設定」でモデルと推論の強さを確認してください。"
        case .limit: "ChatGPT の利用上限に達しました。利用状況を確認してください。"
        case .unavailable: "現在 ChatGPT プランを利用できません。時間をおいてお試しください。"
        case .interrupted: "ChatGPT の応答が完了しませんでした。"
        }
    }
}

public actor ChatGPTSession {
    public struct Model: Decodable, Sendable {
        public let slug: String
        public let display_name: String
        let visibility: String
    }

    private static let http: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private static let resource = "https://api.openai.com/v1"
    private static let dynamicClient = "dynamic_agent_client"
    public nonisolated let models: [Model]
    public nonisolated let email: String?
    private nonisolated let keychain: ChatGPTKeychain
    private var credentials: Credentials
    // A recording's refresh can outlive its session when the user switches providers.
    private static let renewals = Mutex<[String: Task<Credentials, Error>]>([:])
    private var signedOut = false

    struct Grant: Codable, Sendable {
        let access_token: String
        var refresh_token: String?
        var id_token: String?
        let token_type: String
        var scope: String?
        let expires_in: Int

        var permitsInference: Bool { scope?.split(separator: " ").contains("chatgpt.tokens.use.direct") == true }

        func validate() throws {
            guard token_type.lowercased() == "bearer", !access_token.isEmpty, expires_in > 0 else { throw ChatGPTError.signIn }
            guard permitsInference else { throw ChatGPTError.permission }
        }
    }

    struct Credentials: Codable, Sendable {
        let clientID: String
        let subject: String
        let email: String?
        let grant: Grant
        let received: Date

        var needsRefresh: Bool { Date().timeIntervalSince(received) >= Double(grant.expires_in) - 60 }

        nonisolated(nonsending) func refresh(using load: @escaping @Sendable (URLRequest) async throws -> Data) async throws -> Credentials {
            try Task.checkCancellation()
            let task = renewals.withLock { tasks in
                if let pending = tasks[clientID] { return pending }
                let task = Task {
                    defer { renewals.withLock { $0[clientID] = nil } }
                    // A previous rotation may have finished since this session read its credentials.
                    guard let saved = try ChatGPTKeychain(clientID: clientID).read() else { throw ChatGPTError.signIn }
                    guard saved.subject == subject else { throw ChatGPTError.logoutRequired }
                    try saved.grant.validate()
                    if !saved.needsRefresh { return saved }
                    return try await saved.refreshed(using: load)
                }
                tasks[clientID] = task
                return task
            }
            let updated = try await task.value
            guard updated.subject == subject else { throw ChatGPTError.logoutRequired }
            return updated
        }

        private func refreshed(using load: (URLRequest) async throws -> Data) async throws -> Credentials {
            guard let refresh = grant.refresh_token, !refresh.isEmpty else { throw ChatGPTError.signIn }
            var next = try await token(["grant_type": "refresh_token", "client_id": clientID,
                                        "refresh_token": refresh, "resource": resource], using: load)
            next.scope = next.scope ?? grant.scope
            next.refresh_token = next.refresh_token ?? refresh
            next.id_token = nil
            try next.validate()
            let updated = Credentials(clientID: clientID, subject: subject, email: email, grant: next, received: Date())
            try ChatGPTKeychain(clientID: clientID).save(updated, initial: false)
            return updated
        }
    }

    init(credentials: Credentials, models: [Model]) {
        self.credentials = credentials
        keychain = ChatGPTKeychain(clientID: credentials.clientID)
        email = credentials.email
        self.models = models
    }

    struct Authorization {
        let hostID: String
        let clientID: String?
        let state = UUID().uuidString
        let nonce = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString

        func url(redirect: URL, requestConsent: Bool = false) -> URL {
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
                .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
            var fields = ["client_id": clientID ?? dynamicClient, "ext_agent_host_id": hostID,
                          "response_type": "code", "redirect_uri": redirect.absoluteString,
                          "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
                          "resource": resource, "state": state, "nonce": nonce,
                          "code_challenge_method": "S256", "code_challenge": challenge]
            if clientID == nil { fields["agent_name_hint"] = "Unity Voice" }
            else if requestConsent { fields["prompt"] = "consent" }
            return URL(string: "https://auth.openai.com/api/accounts/authorize")!
                .appending(queryItems: fields.map { URLQueryItem(name: $0.key, value: $0.value) })
        }

        func exchange(_ callback: URL) throws -> [String: String] {
            guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false), let items = parts.queryItems else {
                throw ChatGPTError.signIn
            }
            var fields: [String: String] = [:]
            for item in items {
                guard fields.updateValue(item.value ?? "", forKey: item.name) == nil else { throw ChatGPTError.signIn }
            }
            guard fields["state"] == state else { throw ChatGPTError.signIn }
            if fields["error"] == "access_denied" { throw VoiceError("ChatGPT へのログインをキャンセルしました。") }
            guard fields["error"] == nil, let code = fields["code"], !code.isEmpty,
                  let issued = fields["client_id"] ?? clientID, !issued.isEmpty, issued != dynamicClient,
                  clientID == nil || clientID == issued else { throw ChatGPTError.signIn }
            parts.query = nil
            guard let redirect = parts.string else { throw ChatGPTError.signIn }
            return ["client_id": issued, "grant_type": "authorization_code", "code": code,
                    "code_verifier": verifier, "redirect_uri": redirect, "resource": resource]
        }
    }

    private static var registration: [String: String]? {
        UserDefaults.standard.dictionary(forKey: "chatGPTRegistration") as? [String: String]
    }
    public static var currentClient: String? { registration?["client"] }
    public static var needsConsent: Bool { registration?["consent"] == "required" }

    static func registrations(_ defaults: UserDefaults) -> [[String: String]] {
        var saved = defaults.array(forKey: "chatGPTRegistrations") as? [[String: String]] ?? []
        if let current = defaults.dictionary(forKey: "chatGPTRegistration") as? [String: String],
           let client = current["client"], !saved.contains(where: { $0["client"] == client }) {
            saved.append(current)
        }
        return saved
    }

    public static func registeredClients() -> [String] { registrations(.standard).compactMap { $0["client"] } }

    static func remember(_ entry: [String: String], defaults: UserDefaults) {
        var saved = registrations(defaults)
        if let index = saved.firstIndex(where: { $0["client"] == entry["client"] }) { saved[index] = entry }
        else { saved.append(entry) }
        defaults.set(saved, forKey: "chatGPTRegistrations")
        defaults.set(entry, forKey: "chatGPTRegistration")
    }

    static func checkAccountSwitch(to clientID: String?, defaults: UserDefaults) throws {
        let currentClient = defaults.dictionary(forKey: "chatGPTRegistration")?["client"] as? String
        if let currentClient, currentClient != clientID, try ChatGPTKeychain(clientID: currentClient).read() != nil {
            throw ChatGPTError.logoutRequired
        }
    }

    @MainActor public static func signIn(clientID: String?, open: @escaping @MainActor @Sendable (URL) -> Bool) async throws -> ChatGPTSession {
        let defaults = UserDefaults.standard
        try await resumeLogout()
        try checkAccountSwitch(to: clientID, defaults: defaults)
        let hostID = defaults.string(forKey: "chatGPTHost") ?? "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(hostID, forKey: "chatGPTHost")
        let saved = registrations(defaults).first { $0["client"] == clientID }
        guard clientID == nil || saved != nil else { throw ChatGPTError.signIn }
        let auth = Authorization(hostID: hostID, clientID: clientID)
        let callback = try await ChatGPTCallback.receive(state: auth.state) {
            open(auth.url(redirect: $0, requestConsent: saved?["consent"] == "required"))
        }
        let fields = try auth.exchange(callback)
        guard let issued = fields["client_id"] else { throw ChatGPTError.signIn }
        if saved == nil { remember(["client": issued], defaults: defaults) }
        var grant = try await token(fields)
        let received = Date()
        guard let idToken = grant.id_token else { throw ChatGPTError.signIn }
        let keys = try await send(URLRequest(url: URL(string: "https://auth.openai.com/.well-known/jwks.json")!))
        let identity = try ChatGPTIdentity.verify(idToken, jwks: keys, clientID: issued, nonce: auth.nonce)
        if let subject = saved?["subject"], identity.subject != subject { throw ChatGPTError.signIn }
        if !grant.permitsInference {
            remember(["client": issued, "subject": identity.subject, "consent": "required"], defaults: defaults)
        }
        try grant.validate()
        grant.id_token = nil
        let data = try await send(request("models", grant: grant))
        let models = try catalog(data)
        try Task.checkCancellation()
        let login = Credentials(clientID: issued, subject: identity.subject, email: identity.email, grant: grant, received: received)
        try ChatGPTKeychain(clientID: issued).save(login, initial: true)
        remember(["client": issued, "subject": identity.subject], defaults: defaults)
        return ChatGPTSession(credentials: login, models: models)
    }

    public static func restore() async throws -> ChatGPTSession? {
        try await resumeLogout()
        guard let saved = registration, let client = saved["client"], let subject = saved["subject"],
              saved["consent"] == nil else { return nil }
        return try await restore(client: client, subject: subject, using: send)
    }

    private static func waitForRenewal(client: String) async {
        let pending = renewals.withLock { $0[client] }
        _ = await pending?.result
    }

    static func restore(client: String, subject: String, using load: @escaping @Sendable (URLRequest) async throws -> Data) async throws -> ChatGPTSession? {
        await waitForRenewal(client: client)
        try Task.checkCancellation()
        let keychain = ChatGPTKeychain(clientID: client)
        guard var login = try keychain.read() else { return nil }
        guard login.subject == subject else { throw ChatGPTError.signIn }
        do {
            try login.grant.validate()
            if login.needsRefresh { login = try await login.refresh(using: load) }
            try Task.checkCancellation()
            let models = try catalog(await load(request("models", grant: login.grant)))
            return ChatGPTSession(credentials: login, models: models)
        } catch let error as ChatGPTError where error == .signIn || error == .permission {
            try keychain.remove()
            throw SignedOut(errorDescription: error.localizedDescription)
        }
    }

    private func close() {
        signedOut = true
    }

    public static let localLogoutMessage = "この Mac ではログアウトしました。OpenAI 側の失効を確認できません。ChatGPT の設定から連携を解除できます。"

    public struct SignedOut: LocalizedError {
        public let errorDescription: String?
    }

    @MainActor public static func signOut(_ session: ChatGPTSession?) async throws -> Bool {
        try await signOut(session, defaults: .standard, using: send)
    }

    @MainActor static func signOut(_ session: ChatGPTSession?, defaults: UserDefaults,
                                   using load: @Sendable (URLRequest) async throws -> Data) async throws -> Bool {
        guard let client = session?.keychain.clientID ?? defaults.string(forKey: "chatGPTPendingLogout")
                ?? defaults.dictionary(forKey: "chatGPTRegistration")?["client"] as? String,
              !client.isEmpty else { throw ChatGPTError.signIn }
        defaults.set(client, forKey: "chatGPTPendingLogout")
        await session?.close()
        return try await finishLogout(defaults: defaults, using: load)
    }

    @MainActor static func resumeLogout(defaults: UserDefaults = .standard,
                                        using load: @Sendable (URLRequest) async throws -> Data = send) async throws {
        guard try await finishLogout(defaults: defaults, using: load) else { throw SignedOut(errorDescription: localLogoutMessage) }
    }

    @MainActor static func finishLogout(defaults: UserDefaults, using load: @Sendable (URLRequest) async throws -> Data) async throws -> Bool {
        guard let client = defaults.string(forKey: "chatGPTPendingLogout") else { return true }
        await waitForRenewal(client: client)
        let keychain = ChatGPTKeychain(clientID: client)
        var confirmed = false
        if let refresh = try? keychain.read()?.grant.refresh_token, !refresh.isEmpty {
            var request = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!, timeoutInterval: 4)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = form(["client_id": client, "token_type_hint": "refresh_token", "token": refresh])
            do {
                _ = try await load(request)
                confirmed = true
            } catch {
                if error is URLError || error as? ChatGPTError == .unavailable {
                    try? await Task.sleep(for: .milliseconds(400))
                    confirmed = (try? await load(request)) != nil
                }
            }
        }
        try keychain.remove()
        defaults.removeObject(forKey: "chatGPTPendingLogout")
        return confirmed
    }

    static func catalog(_ data: Data) throws -> [Model] {
        struct Catalog: Decodable { let models: [Model] }
        let models = try JSONDecoder().decode(Catalog.self, from: data).models.filter { $0.visibility == "list" && !$0.slug.isEmpty }
        guard !models.isEmpty else { throw VoiceError("ChatGPT で利用できるモデルがありません。") }
        return models
    }

    static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return Data(fields.map { key, value in key + "=" + value.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "&").utf8)
    }

    private static func token(_ fields: [String: String], using load: (URLRequest) async throws -> Data = send) async throws -> Grant {
        var request = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(fields)
        return try JSONDecoder().decode(Grant.self, from: await load(request))
    }

    private static func request(_ path: String, grant: Grant) -> URLRequest {
        var request = URLRequest(url: URL(string: resource + "/" + path)!, timeoutInterval: 45)
        request.setValue("Bearer " + grant.access_token, forHTTPHeaderField: "Authorization")
        return request
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let (data, response) = try await http.data(for: request)
        try Task.checkCancellation()
        try check(response, for: request)
        return data
    }

    private static func check(_ response: URLResponse, for request: URLRequest) throws {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return
        case 400: throw request.url?.host == "auth.openai.com" ? ChatGPTError.signIn : ChatGPTError.unsupported
        case 401: throw ChatGPTError.signIn
        case 403: throw ChatGPTError.restricted
        case 429: throw ChatGPTError.limit
        default: throw ChatGPTError.unavailable
        }
    }

    func currentGrant(using load: @escaping @Sendable (URLRequest) async throws -> Data) async throws -> Grant {
        try Task.checkCancellation()
        guard !signedOut else { throw ChatGPTError.signIn }
        if credentials.needsRefresh { credentials = try await credentials.refresh(using: load) }
        try Task.checkCancellation()
        guard !signedOut else { throw ChatGPTError.signIn }
        return credentials.grant
    }

    func respond(_ body: Data) async throws -> FormattingResult {
        let grant = try await currentGrant(using: Self.send)
        var request = Self.request("responses", grant: grant)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = body
        try Task.checkCancellation()
        let (bytes, response) = try await Self.http.bytes(for: request)
        try Self.check(response, for: request)
        return try await Self.parseStream(bytes.lines)
    }

    static func parseStream(_ lines: some AsyncSequence<String, any Error>) async throws -> FormattingResult {
        for try await line in lines where line.hasPrefix("data:") {
            try Task.checkCancellation()
            let payload = Data(line.dropFirst(5).utf8)
            guard let event = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let type = event["type"] as? String else { throw ChatGPTError.interrupted }
            let response = event["response"] as? [String: Any]
            switch type {
            case "response.completed":
                guard let response else { throw ChatGPTError.interrupted }
                return try FormattingResult(responsesData: JSONSerialization.data(withJSONObject: response))
            case "response.failed", "error", "response.incomplete":
                let error = response?["error"] as? [String: Any] ?? event
                switch error["code"] as? String {
                case "subscription_sharing_usage_limit_exceeded": throw ChatGPTError.limit
                case "subscription_sharing_usage_unavailable": throw ChatGPTError.unavailable
                case "subscription_sharing_user_not_eligible": throw ChatGPTError.restricted
                case "subscription_sharing_unsupported_capability": throw ChatGPTError.unsupported
                case "subscription_sharing_invalid_user": throw ChatGPTError.signIn
                default: throw ChatGPTError.interrupted
                }
            default: continue
            }
        }
        throw ChatGPTError.interrupted
    }
}
