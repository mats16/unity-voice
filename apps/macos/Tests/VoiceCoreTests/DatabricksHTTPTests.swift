import Foundation
import Testing
@testable import VoiceCore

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

@Test func dispatchRechecksAfterAuthenticationAndRefresh() async throws {
    struct Stale: Error {}
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GatewayStub.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    for (host, attempts) in [("demo", 1), ("refresh", 2)] {
        let workspace = Workspace(name: host, host: "https://\(host).cloud.databricks.com?w=42")
        var events: [String] = []
        do {
            _ = try await DatabricksHTTP.post(workspace: workspace, body: Data(), token: { rejected in
                events.append("authenticate")
                return rejected == nil ? "old" : "new"
            }, session: session, beforeSend: {
                events.append("verify")
                if events.count == attempts * 2 { throw Stale() }
            })
            Issue.record("Dispatched after the image became stale")
        } catch is Stale {}
        #expect(events == Array(repeating: ["authenticate", "verify"], count: attempts).flatMap { $0 })
    }
    if DatabricksCLI.executable != nil {
        await #expect(throws: Stale.self) {
            try await DatabricksCLI.run(["--version"], beforeSend: { throw Stale() })
        }
    }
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
