import AppKit
import Testing
import VoiceCore
@testable import UnityVoice

@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_INSERTION"] == "1"))
struct InsertionTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_WINDOW"] == "1"))
    func readsOnlyTestWindow() async throws {
        try #require(AXIsProcessTrusted() && CGPreflightScreenCaptureAccess())
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        child.arguments = ["scripts/insertion-field.swift", "context"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        for _ in 0..<150 {
            try await Task.sleep(for: .milliseconds(100))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier,
                  let destination = Destination.capture(), destination.pid == child.processIdentifier else { continue }
            try await Task.sleep(for: .milliseconds(300))
            let terms = ScreenContext.terms(in: await destination.visibleLines())
            #expect(terms.contains("useTaskStore"))
            #expect(terms.contains("佐藤"))
            return
        }
        Issue.record("テスト用の入力欄を取得できませんでした")
    }

    @Test(arguments: ["native", "web"], [false, true])
    func replaceSelection(_ kind: String, composing: Bool) async throws {
        try #require(AXIsProcessTrusted())
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        child.arguments = ["scripts/insertion-field.swift", kind]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let app = AXUIElementCreateApplication(child.processIdentifier)
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, key as CFString, &value)
            return value
        }
        for _ in 0..<150 {
            try await Task.sleep(for: .milliseconds(100))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier,
                  let focused = attribute(app, kAXFocusedUIElementAttribute) else { continue }
            let field = focused as! AXUIElement
            guard attribute(field, kAXSelectedTextAttribute) as? String == "BC" else { continue }
            let target = try #require(Destination.capture())
            try #require(NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier)
            #expect(target.isWebField == (kind == "web"))
            if ProcessInfo.processInfo.environment["VOICE_TEST_WINDOW"] == "1" {
                #expect(await target.visibleLines().isEmpty)
            }
            if composing {
                let voice = UnityVoice.App()
                let run = RecordingRun(provider: DraftStub(), formatter: TranscriptFormatter(), delivery: .external(target), mode: .compose)
                let board = NSPasteboard.general.changeCount
                try await voice.finishRecording(run, words: "日本語で二行書いて")
                #expect(NSPasteboard.general.changeCount == board)
                try #require(!voice.busy)
                #expect(voice.history.latest?.mode == .compose)
                #expect(voice.history.latest?.html?.contains("<strong>日本語🍎</strong></div><div>次の行") == true)
            } else {
                let result = await target.insert("日本語🍎\n次の行")
                try #require(result == .inserted)
            }
            #expect(attribute(field, kAXValueAttribute) as? String == "a日本語🍎\n次の行d")
            let moved = await target.insert("重複")
            #expect(moved == .unavailable)
            #expect(attribute(field, kAXValueAttribute) as? String == "a日本語🍎\n次の行d")
            return
        }
        Issue.record("入力欄を取得できませんでした")
    }
}

private struct DraftStub: ModelProvider {
    let model = "test"
    func complete(_ input: FormattingInput) async throws -> FormattingResult {
        #expect(input.transcript == "日本語で二行書いて")
        return try FormattingResult(text: "**日本語🍎**\n次の行")
    }
}
