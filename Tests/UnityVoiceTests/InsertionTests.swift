import AppKit
import Testing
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

    @Test(arguments: ["native", "web"])
    func replaceSelection(_ kind: String) async throws {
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
            let result = await target.insert("日本語🍎\n次の行")
            try #require(result == .inserted)
            #expect(attribute(field, kAXValueAttribute) as? String == "a日本語🍎\n次の行d")
            let moved = await target.insert("重複")
            #expect(moved == .unavailable)
            #expect(attribute(field, kAXValueAttribute) as? String == "a日本語🍎\n次の行d")
            return
        }
        Issue.record("入力欄を取得できませんでした")
    }
}
