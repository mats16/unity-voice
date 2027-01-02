import Sparkle
import SwiftUI
import Testing
@testable import VoiceCore
@testable import UnityVoice

@MainActor @Test func recordingRequestsLeaveInstallationAlone() {
    _ = NSApplication.shared
    let app = UnityVoice.App()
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

@MainActor @Test func updatesNeverRelaunchDuringSignInOrInstallation() {
    _ = NSApplication.shared
    let app = UnityVoice.App()
    let updater = app.updates.updater
    #expect(!updater.canCheckForUpdates, "テストでは Sparkle を起動しない")
    #expect(app.updaterShouldRelaunchApplication(updater) && app.message.isEmpty)
    app.loginBusy = true
    #expect(!app.updaterShouldRelaunchApplication(updater))
    #expect(app.message.contains("再起動を見送りました"))
    #expect(app.message.contains("終了時に適用"))
    #expect(app.item.button?.title == "終了時に更新")
    #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
    app.loginBusy = false
    app.message = ""
    app.cliState = .installing
    #expect(!app.updaterShouldRelaunchApplication(updater) && !app.message.isEmpty)
    app.cliState = .ready
    #expect(app.updaterShouldRelaunchApplication(updater))
}

// Keep temporary UserDefaults values isolated across suspension points.
@MainActor @Suite(.serialized)
struct AppPreferenceTests {
    @Test func updateQuitRechecksWorkStartedAfterRelaunchApproval() throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let updater = app.updates.updater
        let delegate: SPUUpdaterDelegate = app
        #expect(app.updaterShouldRelaunchApplication(updater))
        delegate.updaterWillRelaunchApplication?(updater)
        #expect(app.applicationShouldTerminate(.shared) == .terminateNow)

        let saved = UserDefaults.standard.string(forKey: "chatGPTModel")
        defer { UserDefaults.standard.set(saved, forKey: "chatGPTModel") }
        app.tour = .translation
        app.provider = .chatGPT
        app.chatGPT = try sampleSession()
        app.chatGPTModel = "test"
        app.toggleRecording(.translate)
        #expect(app.applicationShouldTerminate(.shared) == .terminateCancel)
        #expect(app.busy)
        app.cancel()
        #expect(app.item.button?.title == "終了時に更新")
        #expect(app.item.button?.toolTip?.contains("再起動を見送りました") == true)
        #expect(app.applicationShouldTerminate(.shared) == .terminateNow)

        app.loginBusy = true
        #expect(app.applicationShouldTerminate(.shared) == .terminateCancel)
        app.loginBusy = false
        app.cliState = .installing
        #expect(app.applicationShouldTerminate(.shared) == .terminateCancel)
        delegate.updater?(updater, didFinishUpdateCycleFor: .updates, error: nil)
        #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
    }

    @Test func recordingRequiresTheSelectedProviderToBeReady() throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let saved = UserDefaults.standard.data(forKey: "workspace")
        defer { UserDefaults.standard.set(saved, forKey: "workspace") }
        let workspace = Workspace(name: "demo", host: "https://demo.cloud.databricks.com?w=1")
        let changed = Workspace(name: workspace.name, host: "https://demo.cloud.databricks.com?w=2")
        app.tour = .translation
        app.provider = .databricks
        app.chatGPT = try sampleSession()
        app.selectedWorkspace = workspace
        app.connections = [(workspace, true)]
        #expect(!app.configured && app.makeRecordingRun(.translate) == nil)
        app.cliState = .ready
        app.databricksRoute = .newWorkspace
        #expect(!app.configured && app.makeRecordingRun(.translate) == nil)
        app.databricksRoute = .workspaces
        #expect(app.configured && (app.makeRecordingRun(.translate)?.provider as? DatabricksProvider)?.expectedHost == workspace.host)
        for profiles in [[changed], [workspace, changed], [workspace, workspace], []] {
            app.connections = profiles.map { ($0, true) }
            #expect(!app.configured && app.makeRecordingRun(.translate) == nil)
        }
        app.provider = .chatGPT
        #expect(app.configured && app.makeRecordingRun(.translate) != nil)
        app.showWorkspaceURL()
        #expect(!app.configured && app.makeRecordingRun(.dictate) == nil)
        app.cancelSignIn()
        #expect(app.databricksRoute == .providers && app.makeRecordingRun(.dictate)?.provider is ChatGPTProvider)
    }

    @Test func practiceIsIsolated() async throws {
        let workspace = try Workspace.newProfile(url: "https://demo.cloud.databricks.com")
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let saved = UserDefaults.standard.data(forKey: "workspace")
        defer { UserDefaults.standard.set(saved, forKey: "workspace") }
        app.history.record(HistoryItem(mode: .translate, raw: "元の発話", output: "直前の翻訳"), needsCopy: false)
        app.provider = .databricks
        app.tour = .keys
        app.hotKeyPressed(.compose)
        #expect(!app.shortcutVerified && app.message.contains("AI 作文"))
        app.hotKeyPressed(.translate)
        #expect(!app.shortcutVerified && app.message.contains("翻訳"))
        app.hotKeyPressed(.dictate)
        #expect(app.shortcutVerified)
        #expect(!app.busy)
        app.tour = .translation
        final class PracticeWindow: NSWindow {
            var focused = true
            override var isKeyWindow: Bool { focused }
        }
        let window = PracticeWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
                                    styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = NSTextView(frame: window.contentView!.bounds)
        window.contentView = editor
        window.makeFirstResponder(editor)
        app.settings = window
        app.shortcutStyle = .capsLock
        app.menuNeedsUpdate(NSMenu())
        #expect(app.draftItem.isHidden)
        app.toggleRecording(.dictate)
        #expect(!app.busy && app.tour == .translation)
        app.cliState = .ready
        app.connections = [(workspace, true)]
        app.selectedWorkspace = workspace
        editor.insertText("前🍎後", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        let practice = try #require(app.makeRecordingRun(.translate))
        guard case .practice = practice.delivery else {
            Issue.record("ツアー中に外部入力が有効になっています")
            return
        }
        #expect((practice.provider as? DatabricksProvider)?.expectedHost == workspace.host)
        #expect(practice.formatter.target?.identifier == app.targetLanguage)
        app.history.recovery = HistoryItem(mode: .dictate, raw: "一時結果", output: nil)
        await app.deliver(practice, words: "こんにちは", output: "Hello")
        #expect(app.history.recovery == nil && app.history.items.count == 1)
        #expect(editor.string == "前Hello後")
        #expect(editor.selectedRange() == NSRange(location: 6, length: 0))
        let next = try #require(app.makeRecordingRun(.translate))
        await app.deliver(next, words: "世界", output: " world")
        #expect(editor.string == "前Hello world後")
        let moved = try #require(app.makeRecordingRun(.translate))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        await app.deliver(moved, words: "移動", output: "Moved")
        await app.deliver(moved, words: "未翻訳", output: nil)
        #expect(editor.string == "前Hello world後")
        window.focused = false
        app.menuNeedsUpdate(NSMenu())
        #expect(!app.draftItem.isHidden && app.draftItem.isEnabled)
        let external = try #require(app.makeRecordingRun(.dictate))
        if case .practice = external.delivery { Issue.record("背面のツアーに入力しようとしています") }
        app.tour = .done
        #expect(app.practiceText.isEmpty)
        #expect(app.history.items.first?.raw == "元の発話" && app.history.items.first?.text == "直前の翻訳")
        app.tour = nil
        let normal = try #require(app.makeRecordingRun(.dictate))
        #expect((normal.provider as? DatabricksProvider)?.expectedHost == workspace.host)
        #expect(normal.formatter.target == nil)
        if case .practice = normal.delivery { Issue.record("通常の入力が練習扱いになっています") }
        app.provider = .chatGPT
        #expect(!app.configured && app.makeRecordingRun(.dictate) == nil)
        app.chatGPT = try sampleSession()
        app.cliState = .missing
        app.databricksRoute = .newWorkspace
        let chat = try #require(app.makeRecordingRun(.translate))
        #expect(chat.formatter.target?.identifier == app.targetLanguage)
        #expect(chat.provider is ChatGPTProvider)
        let model = UserDefaults.standard.string(forKey: "chatGPTModel")
        defer { UserDefaults.standard.set(model, forKey: "chatGPTModel") }
        app.chatGPTModel = "test"
        app.tour = .translation
        window.focused = true
        app.practiceEditor = editor
        let button = NSButton(title: "録音して試す", target: app, action: #selector(app.togglePracticeRecording))
        editor.addSubview(button)
        editor.setSelectedRange(NSRange(location: 1, length: 5))
        try #require(window.makeFirstResponder(button) && window.firstResponder === button)
        button.performClick(nil)
        let started = app.phase.run
        app.cancel() // Cancel before yielding to the microphone task.
        try #require(window.firstResponder === editor)
        let keyboardRun = try #require(started)
        await app.deliver(keyboardRun, words: "こんにちは", output: "Hi")
        #expect(editor.string == "前Hi world後")
        app.chatGPT = nil
        #expect(!app.configured && app.makeRecordingRun(.dictate) == nil)
        #expect((normal.provider as? DatabricksProvider)?.expectedHost == workspace.host)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
    func renderScreensPracticeRecovery() async throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        app.provider = .chatGPT
        app.chatGPT = try sampleSession()
        app.tour = .list
        app.practiceText = "メモ"
        let run = try #require(app.makeRecordingRun(.dictate))
        let unavailable = RecordingRun(provider: run.provider, formatter: run.formatter, delivery: .external(nil), mode: run.mode)
        defer { app.settings.close() }
        for output in ["整文結果", nil] {
            await app.deliver(unavailable, words: "原文", output: output)
            #expect(app.tour == nil && app.pane == .history && app.history.items.first?.text == (output ?? "原文"))
            app.startTour()
            #expect(app.tour == .list && app.practiceText == "メモ")
        }
        app.showResult()
        app.chatGPT = nil
        app.toggleRecording(.dictate)
        #expect(app.preferences == .account && !app.busy)
        app.startTour()
        #expect(app.tour == .list && app.practiceText == "メモ")
        app.toggleRecording(.dictate)
        #expect(app.tour == nil && app.preferences == .account)
        app.startTour()
        #expect(app.tour == .list && app.practiceText == "メモ")
        let savedModel = UserDefaults.standard.string(forKey: "chatGPTModel")
        defer { UserDefaults.standard.set(savedModel, forKey: "chatGPTModel") }
        app.chatGPT = try sampleSession()
        let custom = UserDefaults.standard.object(forKey: "customChatGPT")
        defer { UserDefaults.standard.set(custom, forKey: "customChatGPT") }
        app.customChatGPT = true
        app.chatGPTModel = ""
        app.toggleRecording(.dictate)
        #expect(!app.busy && app.tour == nil && app.preferences == .advanced)
        app.startTour()
        #expect(app.tour == .list && app.practiceText == "メモ")
        app.openSettings()
        #expect(app.preferences == .general && app.pane == .history)
        app.dismissPreferences()
        #expect(app.preferences == nil && app.pausedPractice?.text == "メモ")
        app.settings.close()
        #expect(app.pausedPractice == nil && app.practiceText.isEmpty)
    }

    @Test func workspaceChoiceIsExplicitAndBackKeepsTheSavedEndpoint() async throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let defaults = UserDefaults.standard
        let saved = ["workspace", "provider"].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        let prod = Workspace(name: "prod", host: "https://prod.cloud.databricks.com")
        let dev = Workspace(name: "dev", host: "https://dev.cloud.databricks.com")
        let twin = Workspace(name: "shared", host: "https://a.cloud.databricks.com")
        app.provider = .databricks
        app.cliState = .ready
        app.selectedWorkspace = nil
        app.connections = [prod, dev, twin, Workspace(name: twin.name, host: "https://b.cloud.databricks.com")].map { ($0, true) }
        app.databricksRoute = .workspaces
        #expect(app.selectedWorkspace == nil && !app.configured)
        app.signIn(to: twin, via: .profile) { _, _, _ in
            Issue.record("同名プロファイルでログインを試みました")
            throw CancellationError()
        }
        #expect(app.selectedWorkspace == nil && !app.loginBusy)
        app.provider = .chatGPT
        app.chatGPT = try sampleSession()
        app.signIn(to: dev, via: .profile) { _, _, _ in throw VoiceError("接続できません") }
        while app.loginBusy { await Task.yield() }
        #expect(app.provider == .chatGPT && app.chatGPT != nil && app.selectedWorkspace == nil)
        #expect(app.databricksRoute == .failed(dev) && !app.message.isEmpty)
        app.leaveDatabricksRoute()
        let connections = app.connections
        app.signIn(to: dev, via: .profile) { _, _, _ in (dev, connections, "user@example.com") }
        #expect(app.loginBusy && app.selectedWorkspace == nil && app.databricksAttempt?.workspace == dev)
        app.signIn(to: prod, via: .profile) { _, _, _ in
            Issue.record("ログイン中に別のログインを開始しました")
            throw CancellationError()
        }
        app.showWorkspaceURL()
        app.leaveDatabricksRoute()
        #expect(app.databricksRoute == .workspaces)
        while app.loginBusy { await Task.yield() }
        let stored = try #require(defaults.data(forKey: "workspace"))
        #expect(try JSONDecoder().decode(Workspace.self, from: stored) == dev)
        #expect(app.provider == .databricks && app.databricksUserName == "user@example.com")
        #expect(app.chatGPT == nil && !app.confirmPlan)
        #expect(UnityVoice.App().databricksRoute == .account)
        app.databricksRoute = .workspaces
        app.signIn(to: prod, via: .profile) { _, _, _ in (prod, connections, "other@example.com") }
        app.cancelSignIn()
        while app.loginBusy { await Task.yield() }
        #expect(app.selectedWorkspace == dev && app.message.isEmpty)
        app.signIn(to: prod, via: .profile) { _, _, _ in throw VoiceError("接続できません") }
        while app.loginBusy { await Task.yield() }
        #expect(app.selectedWorkspace == dev && defaults.data(forKey: "workspace") == stored)
        #expect(app.databricksRoute == .failed(prod))
        app.leaveDatabricksRoute()
        app.showWorkspaceURL()
        #expect(app.databricksRoute == .newWorkspace && app.makeRecordingRun(.dictate) == nil)
        app.workspaceURL = "invalid"
        app.signInWithURL()
        #expect(!app.loginBusy && !app.message.isEmpty && app.selectedWorkspace == dev)
        app.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(app.databricksRoute == .account && app.configured)
        app.showWorkspaceURL()
        let candidate = try Workspace.newProfile(url: prod.host)
        app.signIn(to: candidate, via: .url) { _, _, beforeLogin in
            beforeLogin()
            return (candidate, [(candidate, true)], "other@example.com")
        }
        #expect(app.loginBusy)
        app.cancelSignIn()
        while app.loginBusy { await Task.yield() }
        #expect(app.databricksRoute == .account && defaults.data(forKey: "workspace") == stored)
        #expect((app.makeRecordingRun(.dictate)?.provider as? DatabricksProvider)?.expectedHost == dev.host)
        app.showWorkspaceURL()
        app.leaveDatabricksRoute()
        #expect(app.databricksRoute == .workspaces && app.configured)
        #expect(app.profiles.first == dev)
        app.leaveDatabricksRoute()
        #expect(app.databricksRoute == .account)
        app.leaveDatabricksRoute()
        #expect(app.databricksRoute == .providers && app.selectedWorkspace == dev)
        #expect((app.makeRecordingRun(.dictate)?.provider as? DatabricksProvider)?.expectedHost == dev.host)
        app.selectedWorkspace = nil
        #expect(UnityVoice.App().databricksRoute == .providers)
    }

    @Test func browserSignInRequiresReverificationAfterTheCLIStarts() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = ["workspace", "provider"].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        let app = UnityVoice.App()
        let workspace = try Workspace.newProfile(url: "https://demo.cloud.databricks.com")
        app.provider = .databricks
        app.cliState = .ready
        app.connections = [(workspace, true)]
        app.selectedWorkspace = workspace
        app.showWorkspaceURL()
        app.signIn(to: workspace, via: .url) { _, _, _ in throw VoiceError("競合") }
        while app.loginBusy { await Task.yield() }
        app.leaveDatabricksRoute()
        #expect(app.configured && app.selectedWorkspace == workspace)

        for method in [Workspace.SignInMethod.browser, .url] {
            if method == .url { app.showWorkspaceURL() }
            app.signIn(to: workspace, via: method) { _, _, beforeLogin in
                beforeLogin()
                #expect(defaults.data(forKey: "workspace") == nil)
                if method == .url { throw VoiceError("ユーザーを確認できません") }
                app.cancelSignIn()
                return (workspace, app.connections, "late@example.com")
            }
            while app.loginBusy { await Task.yield() }
            #expect(app.databricksRoute == .failed(workspace) && !app.message.isEmpty)
            #expect(app.makeRecordingRun(.dictate) == nil && app.databricksUserName == nil)
            let reopened = UnityVoice.App()
            reopened.connections = app.connections
            #expect(reopened.selectedWorkspace == nil)
            app.signIn(to: workspace, via: .profile) { _, _, _ in (workspace, app.connections, "verified@example.com") }
            while app.loginBusy { await Task.yield() }
            #expect(app.configured && app.databricksUserName == "verified@example.com")
        }
    }

    @Test func failedChatGPTSwitchPreservesDatabricks() async throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "provider")
        let effort = defaults.object(forKey: "chatGPTEffort")
        let model = defaults.string(forKey: "chatGPTModel")
        let databricksModel = defaults.string(forKey: "model")
        let workspace = defaults.data(forKey: "workspace")
        defer {
            defaults.set(previous, forKey: "provider")
            defaults.set(effort, forKey: "chatGPTEffort")
            defaults.set(model, forKey: "chatGPTModel")
            defaults.set(databricksModel, forKey: "model")
            defaults.set(workspace, forKey: "workspace")
        }
        defaults.set("databricks", forKey: "provider")
        app.databricksModel = "test"
        app.provider = .databricks
        app.cliState = .ready
        app.connections = [(try Workspace.newProfile(url: "https://example.cloud.databricks.com"), true)]
        app.selectedWorkspace = app.profiles[0]
        let session = try sampleSession()
        for result in [session, nil] {
            app.databricksRoute = .providers
            app.selectProvider(.chatGPT) {
                #expect(!app.canStartRecording(.dictate))
                if result == nil { app.cancelSignIn() }
                else { app.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
                #expect(app.loginBusy && app.databricksRoute == .account)
                app.selectProvider(.chatGPT) {
                    Issue.record("復元の終了前に別のログインを開始しました")
                    return session
                }
                for mode in Mode.allCases {
                    #expect(app.canStartRecording(mode))
                    if DatabricksCLI.executable != nil {
                        app.hotKeyPressed(mode)
                        #expect((app.phase.run?.provider as? DatabricksProvider)?.expectedHost == app.profiles[0].host)
                        app.cancel()
                    }
                }
                await Task.yield()
                return result
            }
            #expect(app.loginBusy && app.restoringChatGPT)
            while app.restoringChatGPT { await Task.yield() }
            #expect(!app.loginBusy && !app.waitingForBrowser && app.chatGPT == nil)
            #expect(app.provider == .databricks && UnityVoice.App().provider == .databricks)
        }
        app.pane = .dictionary
        app.presentPreferences(.general)
        app.presentPreferences(.account)
        #expect(app.preferences == .account && app.pane == .dictionary)
        app.selectProvider(.chatGPT) {
            Issue.record("キャンセル後に復元を開始しました")
            return session
        }
        app.dismissPreferences()
        while app.loginBusy { await Task.yield() }
        #expect(app.preferences == nil && app.pane == .dictionary)
        #expect(!app.chatGPTNeedsLogout && app.message.isEmpty)
        let warning = ChatGPTSession.SignedOut(errorDescription: ChatGPTSession.localLogoutMessage)
        for failure in [CancellationError(), ChatGPTError.permission, warning] as [any Error] {
            app.selectProvider(.chatGPT) { throw failure }
            while app.loginBusy { await Task.yield() }
            #expect((app.makeRecordingRun(.translate)?.provider as? DatabricksProvider)?.expectedHost == app.profiles[0].host)
            #expect(UnityVoice.App().provider == .databricks)
            #expect(app.chatGPTNeedsLogout == !(failure is ChatGPTSession.SignedOut))
        }
        #expect(app.message == ChatGPTSession.localLogoutMessage)
        app.databricksUserName = "dev@example.com"
        app.selectProvider(.chatGPT) { session }
        while app.loginBusy { await Task.yield() }
        #expect(app.provider == .chatGPT && UnityVoice.App().provider == .chatGPT)
        #expect(app.chatGPT != nil && app.databricksUserName == nil)
    }

    @Test func secondShortcutCancelsMicrophonePreparation() throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let defaults = UserDefaults.standard
        let saved = ["provider", "chatGPTModel", "chatGPTEffort"].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        app.provider = .chatGPT
        app.chatGPT = try sampleSession()
        app.chatGPTModel = "test"
        defer { app.cancel() }
        for mode in Mode.allCases {
            app.hotKeyPressed(mode)
            try #require(app.busy && !app.recording)
            app.hotKeyPressed(mode)
            #expect(!app.busy)
            #expect(app.message == "キャンセルしました。")
        }
    }

    @Test func recordingKeepsGatewayMetadataWithTheReply() async throws {
        struct Reply: ModelProvider {
            let model = "test"
            func complete(_ input: FormattingInput) throws -> FormattingResult {
                var response = try FormattingResult(text: "応答")
                response.gateway = ("successful", true)
                return response
            }
        }
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let run = RecordingRun(provider: Reply(), formatter: TranscriptFormatter(), delivery: .external(nil), mode: .compose)
        try await app.finishRecording(run, words: "依頼")
        let item = try #require(app.history.latest)
        #expect(item.gatewayRequestId == "successful" && item.serviceImprovementAllowed == true)
        #expect(item.flaggedAt == nil)
    }

    @Test func recordingKeepsDictionarySnapshotAndHonorsRetention() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = ["dictionary", "deepContext"].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        for (key, _) in saved { defaults.removeObject(forKey: key) }
        let app = UnityVoice.App()
        app.provider = .chatGPT
        app.chatGPT = try sampleSession()
        app.dictionary = ["ゆにぼ": "univo"]
        #expect(app.history.retention == .week && !app.deepContext)
        let run = try #require(app.makeRecordingRun(.dictate))
        #expect(run.context == nil && run.dictionary["ゆにぼ"] == "univo")
        app.dictionary = ["ゆにぼ": "UNIVO"]
        #expect(run.dictionary["ゆにぼ"] == "univo")
        for i in 1...23 { await app.deliver(run, words: String(i), output: nil) }
        #expect(app.history.items.count == 23 && app.history.items.first?.text == "23")
        app.history.setRetention(.off, confirmed: app.history.deletions(under: .off))
        await app.deliver(run, words: "未整文", output: nil)
        #expect(app.history.items.isEmpty && app.history.recovery?.text == "未整文")
        app.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(app.history.recovery == nil)
        #expect(UnityVoice.App().dictionary["ゆにぼ"] == "UNIVO")
    }

    @Test func databricksOverridesSurviveDefaultChanges() {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = ["customDatabricks", "model", "effort"].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }

        defaults.set(true, forKey: "customDatabricks")
        defaults.removeObject(forKey: "model")
        defaults.removeObject(forKey: "effort")
        let old = UnityVoice.App()
        #expect(old.databricksModel == "system.ai.gpt-6-luna" && old.databricksEffort == "medium")
        defaults.set("none", forKey: "effort")
        let effortOnly = UnityVoice.App()
        #expect(effortOnly.databricksModel == "system.ai.gpt-6-luna" && effortOnly.databricksEffort == "none")
        defaults.removeObject(forKey: "effort")
        defaults.set("my.schema.experimental", forKey: "model")
        let modelOnly = UnityVoice.App()
        #expect(modelOnly.databricksModel == "my.schema.experimental" && modelOnly.databricksEffort == "medium")

        defaults.removeObject(forKey: "model")
        defaults.set(false, forKey: "customDatabricks")
        let fresh = UnityVoice.App()
        fresh.customDatabricks = true
        fresh.databricksEffort = "high"
        let restored = UnityVoice.App()
        #expect(restored.databricksModel == "system.ai.gpt-6-luna" && restored.databricksEffort == "high")
        restored.databricksModel = "system.ai.glm-5-3-flash"
        restored.databricksEffort = "low"
        let manual = UnityVoice.App()
        #expect(manual.customDatabricks && manual.databricksModel == "system.ai.glm-5-3-flash" && manual.databricksEffort == "low")
    }

    @Test func serviceImprovementRequiresPermission() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = ["allowServiceImprovement", "provider", "workspace", "customDatabricks"]
            .map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        defaults.removeObject(forKey: "allowServiceImprovement")
        let app = UnityVoice.App()
        #expect(!app.allowServiceImprovement)
        app.provider = .databricks
        app.cliState = .ready
        app.databricksRoute = .account
        app.connections = [(Workspace(name: "demo", host: "https://demo.cloud.databricks.com"), true)]
        app.selectedWorkspace = app.profiles[0]
        app.customDatabricks = false
        for allowed in [true, false] {
            app.allowServiceImprovement = allowed
            #expect(UnityVoice.App().allowServiceImprovement == allowed)
            for mode in [Mode.dictate, .translate, .compose] {
                let service = try #require(app.configuredProvider(for: mode) as? DatabricksProvider)
                #expect(service.allowServiceImprovement == allowed)
            }
        }
    }

    @Test func developerOverridesAreOptInAndIndependent() throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let defaults = UserDefaults.standard
        let saved = ["workspace", "customChatGPT", "customDatabricks", "model", "effort", "chatGPTModel", "chatGPTEffort"]
            .map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        app.provider = .databricks
        app.databricksRoute = .account
        app.cliState = .ready
        app.connections = [(Workspace(name: "demo", host: "https://demo.cloud.databricks.com"), true)]
        app.selectedWorkspace = app.profiles[0]
        app.databricksModel = "my.schema.experimental"
        app.databricksEffort = "high"
        app.customDatabricks = false
        let standard = try #require(app.configuredProvider(for: .dictate) as? DatabricksProvider)
        #expect(standard.model == "system.ai.gpt-6-luna" && standard.effort == "medium")
        #expect(app.configuredProvider(for: .translate)?.model == standard.model)
        let draft = try #require(app.makeRecordingRun(.compose)?.provider as? DatabricksProvider)
        #expect(draft.model == "system.ai.gpt-6-2-sol" && draft.effort == "medium")
        func requestEffort(_ provider: DatabricksProvider, image: Bool) throws -> String? {
            let words = "その時間でお願いします"
            let locale = Locale(identifier: "ja_JP")
            let data = image
                ? try provider.slackReplyRequest(words: words, locale: locale, threadPNG: Data([137, 80, 78, 71, 13, 10, 26, 10])).body
                : try provider.requestBody(for: .composition(words, field: .thread, locale: locale))
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return (request["reasoning"] as? [String: String])?["effort"]
        }
        #expect(try requestEffort(draft, image: true) == "low")
        #expect(try requestEffort(draft, image: false) == "medium")
        app.customDatabricks = true
        let experiment = try #require(app.configuredProvider(for: .compose) as? DatabricksProvider)
        #expect(experiment.model == "my.schema.experimental" && experiment.effort == "high")
        #expect(app.configuredProvider(for: .dictate)?.model == experiment.model)
        app.databricksModel = draft.model
        let manual = try #require(app.configuredProvider(for: .compose) as? DatabricksProvider)
        #expect(try requestEffort(manual, image: true) == "high")
        app.provider = .chatGPT
        app.chatGPT = try sampleSession()
        app.customChatGPT = false
        let fallback = try #require(app.configuredProvider(for: .compose) as? ChatGPTProvider)
        #expect(fallback.model == "test" && fallback.effort.isEmpty)
        app.chatGPT = try sampleSession(slugs: ["test", "gpt-6-luna"])
        app.chatGPTModel = "test"
        app.chatGPTEffort = "high"
        let openAI = try #require(app.configuredProvider(for: .dictate) as? ChatGPTProvider)
        #expect(openAI.model == "gpt-6-luna" && openAI.effort == "medium")
        #expect(app.configuredProvider(for: .compose)?.model == openAI.model)
        app.customChatGPT = true
        let custom = try #require(app.configuredProvider(for: .compose) as? ChatGPTProvider)
        #expect(custom.model == "test" && custom.effort == "high")
    }

    private func sampleSession(slugs: [String] = ["test"]) throws -> ChatGPTSession {
        let data = Data(#"{"access_token":"test","token_type":"Bearer","scope":"chatgpt.tokens.use.direct","expires_in":3600}"#.utf8)
        let grant = try JSONDecoder().decode(ChatGPTSession.Grant.self, from: data)
        let login = ChatGPTSession.Credentials(clientID: "sample", subject: "sample", email: "user@example.com", grant: grant, received: Date())
        return ChatGPTSession(credentials: login,
                              models: slugs.map { .init(slug: $0, display_name: "Test model", visibility: "list") })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
    func renderScreensChoiceMenu() async throws {
        _ = NSApplication.shared
        let dir = try #require(ProcessInfo.processInfo.environment["VOICE_UI_DIR"])
        var selected = "内蔵マイク"
        let choices = (1...9).map { "会議室 \($0)" } + [selected, "未接続", "ヘッドセット"]
        let picker = ChoiceMenu(title: "使用するマイク", selection: Binding(get: { selected }, set: { selected = $0 }),
                                options: choices.map { ($0, $0) }, unavailable: "未接続")
        let controller = NSHostingController(rootView: picker.padding(40))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.center()
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(300))
        let view = try #require(window.contentView)
        let point = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        let existing = Set(NSApp.windows)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(500))
        let popup = try #require(NSApp.windows.first { !existing.contains($0) && $0.isVisible })
        let content = try #require(popup.contentView)
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(filePath: dir).appending(path: "choice-menu.png"))
        for (code, key) in [(125, "\u{f701}"), (126, "\u{f700}"), (36, "\r")] {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: code == 36 ? [] : [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: popup.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(code)))
            popup.sendEvent(event)
            try await Task.sleep(for: .milliseconds(200))
            if code == 125 {
                #expect(selected == "内蔵マイク")
                let disconnected = ChoiceMenu(title: "使用するマイク", selection: picker.$selection,
                                              options: Array(picker.options.dropLast()), unavailable: "未接続")
                controller.rootView = disconnected.padding(40)
                try await Task.sleep(for: .milliseconds(300))
                #expect(popup.isVisible)
            }
        }
        #expect(selected == "会議室 9")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
    func renderScreens() async throws {
        #expect(UnityVoice.App.Provider.chatGPT.logo?.isValid == true)
        #expect(UnityVoice.App.Provider.databricks.logo?.isValid == true)
        let path = try #require(ProcessInfo.processInfo.environment["VOICE_UI_DIR"])
        let icon = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "AppIcon.icns")
        let previousIcon = NSApplication.shared.applicationIconImage
        NSApp.applicationIconImage = try #require(NSImage(contentsOf: icon))
        defer { NSApp.applicationIconImage = previousIcon }
        let app = UnityVoice.App()
        let defaults = UserDefaults.standard
        let saved = ["model", "effort", "chatGPTModel", "chatGPTEffort", "customChatGPT", "customDatabricks", "dictionary", "deepContext", "language", "workspace", "microphoneID"].map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved { defaults.set(value, forKey: key) }
        }
        app.databricksModel = DatabricksProvider.recommendedModel
        app.databricksEffort = DatabricksProvider.recommendedEffort
        app.provider = .databricks
        app.cliState = .ready
        app.connections = [(Workspace(name: "design-team", host: "https://design.cloud.databricks.com"), true)]
        app.selectedWorkspace = app.profiles[0]
        app.databricksRoute = .account
        let many = app.profiles + [
            Workspace(name: "analytics", host: "https://analytics.cloud.databricks.com"),
            Workspace(name: "sandbox", host: "https://sandbox.cloud.databricks.com"),
            Workspace(name: "production-analytics-workspace-with-a-very-long-profile-name",
                      host: "https://adb-1234567890123456.7.azuredatabricks.net/?o=1234567890123456"),
            Workspace(name: "dev", host: "https://dev.cloud.databricks.com"),
            Workspace(name: "dev", host: "https://dev-eu-west-1.cloud.databricks.com"),
            Workspace(name: "staging", host: "https://staging.cloud.databricks.com"),
        ]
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
            if name.hasPrefix("home") {
                let sample = stride(from: bitmap.pixelsWide / 3, to: bitmap.pixelsWide - 50, by: 8).flatMap { x in
                    stride(from: bitmap.pixelsHigh / 4, to: bitmap.pixelsHigh * 3 / 4, by: 8).compactMap {
                        bitmap.colorAt(x: x, y: $0)?.usingColorSpace(.sRGB)?.brightnessComponent
                    }
                }
                #expect((sample.max() ?? 0) - (sample.min() ?? 0) > 0.2, "ホームの本文が描画されていません")
            }
        }
        window.appearance = NSAppearance(named: .aqua)
        for step in TourStep.allCases {
            app.tour = step
            if step == .keys { app.hotKeyPressed(.dictate) }
            try await snapshot(String(describing: step))
            if step.mode != nil {
                let editor = try #require(window.firstResponder as? NSTextView)
                #expect(app.practiceEditor === editor)
                #expect(editor.isEditable && editor.string.isEmpty)
                editor.insertText("明日の打ち合わせは4時からです。", replacementRange: editor.selectedRange())
                if step == .message { try await snapshot("practice-filled") }
            }
        }
        app.tour = .welcome
        app.databricksRoute = .newWorkspace
        try await snapshot("login")
        app.databricksRoute = .workspaces
        let savedConnections = app.connections
        app.connections = many.map { ($0, true) }
        app.selectedWorkspace = nil
        try await snapshot("workspace-unselected")
        app.loginBusy = true
        app.databricksAttempt = (many[1], .profile)
        try await snapshot("workspace-checking")
        app.databricksAttempt = (try Workspace.newProfile(url: many[1].host), .url)
        try await snapshot("workspace-browser")
        app.databricksAttempt = nil
        app.loginBusy = false
        app.databricksRoute = .failed(many[1])
        app.message = "ネットワークを確認して、もう一度お試しください。"
        try await snapshot("workspace-failed")
        app.leaveDatabricksRoute()
        app.selectedWorkspace = many[1]
        try await snapshot("workspace-list")
        app.selectedWorkspace = many.last
        app.showWorkspaceURL()
        app.workspaceURL = "https://analytics.cloud.databricks.com"
        try await snapshot("workspace-add")
        app.leaveDatabricksRoute()
        try await snapshot("workspace-last")
        app.selectedWorkspace = many[0]
        app.connections = many.map { ($0, true) }
        app.chatGPTClients = ["test-12345678"]
        app.message = "プロファイルを読み込めませんでした。\n~/.databrickscfg を確認してから再読み込みしてください。"
        try await snapshot("workspace-list-error")
        app.chatGPTClients = []
        app.message = ""
        app.connections = []
        try await snapshot("empty-workspace")
        app.loginBusy = true
        try await snapshot("workspace-loading")
        app.loginBusy = false
        app.cliState = .checking
        try await snapshot("databricks-checking")
        app.cliState = .missing
        try await snapshot("databricks-missing-cli")
        app.tour = nil
        app.presentPreferences(.account)
        try await snapshot("account-missing-cli")
        app.presentPreferences(.general)
        app.tour = .welcome
        app.cliState = .ready
        app.connections = savedConnections
        app.databricksRoute = .providers
        #expect(app.configured)
        try await snapshot("providers-configured")
        app.databricksRoute = .account
        app.databricksUserName = "user@example.com"
        try await snapshot("workspace-connected")
        app.tour = nil
        app.microphoneID = ""
        app.deepContext = false
        app.dictionary = [:]
        app.pane = .home
        try await snapshot("home")
        app.presentPreferences(.general)
        try await snapshot("settings")
        func settingsScrollView(_ node: NSView) -> NSScrollView? {
            if let scroll = node as? NSScrollView, let content = scroll.documentView, content.bounds.height > scroll.bounds.height { return scroll }
            return node.subviews.lazy.compactMap { settingsScrollView($0) }.first
        }
        let document = try #require(settingsScrollView(view)?.documentView)
        document.scrollToVisible(NSRect(x: 0, y: document.bounds.maxY - 1, width: 1, height: 1))
        try await snapshot("image-settings")
        document.scrollToVisible(NSRect(x: 0, y: 0, width: 1, height: 1))
        app.microphoneID = "disconnected-test-input"
        try await snapshot("settings-microphone-missing")
        app.microphoneID = ""
        app.shortcutStyle = .capsLock
        try await snapshot("settings-caps-lock")
        app.shortcutStyle = .fn
        app.dismissPreferences()
        app.pane = .history
        try await snapshot("result-empty")
        for item in [
            HistoryItem(mode: .translate, raw: "来週の火曜、じゃなくて、水曜の午後は空いていますか？",
                        output: "Are you free next Wednesday afternoon?"),
            HistoryItem(mode: .dictate, raw: "あのー佐藤さんに資料を共有してください", output: "佐藤さんに資料を共有してください。", flaggedAt: .now),
            HistoryItem(mode: .dictate, raw: "打ち合わせの件です", output: "来週の打ち合わせについて、候補の日時をいくつかお送りします。ご都合のよい時間を金曜日までにお知らせください。"),
            HistoryItem(date: Date().addingTimeInterval(-86400), mode: .dictate, raw: "明日の打ち合わせは、4時からお願いします。", output: nil)
        ].reversed() { app.history.record(item, needsCopy: false) }
        try await snapshot("history")
        window.appearance = NSAppearance(named: .darkAqua)
        try await snapshot("history-dark")
        app.presentPreferences(.general)
        try await snapshot("settings-dark")
        window.appearance = NSAppearance(named: .aqua)
        app.dismissPreferences()
        app.pane = .dictionary
        app.dictionary = [:]
        try await snapshot("dictionary-empty")
        app.dictionary = ["ユニボ": "Univo", "データブリックス": "Databricks", "ディープコンテキスト": "Deep Context"]
        try await snapshot("dictionary")
        app.dictionaryDraft = DictionaryView.Draft(original: nil, word: "編集中")
        try await Task.sleep(for: .milliseconds(450))
        let editor = try #require(window.attachedSheet)
        let run = try #require(app.makeRecordingRun(.dictate))
        let unavailable = RecordingRun(provider: run.provider, formatter: run.formatter, delivery: .external(nil), mode: run.mode)
        await app.deliver(unavailable, words: "原文", output: nil)
        try await Task.sleep(for: .milliseconds(450))
        #expect(app.pane == .history && window.attachedSheet === editor && app.dictionaryDraft?.word == "編集中")
        app.dictionaryDraft = nil
        try await Task.sleep(for: .milliseconds(450))
        app.history.delete(try #require(app.history.latest))
        app.pane = .dictionary
        app.presentPreferences(.general)
        try await snapshot("settings-over-dictionary")
        app.dismissPreferences()
        app.pane = .home
        try await snapshot("home-recent")
        window.appearance = NSAppearance(named: .darkAqua)
        try await snapshot("home-dark")
        window.appearance = NSAppearance(named: .aqua)
        app.pane = .history
        app.history.setRetention(.off, confirmed: app.history.deletions(under: .off))
        try await snapshot("history-off")
        app.history.record(HistoryItem(mode: .dictate, raw: "来週の予定を確認します。", output: nil), needsCopy: true)
        try await snapshot("history-recovery")
        app.history.setRetention(.week)
        app.customDatabricks = false
        app.presentPreferences(.advanced)
        try await snapshot("databricks-default")
        app.customDatabricks = true
        try await snapshot("databricks-advanced")
        app.chatGPTClients = ["test-12345678"]
        app.presentPreferences(.account)
        try await snapshot("databricks-saved-account")
        app.connections = [(many[0], false)]
        try await snapshot("databricks-cli-account")
        app.connections = [(many[0], true)]
        app.leaveDatabricksRoute()
        try await snapshot("change-service")
        var pending: CheckedContinuation<ChatGPTSession?, Never>?
        app.selectProvider(.chatGPT) { await withCheckedContinuation { pending = $0 } }
        while pending == nil { await Task.yield() }
        app.cancelSignIn()
        try await snapshot("databricks-after-cancel")
        pending?.resume(returning: nil)
        while app.loginBusy { await Task.yield() }
        app.leaveDatabricksRoute()
        app.signIn { throw ChatGPTError.logoutRequired }
        while app.loginBusy { await Task.yield() }
        #expect(app.chatGPTNeedsLogout && app.provider == .databricks && app.configured)
        try await snapshot("change-service-logout-required")
        app.chatGPTNeedsLogout = false
        app.chatGPTClients = []
        app.message = ""
        app.presentPreferences(.general)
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
        app.databricksRoute = .providers
        app.cliState = .missing
        app.tour = .welcome
        try await snapshot("chatgpt")
        app.tour = nil
        app.presentPreferences(.account)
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
        app.presentPreferences(.advanced)
        #expect(session.models.contains { $0.slug == app.chatGPTModel })
        app.customChatGPT = true
        try await snapshot("chatgpt-advanced")
        app.tour = .translation
        try await snapshot("chatgpt-practice")
        app.tour = .done
        try await snapshot("dark")
        app.provider = .databricks
        app.chatGPT = nil
        app.cliState = .ready
        app.connections = many.map { ($0, true) }
        app.databricksRoute = .workspaces
        app.tour = .welcome
        try await snapshot("databricks-dark")
        app.tour = nil
        app.presentPreferences(.account)
        app.databricksRoute = .account
        try await snapshot("databricks-account-dark")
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
