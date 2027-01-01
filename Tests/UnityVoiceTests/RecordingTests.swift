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
        #expect(RecordingPhase.preparing(run).target?.identifier == "en_GB")
        #expect(RecordingPhase.formatting(run).target?.identifier == "en_GB")
        #expect(RecordingPhase.formatting(run).canCancel)
        #expect(!RecordingPhase.inserting(run).canCancel)
        #expect(RecordingPhase.inserting(run).target?.identifier == "en_GB")
        app.message = "入力しました。"
        app.cancel()
        #expect(app.message == "入力しました。")
        let dictate = try #require(app.makeRecordingRun(.dictate))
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
