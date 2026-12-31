@preconcurrency import ApplicationServices
import SwiftUI
import AVFoundation
import Speech
import VoiceCore

@main @MainActor @Observable
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    enum Delivery { case practice, external(Destination?) }
    struct Run {
        let gateway: Gateway
        let delivery: Delivery
        var mode: Mode { gateway.target == nil ? .dictate : .translate }
    }
    enum Phase {
        case idle, preparing(Run), recording(Run, Clip, Date), recognizing(Run, Clip), formatting(Run)

        var run: Run? {
            switch self {
            case .idle: nil
            case let .preparing(run), let .recording(run, _, _), let .recognizing(run, _), let .formatting(run): run
            }
        }
    }
    private(set) var phase = Phase.idle {
        didSet { updateMenu() }
    }
    var busy: Bool { phase.run != nil }
    var recording: Bool { if case .recording = phase { return true }; return false }
    var status: String {
        switch phase {
        case .idle: "待機中"
        case .preparing: "マイクを準備中"
        case .recording: "録音中"
        case .recognizing: "文字起こし中"
        case .formatting(let run): run.mode == .translate ? "翻訳中" : "整文中"
        }
    }

    enum Pane: String, CaseIterable {
        case general = "設定", account = "アカウント", result = "直前の結果", advanced = "詳細設定"
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .account: "person.crop.circle"
            case .result: "doc.on.doc"
            case .advanced: "slider.horizontal.3"
            }
        }
    }
    var pane = Pane.general
    var tour: TourStep? {
        didSet { message = ""; practiceText = ""; updateMenu() }
    }
    var practiceText = ""
    var checked = false
    var targetLanguage = UserDefaults.standard.string(forKey: "targetLanguage") ?? "en_US" {
        didSet { UserDefaults.standard.set(targetLanguage, forKey: "targetLanguage") }
    }
    let modifierKeys = ModifierKeys()
    var modifierState = ModifierKeys.State.needsPermission
    var shortcutStyle = ShortcutStyle.initial(saved: UserDefaults.standard.string(forKey: "shortcutStyle"))


    func setStyle(_ style: ShortcutStyle) {
        guard !busy else { return }
        shortcutStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: "shortcutStyle")
        message = ""
        checked = false
        configureShortcuts()
    }

    func configureShortcuts() {
        trusted = AXIsProcessTrusted()
        let state = modifierKeys.configure(trusted: trusted)
        if state != modifierState { checked = false }
        modifierState = state
        updateMenu()
    }

    enum CLIState { case missing, installing, ready }
    var cliState = CLIState.missing
    var profiles: [Workspace] = []
    var addingWorkspace = false
    var workspaceURL = ""
    var language = UserDefaults.standard.string(forKey: "language") ?? "ja_JP" {
        didSet { UserDefaults.standard.set(language, forKey: "language") }
    }
    var languages = ["ja_JP"]
    private var confirmed = UserDefaults.standard.data(forKey: "workspace").flatMap {
        try? JSONDecoder().decode(Workspace.self, from: $0)
    }
    var selected: Workspace? {
        get { confirmed.flatMap { $0.matches(profiles) ? $0 : nil } }
        set {
            confirmed = newValue
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "workspace")
        }
    }
    var model = UserDefaults.standard.string(forKey: "model") ?? Gateway.recommendedModel {
        didSet { UserDefaults.standard.set(model, forKey: "model") }
    }
    var effort = UserDefaults.standard.string(forKey: "effort") ?? Gateway.recommendedEffort {
        didSet { UserDefaults.standard.set(effort, forKey: "effort") }
    }
    var message = ""
    var loginBusy = false
    var latest = ""
    var raw = ""
    var trusted = AXIsProcessTrusted()
    var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    var resultTitle = "音声入力"
    private var work: Task<Void, Never>?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let start = NSMenuItem(title: "", action: #selector(dictate), keyEquivalent: "")
    private let translateItem = NSMenuItem(title: "", action: #selector(translate), keyEquivalent: "")
    private let discard = NSMenuItem(title: "キャンセル", action: #selector(cancel), keyEquivalent: "")
    private let copy = NSMenuItem(title: "直前の結果をコピー", action: #selector(copyLatest), keyEquivalent: "")
    @ObservationIgnored private(set) lazy var settings: NSWindow = {
        let view = NSHostingView(rootView: SettingsView(app: self))
        view.safeAreaRegions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.contentView = view
        window.title = "univo"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()
    @ObservationIgnored private lazy var hud: NSPanel = {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 60), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: RecordingView(app: self))
        return panel
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let edit = NSMenu(title: "編集")
        for (title, action, key) in [("カット", #selector(NSText.cut(_:)), "x"),
                                     ("コピー", #selector(NSText.copy(_:)), "c"),
                                     ("ペースト", #selector(NSText.paste(_:)), "v"),
                                     ("すべてを選択", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        let main = NSMenu()
        main.addItem(NSMenuItem())
        main.addItem(withTitle: "編集", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in [start, translateItem, discard, .separator(),
                      NSMenuItem(title: "直前の結果を表示", action: #selector(showResult), keyEquivalent: ""), copy, .separator(),
                      NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ","),
                      NSMenuItem(title: "セットアップツアー…", action: #selector(startTour), keyEquivalent: ""),
                      .separator(), NSMenuItem(title: "終了", action: #selector(quit), keyEquivalent: "q")] {
            entry.target = self
            menu.addItem(entry)
        }
        item.menu = menu
        configureShortcuts()
        Task {
            let firstLaunch = !UserDefaults.standard.bool(forKey: "tourCompleted")
            if firstLaunch { tour = .welcome }
            await refresh()
            if firstLaunch { showSettings() }
            else if selected == nil || !microphone || modifierState != .ready {
                pane = selected == nil ? .account : .general
                showSettings()
            }
            if cliState == .missing { confirmInstallation() }
        }
        languages = [language]
        Task {
            let supported = await SpeechTranscriber.supportedLocales.map(\.identifier)
            languages = Array(Set(supported + [language])).sorted()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if !busy { configureShortcuts() }
        else { trusted = AXIsProcessTrusted() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func refresh() async {
        guard DatabricksCLI.executable != nil else {
            cliState = .missing
            profiles = []
            message = ""
            return
        }
        cliState = .ready
        do {
            profiles = try await Workspace.profiles()
            addingWorkspace = profiles.isEmpty
            if selected == nil { selected = nil }
            message = ""
        } catch { message = error.localizedDescription }
    }

    func confirmInstallation() {
        guard cliState == .missing, settings.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Databricks CLI をインストールしますか？"
        alert.informativeText = """
        ログインと整文に必要です。Databricks 公式の GitHub から v\(DatabricksCLI.version) を取得して検証し、次の場所に保存します。

        ~/.local/bin/databricks

        管理者権限は不要です。既存のファイルやシェル設定は変更しません。
        """
        alert.addButton(withTitle: "インストール")
        alert.addButton(withTitle: "キャンセル")
        alert.beginSheetModal(for: settings) { response in
            guard response == .alertFirstButtonReturn else { return }
            self.cliState = .installing
            self.message = ""
            Task {
                do {
                    try await DatabricksCLI.install()
                    await self.refresh()
                } catch {
                    self.cliState = .missing
                    self.message = "インストールできませんでした。\n" + error.localizedDescription
                }
            }
        }
    }

    func login() async {
        guard !loginBusy, !busy else { return }
        loginBusy = true
        message = ""
        defer { loginBusy = false }
        do {
            let workspace = try addingWorkspace ? Workspace.newProfile(url: workspaceURL) : selected
            guard let workspace else { return }
            try await workspace.login()
            profiles = try await Workspace.profiles()
            guard workspace.matches(profiles) else {
                throw VoiceError("保存したプロファイルを確認できません。再読み込みしてください。")
            }
            selected = workspace
            addingWorkspace = false
            workspaceURL = ""
            if tour == .welcome { tour = .access }
            else { message = "ログインしました。" }
            showSettings()
        } catch { message = error.localizedDescription }
    }

    func allowMic() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            microphone = await AVCaptureDevice.requestAccess(for: .audio)
        } else { openPrivacy("Microphone") }
    }

    func allowAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            configureShortcuts()
        } else {
            openPrivacy("Accessibility")
        }
    }

    func openPrivacy(_ key: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + key) {
            NSWorkspace.shared.open(url)
        }
    }

    private func updateMenu() {
        item.button?.image = NSImage(systemSymbolName: recording ? "record.circle.fill" : "waveform", accessibilityDescription: "univo")
        item.button?.contentTintColor = recording ? .systemRed : nil
        start.title = recording ? "録音を停止" : busy ? status : "音声入力を開始"
        translateItem.title = "翻訳を開始"
        translateItem.isHidden = busy
        for (mode, entry) in [(Mode.dictate, start), (.translate, translateItem)] {
            entry.isEnabled = recording || (!busy && (tour == nil || tour?.mode == mode))
            if !busy && modifierState == .ready {
                let label = shortcutStyle.keys(for: mode).joined(separator: " + ")
                entry.title += "　\(label)"
            }
        }
        discard.isHidden = !busy
        copy.isEnabled = !latest.isEmpty
        if busy {
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
                hud.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - hud.frame.width / 2, y: screen.visibleFrame.minY + 36))
            }
            hud.orderFrontRegardless()
        } else { hud.orderOut(nil) }
    }

    @objc func openSettings() { open(.general) }
    @objc func showResult() { open(.result) }
    private func open(_ page: Pane) {
        if !busy && !loginBusy {
            tour = nil
            pane = page
        }
        showSettings()
    }
    @objc func startTour() {
        guard !busy, !loginBusy else { return }
        checked = false
        tour = .welcome
        showSettings()
    }
    func finishTour() {
        guard !busy, !loginBusy else { return }
        UserDefaults.standard.set(true, forKey: "tourCompleted")
        open(selected == nil || addingWorkspace ? .account : .general)
    }
    func windowWillClose(_ notification: Notification) {
        if tour != nil {
            if busy { cancel() }
            tour = nil
        }
    }

    @objc func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        settings.makeKeyAndOrderFront(nil)
    }

    @objc func copyLatest() { copyText(latest) }
    func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "コピーしました。"
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) { cancel() }
    @objc func cancel() {
        switch phase {
        case let .recording(_, clip, _), let .recognizing(_, clip): clip.discard()
        default: break
        }
        work?.cancel()
        work = nil
        phase = .idle
        message = "キャンセルしました。"
    }

    @objc func dictate() { toggle(.dictate) }
    @objc func translate() { toggle(.translate) }

    func hotKeyPressed(_ mode: Mode) {
        if tour?.mode != nil && !busy && !settings.isKeyWindow { return }
        if tour == .keys {
            if mode == .dictate { checked = true; message = "" }
            else { message = "翻訳用のキーです。音声入力のキーを押してください。" }
            return
        }
        toggle(mode)
    }

    func makeRun(_ mode: Mode, workspace: Workspace, model: String) -> Run {
        let gateway = Gateway(profile: workspace.name, expectedHost: workspace.host, model: model, effort: effort, locale: Locale(identifier: language),
                              target: mode == .translate ? Locale(identifier: targetLanguage) : nil)
        return Run(gateway: gateway, delivery: tour == nil ? .external(Destination.capture()) : .practice)
    }

    func toggle(_ mode: Mode) {
        if recording { stop(); return }
        guard !busy, !loginBusy, cliState != .installing else { return }
        if let tour, tour.mode != mode { return }
        guard cliState == .ready, DatabricksCLI.executable != nil, !addingWorkspace, let selected else {
            if DatabricksCLI.executable == nil { cliState = .missing }
            if tour != nil { tour = .welcome } else { pane = .account }
            message = "Databricks の接続先を選択してください。"
            showSettings()
            return
        }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            open(.advanced)
            message = "モデル名を入力してください。"
            return
        }
        let run = makeRun(mode, workspace: selected, model: name)
        message = ""
        practiceText = ""
        phase = .preparing(run)
        work = Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard !Task.isCancelled else { return }
            microphone = allowed
            do {
                guard allowed else { throw VoiceError("システム設定でマイクを許可してください。") }
                phase = .recording(run, try Clip(), Date())
                try await Task.sleep(for: .seconds(180))
                stop()
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }

    func stop() {
        guard case let .recording(run, clip, _) = phase else { return }
        work?.cancel()
        phase = .recognizing(run, clip)
        work = Task {
            do {
                try Task.checkCancellation()
                let words = try await recognize(clip, locale: run.gateway.locale)
                try Task.checkCancellation()
                phase = .formatting(run)
                let result: Gateway.Result
                do { result = try await run.gateway.format(words) }
                catch {
                    guard !Task.isCancelled else { return }
                    deliver(run, words: words, output: nil)
                    throw error
                }
                try Task.checkCancellation()
                deliver(run, words: words, output: result.text)
                phase = .idle
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }

    func deliver(_ run: Run, words: String, output: String?) {
        switch run.delivery {
        case .practice:
            practiceText = output ?? ""
        case let .external(target):
            raw = words
            latest = output ?? words
            resultTitle = output == nil ? "文字起こし" : run.mode.title
            guard let output else { pane = .result; return }
            switch target?.insert(output) ?? .unavailable {
            case .inserted:
                message = "入力しました。"
                return
            case .unconfirmed:
                message = "入力結果を確認できません。貼り付ける前に入力欄を確認してください。"
            case .unavailable:
                message = "入力先を確認できませんでした。結果をコピーして貼り付けてください。"
            }
            pane = .result
            showSettings()
        }
    }

    private func recognize(_ clip: Clip, locale: Locale) async throws -> String {
        defer { clip.discard() }
        return try await Transcriber.transcribe(clip.stop(), locale: locale)
    }

    private func fail(_ error: Error) {
        if case .formatting(let run) = phase {
            let operation = run.mode == .translate ? "翻訳" : "整文"
            switch run.delivery {
            case .practice: message = "\(operation)に失敗しました。もう一度試してください。"
            case .external: message = "\(operation)に失敗しました。原文をコピーできます。"
            }
            message += "\n" + error.localizedDescription
        } else if let speech = error as? SpeechError {
            switch speech {
            case .noSpeech: message = "発話を検出できませんでした。もう一度録音してください。"
            case .notRecording: message = "録音できませんでした。マイクの接続を確認してください。"
            case .interrupted: message = "録音が中断されました。マイクを確認して再録音してください。"
            default: message = "このMacで選択した言語の音声認識を利用できません。"
            }
        } else { message = error.localizedDescription }
        phase = .idle
        showSettings()
    }
}
