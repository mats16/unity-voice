import Foundation
import Testing
@testable import VoiceCore

@Test func chatGPTRegistersOnceAndBindsTheCallback() throws {
    let redirect = URL(string: "http://127.0.0.1:54321/auth/callback")!
    let first = ChatGPTSession.Authorization(hostID: "urn:uuid:test", clientID: nil)
    let next = ChatGPTSession.Authorization(hostID: first.hostID, clientID: "issued")
    let url = first.url(redirect: redirect)
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(url.host == "auth.openai.com" && url.path == "/api/accounts/authorize")
    #expect(items.contains(URLQueryItem(name: "client_id", value: "dynamic_agent_client")))
    #expect(items.contains(URLQueryItem(name: "agent_name_hint", value: "Unity Voice")))
    #expect(items.contains(URLQueryItem(name: "redirect_uri", value: redirect.absoluteString)))
    #expect(items.contains { $0.name == "code_challenge" && $0.value?.count == 43 })
    #expect(!url.absoluteString.contains(first.verifier))
    #expect(!next.url(redirect: redirect).absoluteString.contains("agent_name_hint"))
    #expect(!next.url(redirect: redirect).absoluteString.contains("prompt=consent"))
    #expect(next.url(redirect: redirect, requestConsent: true).absoluteString.contains("prompt=consent"))
    #expect(first.state != next.state && first.nonce != next.nonce && first.verifier != next.verifier)
    func callback(_ query: String) -> URL { URL(string: redirect.absoluteString + "?" + query)! }
    let code = "code=a%2Bb%26c&state=" + first.state
    let fields = try first.exchange(callback(code + "&client_id=issued"))
    #expect(fields["client_id"] == "issued" && fields["redirect_uri"] == redirect.absoluteString)
    #expect(fields["code_verifier"] == first.verifier)
    #expect(String(decoding: ChatGPTSession.form(fields), as: UTF8.self).contains("code=a%2Bb%26c"))
    for query in [code, code + "&client_id=dynamic_agent_client", code + "&client_id=issued&code=second",
                  code + "&client_id=issued&error=access_denied", "state=other&code=test&client_id=issued"] {
        #expect(throws: (any Error).self) { try first.exchange(callback(query)) }
    }
    let reauth = "code=test&state=" + next.state
    #expect(try next.exchange(callback(reauth))["client_id"] == "issued")
    #expect(throws: ChatGPTError.self) { try next.exchange(callback(reauth + "&client_id=other")) }
}

private func grant(_ scope: String) throws -> ChatGPTSession.Grant {
    let data = Data(#"{"access_token":"test","token_type":"Bearer","scope":"\#(scope)","expires_in":3600}"#.utf8)
    return try JSONDecoder().decode(ChatGPTSession.Grant.self, from: data)
}

@Test func chatGPTRequiresPermissionAndAnAvailableModel() throws {
    for scope in ["", "openid email resource.invoke", "chatgpt.tokens.use.direct.extra"] {
        #expect(throws: ChatGPTError.permission) { try grant(scope).validate() }
    }
    let access = try grant("openid chatgpt.tokens.use.direct resource.invoke")
    try access.validate()
    let models = try ChatGPTSession.catalog(Data(#"{"models":[{"slug":"test","display_name":"Test","visibility":"list"},{"slug":"other","display_name":"Other","visibility":"hide"}]}"#.utf8))
    #expect(models.map(\.slug) == ["test"])
    let login = ChatGPTSession.Credentials(clientID: "issued", subject: "test", email: nil, grant: access, received: Date())
    let session = ChatGPTSession(credentials: login, models: models)
    let locale = Locale(identifier: "ja_JP")
    let words = "これは発話です。"
    let custom = ChatGPTProvider(session: session, model: "test", effort: "low")
    let data = try custom.requestBody(for: TranscriptFormatter().input(for: words))
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect((json["reasoning"] as? [String: String])?["effort"] == "low")
    #expect(json["model"] as? String == "test")
    let unknown = ChatGPTProvider(session: session, model: "other")
    #expect(throws: VoiceError.self) { try unknown.requestBody(for: TranscriptFormatter().input(for: words)) }
    for target in [nil, Locale(identifier: "en_US")] {
        let input = try TranscriptFormatter(locale: locale, target: target).input(for: words)
        let data = try ChatGPTProvider(session: session, model: "test").requestBody(for: input)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(body.keys) == ["model", "input", "instructions", "store", "stream"])
        #expect(body["store"] as? Bool == false && body["stream"] as? Bool == true)
        #expect(body["input"] as? [[String: String]] == [["role": "user", "content": words]])
        let instruction = try #require(body["instructions"] as? String)
        #expect(instruction.contains("ja_JP") && instruction.contains("en_US") == (target != nil))
    }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_KEYCHAIN"] == "1"))
func chatGPTKeychainRestoresRotatesAndSignsOut() async throws {
    let client = "test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: client))
    defer { defaults.removePersistentDomain(forName: client) }
    defaults.set(["client": client, "subject": "test"], forKey: "chatGPTRegistration")
    let keychain = ChatGPTKeychain(clientID: client)
    let original = Data(#"{"access_token":"test","token_type":"Bearer","refresh_token":"old","scope":"chatgpt.tokens.use.direct","expires_in":3600}"#.utf8)
    let grant = try JSONDecoder().decode(ChatGPTSession.Grant.self, from: original)
    let expired = ChatGPTSession.Credentials(clientID: client, subject: "test", email: "user@example.com", grant: grant, received: .distantPast)
    #expect(try keychain.read() == nil)
    try keychain.save(expired, initial: true)
    defer { try? keychain.remove() }
    try ChatGPTSession.checkAccountSwitch(to: client, defaults: defaults)
    for choice in ["other", nil] {
        #expect(throws: ChatGPTError.logoutRequired) {
            try ChatGPTSession.checkAccountSwitch(to: choice, defaults: defaults)
        }
        #expect(try keychain.read() != nil)
    }
    await #expect(throws: ChatGPTError.signIn) {
        try await ChatGPTSession.restore(client: client, subject: "other") { _ in throw ChatGPTError.unavailable }
    }
    let models = Data(#"{"models":[{"slug":"test","display_name":"Test","visibility":"list"}]}"#.utf8)
    let restored = try await ChatGPTSession.restore(client: client, subject: "test") { request in
        if request.url?.host == "auth.openai.com" {
            let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
            #expect(body.contains("refresh_token=old") && body.contains("client_id=" + client))
            return Data(#"{"access_token":"new","refresh_token":"rotated","token_type":"Bearer","expires_in":3600}"#.utf8)
        }
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/models")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer new")
        return models
    }
    #expect(restored?.email == expired.email)
    #expect(try keychain.read()?.grant.refresh_token == "rotated")
    await #expect(throws: ChatGPTError.unavailable) {
        try await ChatGPTSession.restore(client: client, subject: "test") { _ in throw ChatGPTError.unavailable }
    }
    let resumed = try await ChatGPTSession.restore(client: client, subject: "test") { request in
        #expect(request.url?.path == "/v1/models")
        return models
    }
    let active = try #require(resumed)
    let revoked = try await ChatGPTSession.signOut(active, defaults: defaults) { request in
        #expect(request.url?.absoluteString == "https://auth.openai.com/api/accounts/oauth/revoke")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        let fields = String(decoding: try #require(request.httpBody), as: UTF8.self).split(separator: "&").map(String.init)
        #expect(Set(fields) == ["client_id=" + client, "token=rotated", "token_type_hint=refresh_token"])
        #expect(try keychain.read() != nil)
        return Data()
    }
    #expect(revoked)
    #expect(try keychain.read() == nil)
    try ChatGPTSession.checkAccountSwitch(to: "other", defaults: defaults)
    try ChatGPTSession.checkAccountSwitch(to: nil, defaults: defaults)
    #expect(throws: VoiceError.self) { try keychain.save(expired, initial: false) }
    try keychain.save(expired, initial: true)
    await #expect(throws: ChatGPTError.unavailable) {
        try await ChatGPTSession.restore(client: client, subject: "test") { request in
            if request.url?.path == "/v1/models" { throw ChatGPTError.unavailable }
            return Data(#"{"access_token":"new","token_type":"Bearer","expires_in":3600}"#.utf8)
        }
    }
    #expect(try keychain.read()?.grant.refresh_token == "old")
    let offline = try await ChatGPTSession.signOut(nil, defaults: defaults) { request in
        #expect(String(decoding: try #require(request.httpBody), as: UTF8.self).contains("token=old"))
        throw URLError(.notConnectedToInternet)
    }
    #expect(!offline)
    #expect(try keychain.read() == nil)
    try keychain.save(expired, initial: true)
    await #expect(throws: ChatGPTSession.SignedOut.self) {
        try await ChatGPTSession.restore(client: client, subject: "test") { _ in throw ChatGPTError.signIn }
    }
    #expect(try keychain.read() == nil)
    try keychain.save(expired, initial: true)
    let (refreshes, requested) = AsyncStream.makeStream(of: Void.self)
    let (results, respond) = AsyncStream.makeStream(of: Data.self)
    let restoring = Task {
        defer { requested.finish() }
        return try await ChatGPTSession.restore(client: client, subject: "test") { request in
            try #require(request.url?.path == "/api/accounts/oauth/token")
            requested.yield(())
            guard let data = await results.first(where: { _ in true }) else { throw CancellationError() }
            return data
        }
    }
    for await _ in refreshes { break }
    restoring.cancel()
    respond.yield(Data(#"{"access_token":"fresh","refresh_token":"replacement","token_type":"Bearer","expires_in":3600}"#.utf8))
    respond.finish()
    await #expect(throws: CancellationError.self) { try await restoring.value }
    #expect(try keychain.read()?.grant.refresh_token == "replacement")
    let retried = try await ChatGPTSession.restore(client: client, subject: "test") { request in
        try #require(request.url?.path == "/v1/models")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh")
        return models
    }
    #expect(retried != nil)
    try keychain.save(expired, initial: false)
    let previous = ChatGPTSession(credentials: expired, models: try ChatGPTSession.catalog(models))
    let (rotating, startedRefresh) = AsyncStream.makeStream(of: Void.self)
    let (pending, complete) = AsyncStream.makeStream(of: Data.self)
    let recording = Task {
        defer { startedRefresh.finish() }
        return try await previous.currentGrant { _ in
            startedRefresh.yield(())
            guard let data = await pending.first(where: { _ in true }) else { throw CancellationError() }
            return data
        }
    }
    for await _ in rotating { break }
    recording.cancel()
    let returning = Task {
        try await ChatGPTSession.restore(client: client, subject: "test") { request in
            guard request.url?.path == "/v1/models" else {
                Issue.record("更新中のトークンを再使用しました")
                throw ChatGPTError.signIn
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer resumed")
            return models
        }
    }
    try await Task.sleep(for: .milliseconds(100))
    complete.yield(Data(#"{"access_token":"resumed","refresh_token":"after-switch","token_type":"Bearer","expires_in":3600}"#.utf8))
    complete.finish()
    await #expect(throws: CancellationError.self) { try await recording.value }
    #expect(try await returning.value != nil)
    #expect(try keychain.read()?.grant.refresh_token == "after-switch")
    let stale = ChatGPTSession(credentials: expired, models: try ChatGPTSession.catalog(models))
    let latest = try await stale.currentGrant { _ in
        Issue.record("更新済みの認証情報を再度更新しました")
        throw ChatGPTError.signIn
    }
    #expect(latest.access_token == "resumed")
    try keychain.save(expired, initial: false)
    let session = ChatGPTSession(credentials: expired, models: try ChatGPTSession.catalog(models))
    let (started, signal) = AsyncStream.makeStream(of: Bool.self)
    let (responses, reply) = AsyncStream.makeStream(of: Data.self)
    let caller = Task {
        try await session.currentGrant { _ in
            signal.yield(true)
            guard let data = await responses.first(where: { _ in true }) else { throw CancellationError() }
            return data
        }
    }
    for await _ in started { break }
    caller.cancel()
    let logout = Task {
        try await ChatGPTSession.signOut(session, defaults: defaults) { request in
            let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
            let saved = try keychain.read()
            #expect(body.contains("token=latest"))
            #expect(saved?.grant.refresh_token == "latest")
            return Data()
        }
    }
    while defaults.string(forKey: "chatGPTPendingLogout") == nil { await Task.yield() }
    reply.yield(Data(#"{"access_token":"fresh","refresh_token":"latest","token_type":"Bearer","expires_in":3600}"#.utf8))
    await #expect(throws: CancellationError.self) { try await caller.value }
    #expect(try await logout.value)
    #expect(try keychain.read() == nil)
    await #expect(throws: ChatGPTError.signIn) { try await session.currentGrant { _ in throw ChatGPTError.unavailable } }
    try keychain.save(expired, initial: true)
    defaults.set(client, forKey: "chatGPTPendingLogout")
    await #expect(throws: ChatGPTSession.SignedOut.self) {
        try await ChatGPTSession.resumeLogout(defaults: defaults) { _ in throw ChatGPTError.signIn }
    }
    #expect(try keychain.read() == nil)
    #expect(defaults.string(forKey: "chatGPTPendingLogout") == nil)
}

@Test func chatGPTKeepsWorkspaceRegistrations() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let first = ["client": "one", "subject": "same"]
    let second = ["client": "two", "subject": "same"]
    defaults.set(first, forKey: "chatGPTRegistration")
    ChatGPTSession.remember(second, defaults: defaults)
    ChatGPTSession.remember(first, defaults: defaults)
    #expect(ChatGPTSession.registrations(defaults) == [first, second])
    #expect(defaults.dictionary(forKey: "chatGPTRegistration")?["client"] as? String == "one")
}

@Test func chatGPTInsertsOnlyCompletedOutput() async throws {
    let delta = #"data: {"type":"response.output_text.delta","delta":"途中"}"#
    let done = #"data: {"type":"response.completed","response":{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"完了"}]}]}}"#
    func parse(_ lines: [String]) async throws -> String {
        let stream = AsyncThrowingStream<String, any Error> { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        }
        return try await ChatGPTSession.parseStream(stream).text
    }
    #expect(try await parse([delta, "", "event: response.completed", done]) == "完了")
    for lines in [[delta], [delta, "data: [DONE]"], [delta, #"data: {"type":"response.incomplete"}"#, done],
                  [done.replacing("output_text", with: "refusal")]] {
        await #expect(throws: (any Error).self) { try await parse(lines) }
    }
    let limit = #"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#
    await #expect(throws: ChatGPTError.limit) { try await parse([delta, limit, done]) }
}
