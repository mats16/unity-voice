import AVFoundation
import SwiftUI
import Testing
@testable import VoiceCore
@testable import UnityVoice

extension AppPreferenceTests {
    @Test func microphoneWaitsForDeviceStartAndHonorsCancellation() async throws {
        var checks = 0
        try await UnityVoice.App.waitForMicrophone { checks += 1; return checks == 2 }
        #expect(checks == 2)
        await #expect(throws: SpeechError.notRecording) {
            try await UnityVoice.App.waitForMicrophone(timeout: .zero) { false }
        }
        let start = Task { try await UnityVoice.App.waitForMicrophone { true } }
        start.cancel()
        await #expect(throws: CancellationError.self) { try await start.value }
    }

    @Test func microphoneChoicePersistsUntilReset() {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "microphoneID")
        defer { defaults.set(saved, forKey: "microphoneID") }
        defaults.removeObject(forKey: "microphoneID")
        let app = UnityVoice.App()
        #expect(app.microphoneID.isEmpty)
        app.microphoneID = "test-device"
        #expect(UnityVoice.App().microphoneID == "test-device")
        app.microphoneID = ""
        #expect(UnityVoice.App().microphoneID.isEmpty)
    }

    @Test func microphonePromptsOnlyWhenUndetermined() async {
        var prompts = 0
        let cases: [(AVAuthorizationStatus, Bool, Bool)] = [
            (.authorized, false, true), (.denied, true, false), (.restricted, true, false),
            (.notDetermined, true, true), (.notDetermined, false, false),
        ]
        for (status, answer, allowed) in cases {
            let result = await UnityVoice.App.microphoneAllowed(status) { prompts += 1; return answer }
            #expect(result == allowed, "\(status.rawValue)")
        }
        #expect(prompts == 2)
    }

    @Test func translationUsesTheLanguageAtStart() throws {
        _ = NSApplication.shared
        let app = UnityVoice.App()
        let defaults = UserDefaults.standard
        let saved = ["targetLanguage", "workspace"].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        app.tour = .translation
        app.provider = .databricks
        app.cliState = .ready
        app.connections = [(Workspace(name: "demo", host: "https://example.cloud.databricks.com"), true)]
        app.selectedWorkspace = app.profiles[0]
        app.targetLanguage = "en_GB"
        let run = try #require(app.makeRecordingRun(.translate))
        app.targetLanguage = "ja_JP"
        let tags = try #require((run.provider as? DatabricksProvider)?.recordingTags)
        #expect(tags.mode == "translate" && tags.sourceLanguage == run.formatter.locale.identifier)
        #expect(tags.targetLanguage == "en_GB" && tags.targetApp == nil)
        #expect(RecordingPhase.preparing(run).target?.identifier == "en_GB")
        #expect(RecordingPhase.formatting(run).target?.identifier == "en_GB")
        #expect(RecordingPhase.formatting(run).canCancel)
        #expect(!RecordingPhase.inserting(run).canCancel)
        #expect(RecordingPhase.inserting(run).target?.identifier == "en_GB")
        app.message = "入力しました。"
        app.cancel()
        #expect(app.message == "入力しました。")
        let dictate = try #require(app.makeRecordingRun(.dictate))
        let dictationTags = try #require((dictate.provider as? DatabricksProvider)?.recordingTags)
        #expect(dictationTags.mode == "dictate" && dictationTags.targetLanguage == nil)
        let compose = try #require(app.makeRecordingRun(.compose)?.provider as? DatabricksProvider)
        #expect(compose.recordingTags?.mode == "compose" && compose.recordingTags?.targetLanguage == nil)
        #expect(RecordingPhase.preparing(dictate).target == nil)
        #expect(RecordingPhase.formatting(dictate).target == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
    func renderScreensHUD() throws {
        _ = NSApplication.shared
        let path = try #require(ProcessInfo.processInfo.environment["VOICE_UI_DIR"])
        let view = RecordingView(app: UnityVoice.App())
        for (name, target) in [("dictation", nil), ("translation", Locale(identifier: "en_US")),
                               ("translation-long", Locale(identifier: "zh_Hant_TW"))] {
            let renderer = ImageRenderer(content: view.recording(target: target, elapsed: 76, level: 0.14))
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(filePath: path).appending(path: "hud-" + name + ".png"))
        }
    }
}

extension AppPreferenceTests {
    @Test func compositionRetainsFormattingAndChecksTheOriginalThread() throws {
        let item = HistoryItem.result(mode: .compose, raw: "丁寧に伝えて", output: "**Reed** はまだです。", field: .unknown)
        #expect(item.text == "Reed はまだです。")
        #expect(item.html?.contains("<strong>Reed</strong> はまだです。") == true)
        let db = DatabricksProvider(workspace: Workspace(name: "test", host: "https://demo.cloud.databricks.com"),
                                    model: "system.ai.test", effort: "low")
        var run = RecordingRun(provider: db, formatter: TranscriptFormatter(), delivery: .external(nil), mode: .compose)
        #expect(run.canDeliverToConversation)
        run.requiresThread = true
        #expect(!run.canDeliverToConversation)
        run.screenTarget = .conversation(AXUIElementCreateApplication(getpid()), nil)
        #expect(run.area == nil)
        #expect(!run.canDeliverToConversation)
    }

    @Test func slackImageConsentIsSeparateAndBoundToTheDestination() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = ["composeSlackImageConsent", "workspace", "provider", "model", "effort", "customDatabricks", "deepContext"]
            .map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        defaults.removeObject(forKey: "composeSlackImageConsent")
        let app = UnityVoice.App()
        let w = Workspace(name: "test", host: "https://demo.cloud.databricks.com?w=1")
        app.provider = .databricks
        app.cliState = .ready
        app.databricksRoute = .account
        app.connections = [(w, true)]
        app.selectedWorkspace = w
        app.customDatabricks = false
        app.screenAllowed = true
        app.deepContext = true
        #expect(!app.sendSlackImages && app.approvedImageTarget == nil)
        app.deepContext = false
        app.imageConsent = SlackImageTarget(app.configuredProvider(for: .dictate))
        #expect(!app.sendSlackImages && app.approvedImageTarget == nil)
        app.sendSlackImages = true
        #expect(app.approvedImageTarget != nil && !app.deepContext)
        #expect(app.approvedImageTarget?.model == "system.ai.gpt-6-2-sol")
        for mode in [Mode.dictate, .translate] {
            let run = try #require(app.makeRecordingRun(mode))
            #expect(run.mode == mode && run.imageTarget == nil && app.imageProvider(for: run) == nil)
        }
        #expect(UnityVoice.App().imageConsent == app.imageTarget)
        app.screenAllowed = false
        #expect(app.approvedImageTarget == nil)
        app.screenAllowed = true
        app.provider = .chatGPT
        #expect(!app.sendSlackImages && app.approvedImageTarget == nil)
        app.provider = .databricks
        app.customDatabricks = true
        app.databricksModel = "system.ai.other"
        #expect(app.approvedImageTarget == nil)
        app.customDatabricks = false
        let other = Workspace(name: "test", host: "https://demo.cloud.databricks.com?w=2")
        app.connections = [(other, true)]
        app.selectedWorkspace = other
        #expect(app.approvedImageTarget == nil)
        app.sendSlackImages = false
        #expect(UnityVoice.App().imageConsent == nil)
    }

    @Test func fieldFormattingDefaultsOnWithoutOverridingOptOut() {
        let defaults = UserDefaults.standard
        let key = "formatForField"
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        defaults.removeObject(forKey: key)
        let app = UnityVoice.App()
        #expect(app.formatForField)
        app.formatForField = false
        #expect(!UnityVoice.App().formatForField)
    }
}
