import SwiftUI
import Testing
@testable import VoiceCore
@testable import univo

@MainActor @Test func recordingRequestsLeaveInstallationAlone() {
    _ = NSApplication.shared
    let app = univo.App()
    app.cliState = .installing
    app.message = "インストール中"
    for mode in Mode.allCases {
        app.hotKeyPressed(mode)
        app.toggleRecording(mode)
        #expect(app.cliState == .installing)
        #expect(app.message == "インストール中")
        #expect(!app.busy)
    }
}

// Keep temporary UserDefaults values isolated across suspension points.
@MainActor @Suite(.serialized)
struct AppPreferenceTests {
    @Test func recordingRequiresTheSelectedProviderToBeReady() throws {
        _ = NSApplication.shared
        let app = univo.App()
        let saved = UserDefaults.standard.data(forKey: "workspace")
        defer { UserDefaults.standard.set(saved, forKey: "workspace") }
        let workspace = Workspace(name: "demo", host: "https://demo.cloud.databricks.com?w=1")
        let changed = Workspace(name: workspace.name, host: "https://demo.cloud.databricks.com?w=2")
        app.tour = .translation
        app.provider = .databricks
        app.chatGPT = try sampleSession()
        app.selectedWorkspace = workspace
        app.profiles = [workspace]
        #expect(!app.configured && app.makeRecordingRun(.translate) == nil)
        app.cliState = .ready
        app.addingWorkspace = true
        #expect(!app.configured && app.makeRecordingRun(.translate) == nil)
        app.addingWorkspace = false
        #expect(app.configured && (app.makeRecordingRun(.translate)?.provider as? DatabricksProvider)?.expectedHost == workspace.host)
        for profiles in [[changed], [workspace, changed], [workspace, workspace], []] {
            app.profiles = profiles
            #expect(!app.configured && app.makeRecordingRun(.translate) == nil)
        }
        app.provider = .chatGPT
        #expect(app.configured && app.makeRecordingRun(.translate) != nil)
    }

    @Test func practiceIsIsolated() throws {
        let workspace = try Workspace.newProfile(url: "https://demo.cloud.databricks.com")
        _ = NSApplication.shared
        let app = univo.App()
        let saved = UserDefaults.standard.data(forKey: "workspace")
        defer { UserDefaults.standard.set(saved, forKey: "workspace") }
        app.latest = "直前の翻訳"
        app.provider = .databricks
        app.raw = "元の発話"
        app.tour = .keys
        app.hotKeyPressed(.translate)
        #expect(!app.shortcutVerified)
        app.hotKeyPressed(.dictate)
        #expect(app.shortcutVerified)
        #expect(!app.busy)
        app.tour = .translation
        app.toggleRecording(.dictate)
        #expect(!app.busy && app.tour == .translation)
        app.cliState = .ready
        app.profiles = [workspace]
        app.selectedWorkspace = workspace
        let practice = try #require(app.makeRecordingRun(.translate))
        guard case .practice = practice.delivery else {
            Issue.record("ツアー中に外部入力が有効になっています")
            return
        }
        #expect((practice.provider as? DatabricksProvider)?.expectedHost == workspace.host)
        #expect(practice.formatter.target?.identifier == app.targetLanguage)
        app.deliver(practice, words: "こんにちは", output: "Hello")
        #expect(app.practiceText == "Hello")
        app.deliver(practice, words: "未翻訳", output: nil)
        #expect(app.practiceText.isEmpty)
        app.tour = .done
        #expect(app.practiceText.isEmpty)
        #expect(app.raw == "元の発話" && app.latest == "直前の翻訳")
        app.tour = nil
        let normal = try #require(app.makeRecordingRun(.dictate))
        #expect((normal.provider as? DatabricksProvider)?.expectedHost == workspace.host)
        #expect(normal.formatter.target == nil)
        if case .practice = normal.delivery { Issue.record("通常の入力が練習扱いになっています") }
        app.provider = .chatGPT
        #expect(!app.configured && app.makeRecordingRun(.dictate) == nil)
        app.chatGPT = try sampleSession()
        app.cliState = .missing
        app.addingWorkspace = true
        let chat = try #require(app.makeRecordingRun(.translate))
        #expect(chat.formatter.target?.identifier == app.targetLanguage)
        #expect(chat.provider is ChatGPTProvider)
        app.chatGPT = nil
        #expect(!app.configured && app.makeRecordingRun(.dictate) == nil)
        #expect((normal.provider as? DatabricksProvider)?.expectedHost == workspace.host)
    }

    @Test func failedChatGPTSwitchPreservesDatabricks() async throws {
        _ = NSApplication.shared
        let app = univo.App()
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "provider")
        let model = defaults.string(forKey: "chatGPTModel")
        let workspace = defaults.data(forKey: "workspace")
        defer {
            defaults.set(previous, forKey: "provider")
            defaults.set(model, forKey: "chatGPTModel")
            defaults.set(workspace, forKey: "workspace")
        }
        defaults.set("databricks", forKey: "provider")
        app.provider = .databricks
        app.cliState = .ready
        app.profiles = [try Workspace.newProfile(url: "https://example.cloud.databricks.com")]
        app.selectedWorkspace = app.profiles[0]
        app.tour = .translation
        let warning = ChatGPTSession.SignedOut(errorDescription: ChatGPTSession.localLogoutMessage)
        for failure in [CancellationError(), ChatGPTError.permission, warning] as [any Error] {
            let (attempts, signal) = AsyncStream.makeStream(of: Bool.self)
            app.selectProvider(.chatGPT) { signal.yield(true); throw failure }
            for await _ in attempts { break }
            #expect((app.makeRecordingRun(.translate)?.provider as? DatabricksProvider)?.expectedHost == app.profiles[0].host)
            #expect(univo.App().provider == .databricks)
            #expect(app.chatGPTNeedsLogout == !(failure is ChatGPTSession.SignedOut))
        }
        #expect(app.message == ChatGPTSession.localLogoutMessage)
        app.chatGPT = try sampleSession()
        app.selectProvider(.chatGPT)
        #expect(app.provider == .chatGPT && univo.App().provider == .chatGPT)
    }

    private func sampleSession() throws -> ChatGPTSession {
        let data = Data(#"{"access_token":"test","token_type":"Bearer","scope":"chatgpt.tokens.use.direct","expires_in":3600}"#.utf8)
        let grant = try JSONDecoder().decode(ChatGPTSession.Grant.self, from: data)
        let login = ChatGPTSession.Credentials(clientID: "sample", subject: "sample", email: "user@example.com", grant: grant, received: Date())
        return ChatGPTSession(credentials: login,
                              models: [.init(slug: "test", display_name: "Test model", visibility: "list")])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
    func renderScreens() async throws {
        #expect(univo.App.Provider.chatGPT.logo?.isValid == true)
        #expect(univo.App.Provider.databricks.logo?.isValid == true)
        let path = try #require(ProcessInfo.processInfo.environment["VOICE_UI_DIR"])
        _ = NSApplication.shared
        let app = univo.App()
        let defaults = UserDefaults.standard
        let saved = ["model", "effort", "chatGPTModel", "language", "workspace"].map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved { defaults.set(value, forKey: key) }
        }
        app.databricksModel = DatabricksProvider.recommendedModel
        app.databricksEffort = DatabricksProvider.recommendedEffort
        app.provider = .databricks
        app.cliState = .ready
        app.profiles = [Workspace(name: "univo-example-workspace-00000001", host: "https://example-workspace.cloud.databricks.com")]
        app.selectedWorkspace = app.profiles[0]
        app.microphone = true
        app.trusted = true
        app.languages = ["ja_JP", "en_US"]
        app.language = "ja_JP"
        app.modifierState = .ready
        app.shortcutStyle = .fn
        let window = app.settings
        defer { window.close() }
        window.orderBack(nil)
        let view = try #require(window.contentView)
        func snapshot(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(280))
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(filePath: path).appending(path: name + ".png"))
        }
        window.appearance = NSAppearance(named: .aqua)
        for step in TourStep.allCases {
            app.tour = step
            if step == .keys { app.hotKeyPressed(.dictate) }
            try await snapshot(String(describing: step))
        }
        app.tour = .welcome
        app.showWorkspace = true
        app.addingWorkspace = true
        try await snapshot("login")
        let profiles = app.profiles
        app.profiles = []
        try await snapshot("empty-workspace")
        app.profiles = profiles
        app.showWorkspace = false
        app.addingWorkspace = false
        app.tour = nil
        try await snapshot("settings")
        app.pane = .advanced
        try await snapshot("databricks-advanced")
        app.chatGPTClients = ["test-12345678"]
        app.pane = .account
        try await snapshot("databricks-saved-account")
        app.message = ChatGPTSession.localLogoutMessage
        try await snapshot("databricks-local-logout")
        app.message = ""
        app.chatGPT = try sampleSession()
        try await snapshot("databricks-loaded-chatgpt")
        app.chatGPT = nil
        app.signIn { throw ChatGPTError.logoutRequired }
        while app.loginBusy { await Task.yield() }
        #expect(app.chatGPTNeedsLogout && app.provider == .databricks && app.configured)
        try await snapshot("databricks-retained-chatgpt")
        app.chatGPTNeedsLogout = false
        app.chatGPTClients = []
        app.message = ""
        app.pane = .general
        app.trusted = false
        app.modifierState = .needsPermission
        try await snapshot("settings-pending")
        app.tour = .keys
        app.shortcutVerified = false
        try await snapshot("accessibility")
        app.trusted = true
        app.modifierState = .ready
        app.shortcutStyle = .capsLock
        try await snapshot("caps-lock")
        app.provider = .chatGPT
        app.cliState = .missing
        app.tour = .welcome
        try await snapshot("chatgpt")
        app.tour = nil
        app.pane = .account
        try await snapshot("chatgpt-account")
        app.chatGPTNeedsLogout = true
        try await snapshot("chatgpt-offline")
        app.chatGPTNeedsLogout = false
        window.appearance = NSAppearance(named: .darkAqua)
        app.tour = .welcome
        try await snapshot("chatgpt-dark")
        let session = try sampleSession()
        app.chatGPTModel = try #require(session.models.first?.slug)
        app.chatGPT = session
        try await snapshot("chatgpt-connected")
        app.tour = nil
        app.pane = .advanced
        #expect(session.models.contains { $0.slug == app.chatGPTModel })
        try await snapshot("chatgpt-advanced")
        app.tour = .translation
        try await snapshot("chatgpt-practice")
        app.tour = .done
        try await snapshot("dark")
    }
}

@Test func selectionRequiresExactTextAtOriginalOffsets() throws {
    let range = CFRange(location: 3, length: 2)
    let original = try #require(Destination.Selection(range: range, text: "午前"))
    #expect(original == Destination.Selection(range: range, text: "午前"))
    #expect(original != Destination.Selection(range: range, text: "午後"))
    #expect(original != Destination.Selection(range: CFRange(location: 4, length: 2), text: "午前"))
    #expect(Destination.Selection(range: range, text: nil) == nil)
    #expect(Destination.Selection(range: range, text: "午") == nil)
    #expect(Destination.Selection(range: range, text: "🍎") != nil)
    #expect(Destination.Selection(range: CFRange(location: 3, length: 0), text: nil) != nil)
}
