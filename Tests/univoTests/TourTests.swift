import SwiftUI
import Testing
import VoiceCore
@testable import univo

@MainActor @Test func recordingRequestsLeaveInstallationAlone() {
    _ = NSApplication.shared
    let app = univo.App()
    app.cliState = .installing
    app.message = "インストール中"
    for mode in Mode.allCases {
        app.hotKeyPressed(mode)
        app.toggle(mode)
        #expect(app.cliState == .installing)
        #expect(app.message == "インストール中")
        #expect(!app.busy)
    }
}

@MainActor @Test func practiceIsIsolated() throws {
    let workspace = try Workspace.newProfile(url: "https://demo.cloud.databricks.com")
    _ = NSApplication.shared
    let app = univo.App()
    app.latest = "直前の翻訳"
    app.raw = "元の発話"
    app.tour = .keys
    app.hotKeyPressed(.translate)
    #expect(!app.checked)
    app.hotKeyPressed(.dictate)
    #expect(app.checked)
    #expect(!app.busy)
    app.tour = .translation
    app.toggle(.dictate)
    #expect(!app.busy && app.tour == .translation)
    let practice = app.makeRun(.translate, workspace: workspace, model: Gateway.recommendedModel)
    guard case .practice = practice.delivery else {
        Issue.record("ツアー中に外部入力が有効になっています")
        return
    }
    #expect(practice.gateway.expectedHost == workspace.host)
    #expect(practice.gateway.target?.identifier == app.targetLanguage)
    app.deliver(practice, words: "こんにちは", output: "Hello")
    #expect(app.practiceText == "Hello")
    app.deliver(practice, words: "未翻訳", output: nil)
    #expect(app.practiceText.isEmpty)
    app.tour = .done
    #expect(app.practiceText.isEmpty)
    #expect(app.raw == "元の発話" && app.latest == "直前の翻訳")
    app.tour = nil
    let normal = app.makeRun(.dictate, workspace: workspace, model: Gateway.recommendedModel)
    #expect(normal.gateway.expectedHost == workspace.host)
    #expect(normal.gateway.target == nil)
    if case .practice = normal.delivery { Issue.record("通常の入力が練習扱いになっています") }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
func renderScreens() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["VOICE_UI_DIR"])
    _ = NSApplication.shared
    let app = univo.App()
    app.cliState = .ready
    app.profiles = [try Workspace.newProfile(url: "https://example-workspace.cloud.databricks.com")]
    app.selected = app.profiles[0]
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
    app.addingWorkspace = true
    try await snapshot("login")
    app.addingWorkspace = false
    app.tour = nil
    try await snapshot("settings")
    app.trusted = false
    app.modifierState = .needsPermission
    try await snapshot("settings-pending")
    app.tour = .keys
    app.checked = false
    try await snapshot("accessibility")
    app.trusted = true
    app.modifierState = .ready
    app.shortcutStyle = .capsLock
    try await snapshot("caps-lock")
    window.appearance = NSAppearance(named: .darkAqua)
    app.tour = .done
    try await snapshot("dark")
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
