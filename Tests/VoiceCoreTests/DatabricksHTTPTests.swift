import Foundation
import Testing
@testable import VoiceCore

@Test func cliProfilesPreserveRoutingAndAuth() throws {
    let data = Data("""
        {"profiles":[
          {"name":"demo","host":"https://demo.cloud.databricks.com","workspace_id":"42","auth_type":"databricks-cli"},
          {"name":"both","host":"https://demo.cloud.databricks.com?o=42&w=42","workspace_id":"42","auth_type":"databricks-cli"},
          {"name":"conflict","host":"https://demo.cloud.databricks.com?w=1","workspace_id":"42"},
          {"name":"pat","host":"https://test.cloud.databricks.com","auth_type":""},
          {"name":"missing"}
        ]}
        """.utf8)
    let connections = try Workspace.connections(from: data, config: """
        [demo]
        host = https://demo.cloud.databricks.com
        [both]
        host = https://demo.cloud.databricks.com?o=42
        """)
    #expect(connections.map(\.oauth) == [true, true, false])
    let routed = "https://demo.cloud.databricks.com?w=42"
    #expect(connections.map(\.workspace.host) == [routed, routed, "https://test.cloud.databricks.com"])
    let saved = Data(#"{"name":"demo","host":"https://Demo.cloud.databricks.com:443/?o=42"}"#.utf8)
    let selected = try JSONDecoder().decode(Workspace.self, from: saved)
    #expect(selected.matches(connections.map(\.workspace)))
    #expect(Set([selected, connections[0].workspace]).count == 1)
}

@Test func onlyLoginCanAdoptDiscoveredRoutingID() throws {
    let origin = "https://demo.cloud.databricks.com"
    let requested = try Workspace.newProfile(url: origin)
    let saved = Workspace(name: requested.name, host: origin + "?w=42")
    let changed = Workspace(name: requested.name, host: origin + "?w=43")
    let other = Workspace(name: requested.name, host: "https://other.cloud.databricks.com?w=42")
    #expect(requested.resolvedAfterLogin(in: [requested]) == requested)
    #expect(requested.resolvedAfterLogin(in: [saved]) == saved)
    #expect(!requested.matches([saved]))
    #expect(requested.resolvedAfterLogin(in: [other]) == nil)
    #expect(requested.resolvedAfterLogin(in: [saved, changed]) == nil)
    #expect(saved.resolvedAfterLogin(in: [changed]) == nil)
    #expect(saved.resolvedAfterLogin(in: [requested]) == nil)
    let gateway = Gateway(profile: saved.name, expectedHost: saved.host, model: "system.ai.demo", effort: "")
    try gateway.validateDestination([saved])
    #expect(throws: VoiceError.self) { try gateway.validateDestination([changed]) }
}

@Test func cliListingCannotDropConfiguredRoutingID() throws {
    let data = Data(#"{"profiles":[{"name":"query","host":"https://demo.cloud.databricks.com","auth_type":"databricks-cli"}]}"#.utf8)
    let config = """
        [other]
        host = https://demo.cloud.databricks.com?w=1
        [query]
        host = https://demo.cloud.databricks.com?o=42
        auth_type = databricks-cli
        """
    let selected = try #require(Workspace.connections(from: data, config: config).first?.workspace)
    #expect(selected.host == "https://demo.cloud.databricks.com?w=42")
    let host = "https://demo.cloud.databricks.com?o=42"
    for value in ["\"\(host)\"", "'\(host)'", "\(host) ; note", "\"\(host)\" # note", "\(host) # note"] {
        let profiles = try Workspace.connections(from: data, config: config.replacing(host, with: value))
        #expect(selected.matches(profiles.map(\.workspace)))
    }
    let tabListing = Data(#"{"profiles":[{"name":"query","host":"https://demo.cloud.databricks.com?o=42\t# note","auth_type":"databricks-cli"}]}"#.utf8)
    let tabConfig = config.replacing(host, with: "\(host)\t# note")
    #expect(try Workspace.connections(from: tabListing, config: tabConfig).isEmpty)
    let changed = try Workspace.connections(from: data, config: config.replacing("42", with: "43"))
    #expect(!selected.matches(changed.map(\.workspace)))
    let conflicting = Data(#"{"profiles":[{"name":"query","host":"https://demo.cloud.databricks.com","workspace_id":"43","auth_type":"databricks-cli"}]}"#.utf8)
    #expect(try Workspace.connections(from: conflicting, config: config).isEmpty)
    #expect(try Workspace.connections(from: data, config: config.replacing("demo.", with: "other.")).isEmpty)
}

@Test func unsupportedOAuthProfileRemainsVisibleButCannotAuthenticate() async throws {
    let data = Data(#"{"profiles":[{"name":"custom","host":"https://custom.example.org","auth_type":"databricks-cli"}]}"#.utf8)
    let config = "[custom]\nhost = https://custom.example.org?w=42"
    let connection = try #require(Workspace.connections(from: data, config: config).first)
    #expect(connection.oauth)
    #expect(connection.workspace.host == "https://custom.example.org?w=42")
    do {
        _ = try await DatabricksHTTP.post(workspace: connection.workspace, body: Data(), token: { _ in
            Issue.record("Unexpected authentication")
            throw CancellationError()
        })
        Issue.record("Unexpected response")
    } catch let error as VoiceError {
        #expect(error.localizedDescription.contains("ドメイン"))
    }
}

@Test func invalidDestinationStopsBeforeAuthentication() async {
    for host in ["http://demo.cloud.databricks.com", "https://demo.cloud.databricks.com.example.org",
                 "https://demo.cloud.databricks.com?w=1&other=2", "https://demo.cloud.databricks.com?w=1&w=2",
                 "https://demo.cloud.databricks.com/other"] {
        await #expect(throws: VoiceError.self) {
            try await DatabricksHTTP.post(workspace: Workspace(name: "demo", host: host), body: Data(), token: { _ in
                Issue.record("Unexpected authentication")
                throw CancellationError()
            })
        }
    }
}

@Test func cancelledAuthenticationDoesNotSend() async {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GatewayStub.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let workspace = Workspace(name: "demo", host: "https://demo.cloud.databricks.com?w=42")
    let task = Task {
        try await DatabricksHTTP.post(workspace: workspace, body: Data(), token: { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return "new"
        }, session: session)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

private final class GatewayStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if request.url?.host == "demo.cloud.databricks.com" { Issue.record("Sent after cancellation") }
        let url = request.url!
        let bearer = request.value(forHTTPHeaderField: "Authorization")
        guard request.httpMethod == "POST", url.path == "/ai-gateway/mlflow/v1/responses", url.query == nil,
              request.value(forHTTPHeaderField: "Content-Type") == "application/json",
              request.value(forHTTPHeaderField: "X-Databricks-Workspace-Id") == "42",
              bearer == "Bearer old" || bearer == "Bearer new" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let status = Int(url.host!.split(separator: ".")[0]) ?? (bearer == "Bearer old" ? 401 : 200)
        if status < 0 {
            client?.urlProtocol(self, didFailWithError: URLError(URLError.Code(rawValue: status)))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "12"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("private body".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func inferenceRefreshesOnlyOnceOnUnauthorized() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GatewayStub.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    for (scenario, message) in [("refresh", ""), ("401", "ログイン"), ("403", "権限"), ("404", "モデル"),
                                ("400", "effort"), ("429", "12 秒"), ("503", "一時的"), ("307", "307"),
                                ("-1001", "タイムアウト"), ("-1005", "途切れ"), ("-1009", "ネットワーク")] {
        let workspace = Workspace(name: "demo", host: "https://\(scenario).CLOUD.databricks.com:443/?workspace_id=42")
        var refreshes: [Bool] = []
        do {
            let data = try await DatabricksHTTP.post(workspace: workspace, body: Data("{}".utf8), token: { rejected in
                refreshes.append(rejected == "old")
                guard refreshes.count <= 2 else { throw VoiceError("unexpected retry") }
                return rejected == nil ? "old" : "new"
            }, session: session)
            #expect(scenario == "refresh")
            #expect(data == Data("private body".utf8))
        } catch {
            #expect(!message.isEmpty && error.localizedDescription.contains(message))
            #expect(!error.localizedDescription.contains("private body"))
        }
        #expect(refreshes == (["refresh", "401"].contains(scenario) ? [false, true] : [false]))
    }
}
