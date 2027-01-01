import SwiftUI
import Testing
@testable import VoiceCore
@testable import univo

extension AppPreferenceTests {
    @Test func translationUsesTheLanguageAtStart() throws {
        _ = NSApplication.shared
        let app = univo.App()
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
        let view = RecordingView(app: univo.App())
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
