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
    let provider = DatabricksProvider(workspace: saved, model: "system.ai.demo", effort: "")
    try provider.validateDestination([saved])
    #expect(throws: VoiceError.self) { try provider.validateDestination([changed]) }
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

@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_PROFILE"] != nil))
func repeatedProfileLookup() async throws {
    let name = try #require(ProcessInfo.processInfo.environment["VOICE_TEST_PROFILE"])
    for _ in 0..<100 {
        let profiles = try await Workspace.profiles()
        #expect(profiles.contains { $0.name == name })
    }
}

@Test func workspaceLoginUsesOnlyTheWorkspaceAndRoutingID() throws {
    let url = " https://Demo.cloud.databricks.com/editor/abc?o=123&other=ignored#page "
    let profile = try Workspace.newProfile(url: url)
    #expect(profile.host == "https://demo.cloud.databricks.com?w=123")
    #expect(profile.name == "unity-voice")
    #expect(profile.loginArguments.starts(with: ["auth", "login", "--host", profile.host,
                                                 "--profile", profile.name, "--client-id", "databricks-cli"]))
    for host in ["adb-123.4.azuredatabricks.net", "demo.gcp.databricks.com"] {
        #expect(try Workspace.newProfile(url: "https://" + host).host == "https://" + host)
    }
}

@Test func invalidWorkspaceDoesNotStartLogin() {
    for url in ["", "http://demo.cloud.databricks.com", "https://accounts.cloud.databricks.com",
                "https://demo.cloud.databricks.com.other.test", "https://user@demo.cloud.databricks.com",
                "https://demo.cloud.databricks.com:8000", "https://demo.cloud.databricks.com/?o=123&w=456"] {
        #expect(throws: VoiceError.self) { try Workspace.newProfile(url: url) }
    }
}

@Test func restoredWorkspaceRequiresOriginalDestination() throws {
    let original = Workspace(name: "demo", host: "https://demo.cloud.databricks.com")
    let saved = try JSONEncoder().encode(original)
    let restored = try JSONDecoder().decode(Workspace.self, from: saved)
    let replacement = Workspace(name: original.name, host: "https://other.cloud.databricks.com")
    #expect(restored.matches([original]))
    #expect(!restored.matches([replacement]))
    #expect(!restored.matches([original, replacement]))
    #expect(!restored.matches([]))
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(original.name))
    }
}

@Test func urlSignInReusesOnlyTheSameOAuthDestination() throws {
    let bare = try Workspace.newProfile(url: "https://demo.cloud.databricks.com/editor")
    let pinned = try Workspace.newProfile(url: "https://demo.cloud.databricks.com/?o=42")
    let saved = Workspace(name: "unity-voice", host: "https://demo.cloud.databricks.com?w=42")
    let section = "[unity-voice]\nhost = https://demo.cloud.databricks.com?w=42\n"
    func target(_ requested: Workspace, _ connections: [Workspace.Connection], _ config: String) throws -> Workspace {
        try Workspace.signInTarget(.url, for: requested, connections: connections, config: config).workspace
    }
    #expect(try target(bare, [(Workspace(name: "other", host: saved.host), true)], "[other]\n") == bare)
    #expect(try target(bare, [(saved, true)], section) == saved)
    #expect(try target(pinned, [(saved, true)], section) == saved)
    let refused: [(Workspace, [Workspace.Connection], String)] = [
        (bare, [(saved, false)], section),
        (try Workspace.newProfile(url: "https://demo.cloud.databricks.com/?o=43"), [(saved, true)], section),
        (try Workspace.newProfile(url: "https://other.cloud.databricks.com"), [(saved, true)], section),
        (pinned, [(Workspace(name: "unity-voice", host: "https://demo.cloud.databricks.com"), true)], "[unity-voice]\n"),
        (bare, [], "[ unity-voice ]\nhost = https://accounts.cloud.databricks.com\n"),
        (bare, [], "[Unity-Voice]\n"),
        (bare, [(Workspace(name: "UNITY-VOICE", host: saved.host), true)], "[UNITY-VOICE]\n"),
        (bare, [(saved, true)], section + section),
    ]
    for (requested, connections, config) in refused {
        #expect(throws: VoiceError.self) { try target(requested, connections, config) }
    }
    let renamed = Workspace(name: "demo", host: bare.host)
    #expect(throws: VoiceError.self) { try target(renamed, [], "") }
}

@Test func existingProfileSignInRequiresTheExactProfile() throws {
    let oauth = Workspace(name: "demo", host: "https://demo.cloud.databricks.com?w=42")
    let pat = Workspace(name: "pat", host: "https://dbc.example.com")
    let connections = [(workspace: oauth, oauth: true), (workspace: pat, oauth: false)]
    let config = "[demo]\n[pat]\n"
    func target(_ method: Workspace.SignInMethod, _ requested: Workspace, _ config: String = config,
                _ listed: [Workspace.Connection] = connections) throws -> Workspace.Connection {
        try Workspace.signInTarget(method, for: requested, connections: listed, config: config)
    }
    for method in [Workspace.SignInMethod.profile, .browser] {
        let chosen = try target(method, oauth)
        #expect(chosen.workspace == oauth && chosen.oauth)
        let upper = Workspace(name: "DEMO", host: "https://other.cloud.databricks.com")
        for profile in [oauth, upper] {
            #expect(try target(method, profile, config + "[DEMO]\n[ demo ]\n", connections + [(upper, true)]).workspace == profile)
        }
        #expect(throws: VoiceError.self) { try target(method, Workspace(name: "demo", host: "https://demo.cloud.databricks.com")) }
        #expect(throws: VoiceError.self) { try target(method, oauth, config + "[demo]\n") }
        #expect(throws: VoiceError.self) { try target(method, Workspace(name: "missing", host: oauth.host)) }
    }
    let chosen = try target(.profile, pat)
    #expect(chosen.workspace == pat && !chosen.oauth)
    #expect(throws: VoiceError.self) { try target(.browser, pat) }
    let foreign = Workspace(name: "foreign", host: "https://dbc.example.com")
    #expect(throws: VoiceError.self) { try target(.profile, foreign, "[foreign]\n", [(foreign, true)]) }
}

@Test func signInReadsOnlyAVerifiedUserName() throws {
    #expect(try Workspace.userName(Data(#"{"id":"7","userName":" user@example.com\n"}"#.utf8)) == "user@example.com")
    for json in [#"{"userName":"user@example.com"}"#, #"{"id":"7","userName":""}"#, #"{"id":"7","userName":"a\u0007b"}"#, "[]"] {
        #expect(throws: VoiceError.self) { try Workspace.userName(Data(json.utf8)) }
    }
}
