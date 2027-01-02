@preconcurrency import ApplicationServices
import SwiftUI
import AVFoundation
import Speech
import Sparkle
import VoiceCore

@main @MainActor @Observable
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, SPUUpdaterDelegate {
    static let historyDomain = "local.unity-voice.mac"
    private static let support = URL.applicationSupportDirectory.appending(path: "univo")

    static func acquireInstanceLock(in directory: URL) throws -> FileHandle? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let path = directory.appending(path: "instance.lock").path
        let fd = Darwin.open(path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        if fd >= 0 { return FileHandle(fileDescriptor: fd, closeOnDealloc: true) }
        if errno == EWOULDBLOCK { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    static func main() {
        let app = NSApplication.shared
        // Hold the lock before loading preferences or the history snapshot.
        let lock: FileHandle?
        do {
            guard let handle = try acquireInstanceLock(in: support) else { return }
            lock = handle
        } catch {
            lock = nil
        }
        let delegate = App()
        delegate.configureHistory(lock: lock)
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime((delegate, lock)) { app.run() }
    }

    private(set) var phase = RecordingPhase.idle {
        didSet { updateMenu() }
    }
    var busy: Bool { if case .idle = phase { false } else { true } }
    var recording: Bool { if case .recording = phase { true } else { false } }
    private var safeToUpdate: Bool { !busy && !loginBusy && cliState != .installing }
    private var canCheckForUpdates: Bool { safeToUpdate && updates.updater.canCheckForUpdates }

    enum Pane: String {
        case home = "ホーム", history = "履歴", dictionary = "辞書"
        var icon: String {
            switch self {
            case .home: "house"
            case .history: "clock.arrow.circlepath"
            case .dictionary: "book.closed"
            }
        }
    }
    enum Preferences: String {
        case general = "設定", account = "アカウント", advanced = "開発者設定"
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .account: "person.crop.circle"
            case .advanced: "slider.horizontal.3"
            }
        }
    }
    var pane = Pane.home
    var dictionaryDraft: DictionaryView.Draft?
    var preferences: Preferences?
    var tour: TourStep? {
        didSet { preferences = nil; message = ""; practiceText = ""; updateMenu() }
    }
    var practiceText = ""
    @ObservationIgnored weak var practiceEditor: NSTextView?
    private(set) var pausedPractice: (step: TourStep, text: String)?
    private var activeTour: TourStep? {
        if tour?.mode != nil && !settings.isKeyWindow { return nil }
        return tour
    }
    var shortcutVerified = false
    var targetLanguage = UserDefaults.standard.string(forKey: "targetLanguage") ?? "en_US" {
        didSet { UserDefaults.standard.set(targetLanguage, forKey: "targetLanguage") }
    }
    let modifierKeys = ModifierKeys()
    var modifierState = ModifierKeys.State.needsPermission
    var shortcutStyle = ShortcutStyle.initial(saved: UserDefaults.standard.string(forKey: "shortcutStyle"))

    func setShortcutStyle(_ style: ShortcutStyle) {
        guard !busy else { return }
        shortcutStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: "shortcutStyle")
        message = ""
        shortcutVerified = false
        configureShortcuts()
    }

    func configureShortcuts() {
        trusted = AXIsProcessTrusted()
        let state = modifierKeys.configure(trusted: trusted)
        if state != modifierState { shortcutVerified = false }
        modifierState = state
        updateMenu()
    }

    var provider = Provider(rawValue: UserDefaults.standard.string(forKey: "provider") ?? "") ?? .databricks
    var chatGPT: ChatGPTSession?
    var chatGPTClients = ChatGPTSession.registeredClients()
    var chatGPTNeedsLogout = false
    var customChatGPT = UserDefaults.standard.bool(forKey: "customChatGPT") {
        didSet { UserDefaults.standard.set(customChatGPT, forKey: "customChatGPT") }
    }
    var customDatabricks = UserDefaults.standard.bool(forKey: "customDatabricks") {
        didSet {
            let defaults = UserDefaults.standard
            if customDatabricks {
                defaults.set(databricksModel, forKey: "model")
                defaults.set(databricksEffort, forKey: "effort")
            }
            defaults.set(customDatabricks, forKey: "customDatabricks")
        }
    }
    var chatGPTEffort = UserDefaults.standard.string(forKey: "chatGPTEffort") ?? "" {
        didSet { UserDefaults.standard.set(chatGPTEffort, forKey: "chatGPTEffort") }
    }
    var chatGPTModel = UserDefaults.standard.string(forKey: "chatGPTModel") ?? "" {
        didSet { UserDefaults.standard.set(chatGPTModel, forKey: "chatGPTModel") }
    }
    var confirmPlan = false
    var showUsage = false
    private var signInTask: Task<Void, Never>?
    private var restoreTask: Task<Void, Never>?
    var restoringChatGPT: Bool { restoreTask != nil }
    var canResumeDatabricks: Bool {
        // A cancelled restore can still be saving ChatGPT credentials. Keep account changes locked.
        restoreTask?.isCancelled == true && provider == .databricks && configured
    }
    var waitingForBrowser: Bool { signInTask != nil && databricksAttempt == nil }
    var configured: Bool { configuredProvider(for: .dictate) != nil }
    var privacyNote: String {
        let destination = configured ? provider.labels.service : "選択したサービス"
        let data = deepContext ? "文字起こし、処理の指示、画面から抽出した候補語" : "文字起こしと処理の指示"
        let image = sendSlackImages ? "Slack スレッドでの AI 作文では、対象の会話画像も Databricks に送ります。" : ""
        return "音声はこの Mac で文字に変換します。\n\(data)を \(destination) に送ります。" + image
    }
    enum CLIState { case checking, missing, installing, ready }
    var cliState = CLIState.checking
    var connections: [Workspace.Connection] = []
    var profiles: [Workspace] { connections.map(\.workspace) }
    func canOpenBrowser(for workspace: Workspace) -> Bool {
        connections.contains { $0.workspace == workspace && $0.oauth }
    }
    enum DatabricksRoute: Equatable { case providers, account, workspaces, newWorkspace, failed(Workspace) }
    var databricksAttempt: (workspace: Workspace, method: Workspace.SignInMethod)?
    var databricksUserName: String?
    var databricksRoute: DatabricksRoute = UserDefaults.standard.data(forKey: "workspace") == nil ||
        UserDefaults.standard.string(forKey: "provider") == Provider.chatGPT.rawValue ? .providers : .account
    var showingDatabricks: Bool { databricksRoute != .providers && !waitingForBrowser }
    var workspaceURL = ""
    var language = UserDefaults.standard.string(forKey: "language") ?? "ja_JP" {
        didSet { UserDefaults.standard.set(language, forKey: "language") }
    }
    var languages = ["ja_JP"]
    private var confirmed = UserDefaults.standard.data(forKey: "workspace").flatMap {
        try? JSONDecoder().decode(Workspace.self, from: $0)
    }
    var selectedWorkspace: Workspace? {
        get { confirmed.flatMap { $0.matches(profiles) ? $0 : nil } }
        set {
            Workspace.clearTokens()
            confirmed = newValue
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "workspace")
        }
    }
    var databricksModel: String {
        didSet { UserDefaults.standard.set(databricksModel, forKey: "model") }
    }
    var databricksEffort: String {
        didSet { UserDefaults.standard.set(databricksEffort, forKey: "effort") }
    }

    override init() {
        let defaults = UserDefaults.standard
        databricksModel = defaults.string(forKey: "model") ?? DatabricksProvider.recommendedModel
        databricksEffort = defaults.string(forKey: "effort") ?? DatabricksProvider.recommendedEffort
        super.init()
    }

    var message = "" {
        didSet { if message.isEmpty { showUsage = false } }
    }
    var loginBusy = false
    let history = History()
    var dictionary = UserDefaults.standard.dictionary(forKey: "dictionary") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(dictionary, forKey: "dictionary") }
    }
    var formatForField = UserDefaults.standard.object(forKey: "formatForField") as? Bool ?? true {
        didSet { UserDefaults.standard.set(formatForField, forKey: "formatForField") }
    }
    var allowServiceImprovement = UserDefaults.standard.bool(forKey: "allowServiceImprovement") {
        didSet { UserDefaults.standard.set(allowServiceImprovement, forKey: "allowServiceImprovement") }
    }
    var deepContext = UserDefaults.standard.bool(forKey: "deepContext") {
        didSet { UserDefaults.standard.set(deepContext, forKey: "deepContext") }
    }
    var imageConsent = UserDefaults.standard.data(forKey: "composeSlackImageConsent").flatMap {
        try? JSONDecoder().decode(SlackImageTarget.self, from: $0)
    } {
        didSet {
            UserDefaults.standard.set(imageConsent.flatMap { try? JSONEncoder().encode($0) }, forKey: "composeSlackImageConsent")
        }
    }
    var screenAllowed = false
    var trusted = AXIsProcessTrusted()
    var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    var microphoneID = UserDefaults.standard.string(forKey: "microphoneID") ?? "" {
        didSet { UserDefaults.standard.set(microphoneID, forKey: "microphoneID") }
    }
    private var inputDevice: String? { microphoneID.isEmpty ? nil : microphoneID }
    private var work: Task<Void, Never>?
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var updateRelaunchPending = false
    private let start = NSMenuItem(title: "", action: #selector(dictate), keyEquivalent: "")
    private let translateItem = NSMenuItem(title: "", action: #selector(translate), keyEquivalent: "")
    let draftItem = NSMenuItem(title: "", action: #selector(compose), keyEquivalent: "")
    private let discard = NSMenuItem(title: "キャンセル", action: #selector(cancel), keyEquivalent: "")
    private let copy = NSMenuItem(title: "直前の結果をコピー", action: #selector(copyLatest), keyEquivalent: "")
    private let checkUpdates = NSMenuItem(title: "アップデートを確認…", action: #selector(checkForUpdates), keyEquivalent: "")
    @ObservationIgnored private(set) lazy var updates = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    @ObservationIgnored lazy var settings: NSWindow = {
        let view = NSHostingView(rootView: SettingsView(app: self))
        view.safeAreaRegions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.contentView = view
        window.title = "Univo"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()
    @ObservationIgnored private lazy var hud: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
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

    func configureHistory(lock: FileHandle?) {
        // The SwiftPM executable and the bundle share one database and retention policy.
        guard lock != nil,
              let defaults = Bundle.main.bundleIdentifier == Self.historyDomain ? UserDefaults.standard : UserDefaults(suiteName: Self.historyDomain) else {
            history.disableStorage()
            return
        }
        history.open(directory: Self.support.appending(path: "History"), defaults: defaults)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        screenAllowed = CGPreflightScreenCaptureAccess()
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
        for entry in [start, translateItem, draftItem, discard, .separator(),
                      NSMenuItem(title: "ホームを開く", action: #selector(openHome), keyEquivalent: ""),
                      NSMenuItem(title: "履歴を表示", action: #selector(showResult), keyEquivalent: ""), copy, .separator(),
                      NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ","),
                      NSMenuItem(title: "セットアップツアー…", action: #selector(startTour), keyEquivalent: ""), checkUpdates,
                      .separator(), NSMenuItem(title: "終了", action: #selector(quit), keyEquivalent: "q")] {
            entry.target = self
            menu.addItem(entry)
        }
        menu.delegate = self
        item.menu = menu
        updates.startUpdater()
        configureShortcuts()
        Task {
            if microphone && !busy { Clip.warmUp(microphoneID: inputDevice) }
            let firstLaunch = !UserDefaults.standard.bool(forKey: "tourCompleted")
            if firstLaunch { tour = .welcome }
            switch provider {
            case .databricks: await refreshWorkspaces()
            case .chatGPT: await restoreChatGPT()?.value
            }
            if firstLaunch || confirmPlan { showSettings() }
            else if !configured || !microphone || modifierState != .ready {
                preferences = !configured ? .account : .general
                showSettings()
            }
        }
        languages = [language]
        Task {
            let supported = await SpeechTranscriber.supportedLocales.map(\.identifier)
            languages = Array(Set(supported + [language])).sorted()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        history.prune()
        screenAllowed = CGPreflightScreenCaptureAccess()
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if !busy { configureShortcuts() }
        else { trusted = AXIsProcessTrusted() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func selectProvider(_ choice: Provider, restore: @escaping @MainActor () async throws -> ChatGPTSession? = ChatGPTSession.restore) {
        guard !busy, !loginBusy, cliState != .installing else { return }
        message = ""
        switch choice {
        case .databricks:
            databricksRoute = .workspaces
            Task { await refreshWorkspaces() }
        case .chatGPT:
            _ = restoreChatGPT(interactive: true, restore: restore)
        }
    }

    private func activate(_ choice: Provider) {
        Workspace.clearTokens()
        if choice == .databricks {
            chatGPT = nil
            confirmPlan = false
        } else {
            databricksUserName = nil
        }
        provider = choice
        databricksRoute = choice == .databricks ? .account : .providers
        UserDefaults.standard.set(choice.rawValue, forKey: "provider")
    }

    func showWorkspaceURL() {
        guard !busy, !loginBusy, cliState == .ready else { return }
        databricksRoute = .newWorkspace
        message = ""
    }

    func leaveDatabricksRoute() {
        guard !busy, !loginBusy, cliState != .installing else { return }
        switch databricksRoute {
        case .newWorkspace, .failed:
            showSelectedWorkspaceFirst()
            databricksRoute = .workspaces
        case .workspaces where provider == .databricks && selectedWorkspace != nil:
            databricksRoute = .account
        default:
            databricksRoute = .providers
        }
        message = ""
    }

    func showSelectedWorkspaceFirst() {
        guard let selectedWorkspace, let index = profiles.firstIndex(of: selectedWorkspace), index > 0 else { return }
        connections.move(fromOffsets: IndexSet(integer: index), toOffset: 0)
    }

    private func restoreChatGPT(interactive: Bool = false,
                                restore: @escaping @MainActor () async throws -> ChatGPTSession? = ChatGPTSession.restore) -> Task<Void, Never>? {
        guard !busy, !loginBusy, chatGPT == nil else { return nil }
        loginBusy = true
        let task = Task {
            defer { restoreTask = nil }
            do {
                try Task.checkCancellation()
                let session = try await restore()
                try Task.checkCancellation()
                chatGPTNeedsLogout = false
                loginBusy = false
                if let session { connect(session) }
                else if interactive { signIn(clientID: ChatGPTSession.currentClient) }
            } catch {
                loginBusy = false
                guard !Task.isCancelled else { return }
                chatGPTNeedsLogout = !(error is ChatGPTSession.SignedOut)
                message = error.localizedDescription
            }
        }
        if interactive { restoreTask = task }
        return task
    }

    private func connect(_ session: ChatGPTSession) {
        activate(.chatGPT)
        chatGPT = session
        if !session.models.contains(where: { $0.slug == chatGPTModel }) {
            let defaults = ChatGPTProvider.defaults(for: session)
            chatGPTModel = defaults.model
            chatGPTEffort = defaults.effort
        }
        confirmPlan = !UserDefaults.standard.bool(forKey: "chatGPTPlanConfirmed")
    }

    func signIn(clientID: String?) {
        signIn {
            try await ChatGPTSession.signIn(clientID: clientID) { NSWorkspace.shared.open($0) }
        }
    }

    func signIn(using authenticate: @escaping @MainActor () async throws -> ChatGPTSession) {
        guard !busy, !loginBusy, !chatGPTNeedsLogout, chatGPT == nil else { return }
        loginBusy = true
        message = ""
        signInTask = Task {
            defer {
                chatGPTClients = ChatGPTSession.registeredClients()
                loginBusy = false
                signInTask = nil
            }
            do {
                try Task.checkCancellation()
                let session = try await authenticate()
                try Task.checkCancellation()
                connect(session)
                if tour == .welcome { tour = .access }
                showSettings()
            } catch ChatGPTError.logoutRequired {
                guard !Task.isCancelled else { return }
                chatGPTNeedsLogout = true
                message = ChatGPTError.logoutRequired.localizedDescription
            } catch {
                if !Task.isCancelled { fail(error) }
            }
        }
    }

    func cancelSignIn() {
        restoreTask?.cancel()
        signInTask?.cancel()
        if canResumeDatabricks { databricksRoute = .account }
        if databricksRoute == .newWorkspace {
            databricksRoute = provider == .databricks && selectedWorkspace != nil ? .account : .providers
            message = ""
        }
    }

    func signOut() {
        guard !busy, !loginBusy else { return }
        Workspace.clearTokens()
        message = ""
        disconnectChatGPT()
    }

    private func disconnectChatGPT() {
        let session = chatGPT
        chatGPT = nil
        loginBusy = true
        Task {
            defer { loginBusy = false }
            do {
                let confirmed = try await ChatGPTSession.signOut(session)
                if !confirmed {
                    if !message.isEmpty { message += "\n" }
                    message += ChatGPTSession.localLogoutMessage
                }
                chatGPTNeedsLogout = false
            } catch {
                chatGPTNeedsLogout = true
                if !message.isEmpty { message += "\n" }
                message += error.localizedDescription
            }
        }
    }

    func refreshWorkspaces() async {
        guard provider == .databricks || showingDatabricks, !loginBusy, !busy else { return }
        databricksUserName = nil
        Workspace.clearTokens()
        loginBusy = true
        defer { loginBusy = false }
        guard DatabricksCLI.executable != nil else {
            cliState = .missing
            connections = []
            message = ""
            return
        }
        cliState = .ready
        do {
            connections = try await Workspace.connections()
            if selectedWorkspace == nil {
                selectedWorkspace = nil
                if databricksRoute == .account { databricksRoute = .workspaces }
            } else { showSelectedWorkspaceFirst() }
            message = ""
        } catch { message = error.localizedDescription }
    }

    func confirmInstallation() {
        guard showingDatabricks, cliState == .missing, !busy, !loginBusy, settings.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Databricks CLI をインストールしますか？"
        alert.informativeText = "この Mac に合った方法で、Databricks の公式ツールをインストールします。完了すると、接続先を選べます。"
        alert.addButton(withTitle: "インストール")
        alert.addButton(withTitle: "キャンセル")
        alert.beginSheetModal(for: settings) { response in
            guard response == .alertFirstButtonReturn else { return }
            self.cliState = .installing
            self.message = ""
            Task {
                do {
                    try await DatabricksCLI.install()
                    await self.refreshWorkspaces()
                } catch {
                    self.cliState = .missing
                    self.message = "インストールできませんでした。\n" + error.localizedDescription
                }
            }
        }
    }

    func signInWithURL() {
        do { signIn(to: try Workspace.newProfile(url: workspaceURL), via: .url) }
        catch { message = error.localizedDescription }
    }

    func signIn(to workspace: Workspace, via method: Workspace.SignInMethod,
                using authenticate: @escaping @MainActor (Workspace, Workspace.SignInMethod, () -> Void) async throws -> Workspace.SignInResult
                    = { try await $0.signIn($1, beforeBrowserLogin: $2) }) {
        guard showingDatabricks, cliState == .ready, !busy, !loginBusy else { return }
        switch method {
        case .url: guard databricksRoute == .newWorkspace else { return }
        case .profile, .browser: guard databricksRoute != .newWorkspace, workspace.matches(profiles) else { return }
        }
        loginBusy = true
        message = ""
        let active = provider == .databricks ? selectedWorkspace : nil
        if workspace.name == active?.name && method == .profile { databricksUserName = nil }
        databricksAttempt = (workspace, method)
        signInTask = Task {
            defer {
                databricksAttempt = nil
                signInTask = nil
                loginBusy = false
            }
            do {
                let result = try await authenticate(workspace, method) {
                    // The CLI can replace this profile's credentials before we can verify the user.
                    if workspace.name == active?.name {
                        selectedWorkspace = nil
                        databricksUserName = nil
                    }
                }
                try Task.checkCancellation()
                connections = result.connections
                selectedWorkspace = result.workspace
                databricksUserName = result.userName
                showSelectedWorkspaceFirst()
                activate(.databricks)
                workspaceURL = ""
                if method != .profile { showSettings() }
            } catch {
                if let active, selectedWorkspace == nil {
                    databricksRoute = .failed(active)
                    message = "認証情報が変わった可能性があります。録音を再開するには、ログインをもう一度確認してください。"
                    if !Task.isCancelled { message += "\n" + error.localizedDescription }
                    return
                }
                guard !Task.isCancelled else { return }
                if method != .url { databricksRoute = .failed(workspace) }
                message = error.localizedDescription
            }
        }
    }

    func allowMic() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            microphone = await AVCaptureDevice.requestAccess(for: .audio)
            if microphone && !busy { Clip.warmUp(microphoneID: inputDevice) }
        } else { openPrivacy("Microphone") }
    }

    static func microphoneAllowed(
        _ status: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio),
        request: () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }
    ) async -> Bool {
        switch status {
        case .authorized: true
        case .notDetermined: await request()
        default: false
        }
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

    func canStartRecording(_ mode: Mode) -> Bool {
        guard !busy, !confirmPlan, cliState != .installing, !loginBusy || canResumeDatabricks else { return false }
        guard let activeTour else { return true }
        return activeTour.mode == mode
    }

    private func updateMenu() {
        item.button?.image = NSImage(systemSymbolName: recording ? "record.circle.fill" : "waveform", accessibilityDescription: "Univo")
        item.button?.contentTintColor = recording ? .systemRed : nil
        start.title = recording ? "録音を停止" : busy ? phase.status : "音声入力を開始"
        translateItem.title = "翻訳を開始"
        translateItem.isHidden = busy
        draftItem.isHidden = busy || activeTour != nil
        draftItem.title = approvedImageTarget == nil ? "AI 作文を開始" : "AI 作文を開始（Slack スレッドでは画像を送信）"
        for (mode, entry) in [(Mode.dictate, start), (.translate, translateItem), (.compose, draftItem)] {
            entry.isEnabled = recording || canStartRecording(mode)
            if !busy && modifierState == .ready {
                let label = shortcutStyle.keys(for: mode).joined(separator: " + ")
                if !label.isEmpty { entry.title += "　\(label)" }
            }
        }
        discard.isHidden = !phase.canCancel
        copy.isEnabled = history.latest != nil
        if busy {
            let size = RecordingView.size(for: phase.target, composing: phase.run?.mode == .compose)
            hud.setContentSize(size)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
                hud.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - hud.frame.width / 2, y: screen.visibleFrame.minY + 36))
            }
            hud.orderFrontRegardless()
        } else { hud.orderOut(nil) }
    }

    @objc func openHome() { open(.home) }
    @objc func openSettings() {
        if !busy && !loginBusy { presentPreferences(.general) }
        showSettings()
    }
    @objc func showResult() { open(.history) }

    private func leaveTour() {
        if let tour, tour.mode != nil { pausedPractice = (tour, practiceText) }
        tour = nil
    }

    func presentPreferences(_ page: Preferences) {
        if tour != nil { leaveTour() }
        preferences = page
        message = ""
    }

    func dismissPreferences() {
        cancelSignIn()
        preferences = nil
        message = ""
    }

    private func selectPane(_ page: Pane) {
        leaveTour()
        pane = page
    }

    private func open(_ page: Pane) {
        if !busy && !loginBusy { selectPane(page) }
        showSettings()
    }

    @objc func startTour() {
        guard !busy, !loginBusy else { return }
        if let pausedPractice {
            tour = pausedPractice.step
            practiceText = pausedPractice.text
            self.pausedPractice = nil
        } else if tour?.mode == nil {
            shortcutVerified = false
            tour = .welcome
        }
        showSettings()
    }

    func finishTour() {
        guard !busy, !loginBusy else { return }
        UserDefaults.standard.set(true, forKey: "tourCompleted")
        tour = nil
        pane = .home
        if !configured { preferences = .account }
        showSettings()
    }
    func windowWillClose(_ notification: Notification) {
        history.recovery = nil
        preferences = nil
        cancelSignIn()
        pausedPractice = nil
        if tour != nil {
            if case .practice = phase.run?.delivery { cancel() }
            tour = nil
        }
    }

    @objc func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        settings.makeKeyAndOrderFront(nil)
    }

    @objc func copyLatest() {
        history.prune()
        if let latest = history.latest { copyResult(latest) }
    }
    func copyResult(_ item: HistoryItem) {
        copyText(item.text, html: item.html)
    }
    func copyText(_ text: String, html: String? = nil) {
        message = Self.copy(text, html: html, to: .general) ? "コピーしました。" : "コピーできませんでした。"
    }
    static func copy(_ text: String, html: String?, to board: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return false }
        if let html { item.setString(html, forType: .html) }
        board.clearContents()
        return board.writeObjects([item])
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        history.prune()
        updateMenu()
        checkUpdates.isEnabled = canCheckForUpdates
    }
    @objc func checkForUpdates() {
        guard canCheckForUpdates else { return }
        item.button?.title = ""
        item.button?.toolTip = nil
        updates.checkForUpdates(nil)
    }
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        allowUpdateRestart()
    }
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        updateRelaunchPending = true
    }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        updateRelaunchPending = false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Sparkle asks macOS to quit asynchronously. Recording may have started since the first check.
        if updateRelaunchPending && !allowUpdateRestart() { return .terminateCancel }
        return .terminateNow
    }
    private func allowUpdateRestart() -> Bool {
        guard safeToUpdate else {
            message = "処理中のため再起動を見送りました。準備済みのアップデートは Univo の終了時に適用されます。"
            item.button?.imagePosition = .imageLeading
            item.button?.title = "終了時に更新"
            item.button?.toolTip = message
            return false
        }
        return true
    }
    @objc func quit() {
        updateRelaunchPending = false
        NSApp.terminate(nil)
    }
    func applicationWillTerminate(_ notification: Notification) { cancelSignIn(); cancel() }
    @objc func cancel() {
        guard phase.canCancel else { return }
        phase.run?.context?.cancel()
        switch phase {
        case let .preparing(_, clip?), let .recording(_, clip, _), let .recognizing(_, clip): clip.discard()
        default: break
        }
        work?.cancel()
        work = nil
        phase = .idle
        message = "キャンセルしました。"
    }

    @objc func dictate() { toggleRecording(.dictate) }
    @objc func translate() { toggleRecording(.translate) }
    @objc private func compose() { toggleRecording(.compose) }

    func hotKeyPressed(_ mode: Mode) {
        if tour == .keys {
            if mode == .dictate { shortcutVerified = true; message = "" }
            else { message = "\(mode.title)用のキーです。音声入力のキーを押してください。" }
            return
        }
        toggleRecording(mode)
    }

    func makeRecordingRun(_ mode: Mode) -> RecordingRun? {
        guard var provider = configuredProvider(for: mode) else { return nil }
        let target = mode == .translate ? Locale(identifier: targetLanguage) : nil
        var formatter = TranscriptFormatter(locale: Locale(identifier: language), target: target)
        let delivery: RecordingRun.Delivery = activeTour == nil
            ? .external(Destination.capture()) : .practice(PracticeDestination(settings))
        if var service = provider as? DatabricksProvider {
            var appName: String?
            if service.allowServiceImprovement, case let .external(destination?) = delivery {
                appName = NSRunningApplication(processIdentifier: destination.pid)?.localizedName
            }
            service.recordingTags = (mode.rawValue, formatter.locale.identifier, target?.identifier, appName)
            provider = service
        }
        var field = WritingField.unknown
        if mode != .translate, formatForField || mode == .compose, case let .external(target?) = delivery {
            field = target.writingField
            if formatForField { formatter.field = field }
        }
        var run = RecordingRun(provider: provider, formatter: formatter, delivery: delivery, dictionary: dictionary,
                               mode: mode, requiresThread: mode == .compose && field == .thread)
        if let target = run.destination, run.requiresThread || (deepContext && screenAllowed) {
            run.screenTarget = target.screenTarget
            if run.requiresThread, case .conversation = run.area { run.imageTarget = approvedImageTarget }
            if deepContext && screenAllowed, run.area != nil, run.imageTarget == nil {
                run.context = ScreenContext()
            }
        }
        return run
    }

    @objc func togglePracticeRecording() {
        guard settings.isKeyWindow, let mode = tour?.mode else { return }
        if let practiceEditor, practiceEditor.window === settings {
            settings.makeFirstResponder(practiceEditor)
        }
        toggleRecording(mode)
    }

    func toggleRecording(_ mode: Mode) {
        if case .preparing = phase { cancel(); return }
        if recording { stopRecording(); return }
        guard canStartRecording(mode) else { return }
        if provider == .databricks && DatabricksCLI.executable == nil { cliState = .missing }
        guard let run = makeRecordingRun(mode) else {
            presentPreferences(.account)
            message = (showingDatabricks ? Provider.databricks : provider).labels.connectionPrompt
            showSettings()
            return
        }
        guard !run.provider.model.isEmpty else {
            presentPreferences(.advanced)
            showSettings()
            message = "モデル名を入力してください。"
            return
        }
        if case .practice(nil) = run.delivery {
            message = "右の入力欄にカーソルを置いてください。"
            return
        }
        message = ""
        let input = inputDevice
        phase = .preparing(run)
        work = Task {
            guard !Task.isCancelled else { return }
            let allowed = await Self.microphoneAllowed()
            guard !Task.isCancelled else { return }
            microphone = allowed
            do {
                guard allowed else { throw VoiceError("システム設定でマイクを許可してください。") }
                let clip = try Clip(microphoneID: input)
                if !clip.isRunning {
                    phase = .preparing(run, clip)
                    try await Self.waitForMicrophone { clip.isRunning }
                }
                phase = .recording(run, clip, Date())
                if let target = run.destination, let area = run.area {
                    run.context?.start { await target.visibleLines(in: area) }
                }
                try await Task.sleep(for: .seconds(180))
                stopRecording()
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }

    static func waitForMicrophone(timeout: Duration = .seconds(5), running: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !running() {
            guard ContinuousClock.now < deadline else { throw SpeechError.notRecording }
            try await Task.sleep(for: .milliseconds(10))
        }
        try Task.checkCancellation()
    }

    func stopRecording() {
        guard case let .recording(run, clip, _) = phase else { return }
        work?.cancel()
        phase = .recognizing(run, clip)
        work = Task {
            do {
                try Task.checkCancellation()
                let words = try await recognize(clip, locale: run.formatter.locale)
                try Task.checkCancellation()
                try await finishRecording(run, words: words)
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }

    func finishRecording(_ run: RecordingRun, words: String) async throws {
        phase = .formatting(run)
        let candidates = run.context?.finish() ?? []
        let spellings = !candidates.isEmpty && deepContext && run.areaIsCurrent ? candidates : []
        let result: FormattingResult
        do {
            if run.mode != .compose {
                result = try await run.formatter.format(words, using: run.provider, spellings: spellings)
            } else if let provider = imageProvider(for: run), let area = run.area,
                      let png = await run.destination?.threadPNG(in: area) {
                result = try await provider.slackReply(words: words, locale: run.formatter.locale, threadPNG: png,
                                                       fallbackField: run.formatter.field) {
                    CGPreflightScreenCaptureAccess() && self.imageProvider(for: run) != nil
                }
            } else {
                try Task.checkCancellation()
                result = try await run.provider.complete(.composition(words, field: run.formatter.field,
                                                                       locale: run.formatter.locale, spellings: spellings))
            }
        } catch {
            guard !Task.isCancelled else { return }
            await deliver(run, words: words, output: nil)
            throw error
        }
        try Task.checkCancellation()
        phase = .inserting(run)
        await deliver(run, words: words, output: result.text, gateway: result.gateway)
        try Task.checkCancellation()
        phase = .idle
    }

    func deliver(_ run: RecordingRun, words: String, output: String?, gateway: FormattingResult.Gateway? = nil) async {
        let spelling = Spelling(dictionary: run.dictionary)
        switch run.delivery {
        case let .practice(target):
            history.record(nil, needsCopy: false)
            guard let output else { return }
            if target?.insert(spelling.apply(to: output)) != true {
                message = "入力先が変わったため、練習欄に入力しませんでした。"
            }
        case let .external(target):
            var item = HistoryItem.result(mode: run.mode, raw: words, output: output, field: run.formatter.field, spelling: spelling)
            item.gatewayRequestId = gateway?.requestID
            item.serviceImprovementAllowed = gateway?.serviceImprovementAllowed
            guard let output = item.output else {
                history.record(item, needsCopy: true)
                selectPane(.history)
                return
            }
            let insertion = run.canDeliverToConversation ? await target?.insert(output) ?? .unavailable : .unavailable
            history.record(item, needsCopy: insertion != .inserted)
            guard !Task.isCancelled else { return }
            if insertion == .inserted {
                message = "入力しました。"
                return
            }
            selectPane(.history)
            message = insertion == .unconfirmed
                ? "入力結果を確認できません。貼り付ける前に入力欄を確認してください。"
                : "入力先を確認できませんでした。結果をコピーして貼り付けてください。"
            showSettings()
        }
    }

    private func recognize(_ clip: Clip, locale: Locale) async throws -> String {
        defer { clip.discard() }
        return try await Transcriber.transcribe(clip.stop(), locale: locale)
    }

    private func fail(_ error: Error) {
        phase.run?.context?.cancel()
        if case .formatting(let run) = phase {
            let operation = run.mode.operation
            switch run.delivery {
            case .practice: message = "\(operation)に失敗しました。もう一度試してください。"
            case .external: message = "\(operation)に失敗しました。原文をコピーできます。"
            }
            message += "\n" + error.localizedDescription
        } else if let speech = error as? SpeechError {
            switch speech {
            case .noSpeech: message = "発話を検出できませんでした。もう一度録音してください。"
            case .microphoneUnavailable:
                presentPreferences(.general)
                message = "選択したマイクが使えません。再接続するか、設定で別のマイクを選んでください。"
            case .notRecording: message = "録音できませんでした。マイクの接続を確認してください。"
            case .interrupted: message = "録音が中断されました。マイクを確認して再録音してください。"
            default: message = "このMacで選択した言語の音声認識を利用できません。"
            }
        } else { message = error.localizedDescription }
        if let failure = error as? ChatGPTError {
            showUsage = failure == .limit || failure == .permission
            if chatGPT != nil && (failure == .signIn || failure == .permission) { disconnectChatGPT() }
        }
        phase = .idle
        showSettings()
    }
}
