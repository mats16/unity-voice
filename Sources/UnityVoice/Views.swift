import SwiftUI
import VoiceCore

struct SettingsView: View {
    @Bindable var app: App
    private let dictionarySearch = State(initialValue: "")
    private let hovered = State<String?>(initialValue: nil)

    var body: some View {
        Group {
            if let step = app.tour {
                TourView(app: app, step: step)
            } else {
                HStack(spacing: 0) {
                    sidebar
                    VStack(alignment: .leading, spacing: 0) {
                        if app.pane == .home {
                            HStack {
                                Text("声で、すぐに入力。").font(.system(size: 36, weight: .bold))
                                Spacer()
                                Button(app.pausedPractice == nil ? "練習する" : "練習に戻る", systemImage: "play.circle") {
                                    if app.pausedPractice == nil && app.configured && app.microphone { app.tour = .message }
                                    else { app.startTour() }
                                }
                                .buttonStyle(.plain).disabled(app.busy || app.loginBusy)
                            }.padding(.top, 34).padding(.bottom, 22)
                        } else {
                            Text(app.pane.rawValue).font(.system(size: 32, weight: .bold))
                                .padding(.top, 34).padding(.bottom, 22)
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 24) {
                                switch app.pane {
                                case .home: HomeView(app: app)
                                case .history: HistoryView(app: app)
                                case .dictionary: DictionaryView(app: app, search: dictionarySearch.projectedValue)
                                }
                            }.padding(.horizontal, 2).padding(.bottom, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .background(Color(nsColor: .textBackgroundColor))
                        .id(app.pane == .history ? app.history.lastRecordedID : nil)
                        .id(app.pane)
                        if app.preferences == nil { notice }
                    }
                    .padding(.horizontal, 30)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .disabled(app.preferences != nil)
                .allowsHitTesting(app.preferences == nil)
                .accessibilityHidden(app.preferences != nil)
                .overlay {
                    if let page = app.preferences {
                        Button { app.dismissPreferences() } label: {
                            Color.black.opacity(0.45).contentShape(Rectangle())
                        }.buttonStyle(.plain).focusable(false).accessibilityHidden(true)
                        preferences(page)
                    }
                }
            }
        }
        .frame(width: 940, height: 640)
        .ignoresSafeArea()
        .sheet(item: $app.dictionaryDraft) { entry in
            DictionaryView.Editor(app: app, draft: State(initialValue: entry)) { dictionarySearch.wrappedValue = "" }
        }
        .alert("ChatGPT プランを使用します", isPresented: $app.confirmPlan) {
            Button("確認しました") { UserDefaults.standard.set(true, forKey: "chatGPTPlanConfirmed") }
        } message: {
            Text("整文・翻訳・AI 作文には、練習を含めて ChatGPT の利用枠またはクレジットを使います。利用上限は ChatGPT の設定で管理できます。")
        }
        .task(id: app.modifierState) {
            while !Task.isCancelled && app.modifierState == .needsPermission {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled && !app.busy && AXIsProcessTrusted() { app.configureShortcuts() }
            }
        }
    }

    private var brand: some View {
        HStack(spacing: 6) {
            BrandMark(size: 36)
            Text("Univo").font(.system(size: 16, weight: .semibold))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            brand.padding(.leading, 6).padding(.bottom, 17)
                .opacity(app.preferences == nil ? 1 : 0)
            ForEach([App.Pane.home, .history, .dictionary], id: \.self) { page in
                navigationButton(page.rawValue, page.icon, selected: app.pane == page) {
                    app.pane = page
                    app.message = ""
                }
            }
            Spacer()
            tourBanner.padding(.bottom, 9)
            Divider().padding(.horizontal, 8)
            HStack {
                ForEach([App.Preferences.account, .general], id: \.self) { page in
                    if page == .general { Spacer() }
                    iconButton(page.rawValue, page.icon) { app.presentPreferences(page) }
                }
            }.padding(.horizontal, 4)
        }
        .padding(.horizontal, 12).padding(.top, 44).padding(.bottom, 10)
        .frame(width: 188).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 19))
        .padding([.leading, .vertical], 8)
    }

    private var tourBanner: some View {
        let resume = app.pausedPractice != nil
        return Button { app.startTour() } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("セットアップツアー").font(.system(size: 14, weight: .semibold))
                Text(resume ? "前回の練習を続けられます" : "音声入力と翻訳を試せます")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    Image(systemName: "play.fill").font(.system(size: 10))
                    Text(resume ? "練習に戻る" : "ツアーを始める").font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity).frame(height: 35).foregroundStyle(.white)
                .background(Color(red: 0.14, green: 0.35, blue: 0.96), in: Capsule())
                .padding(.top, 5)
            }
            .padding(12)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain).disabled(app.busy || app.loginBusy)
    }

    private func navigationButton(_ title: String, _ icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).frame(height: 38).contentShape(Rectangle())
                .background(.primary.opacity(selected ? 0.085 : hovered.wrappedValue == title ? 0.04 : 0),
                            in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { hovered.wrappedValue = $0 ? title : nil }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func iconButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).labelStyle(.iconOnly).font(.system(size: 15))
                .foregroundStyle(.primary.opacity(hovered.wrappedValue == title ? 1 : 0.72))
                .frame(width: 34, height: 34).contentShape(Rectangle())
                .background(.primary.opacity(hovered.wrappedValue == title ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain).help(title)
        .onHover { hovered.wrappedValue = $0 ? title : nil }
    }

    private func preferences(_ page: App.Preferences) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                brand.padding(.leading, 6).padding(.bottom, 16)
                ForEach([App.Preferences.account, .general], id: \.self) { tab in
                    navigationButton(tab.rawValue, tab.icon, selected: page == tab || (tab == .general && page == .advanced)) {
                        if tab != page { app.presentPreferences(tab) }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.top, 20).frame(width: 178)
            .background(.primary.opacity(0.035))
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        Text(page.rawValue).font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader)
                        switch page {
                        case .account:
                            section("整文・翻訳の接続先", "person.crop.circle") { LoginView(app: app) }
                            privacy
                        case .general: general
                        case .advanced: advanced
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 34).padding(.trailing, 42).padding(.vertical, 26)
                }.id(page)
                notice.padding(.horizontal, 34)
            }
        }
        .overlay(alignment: .topTrailing) {
            iconButton("閉じる", "xmark") { app.dismissPreferences() }
                .keyboardShortcut(.cancelAction).padding(7)
        }
        .frame(width: 824, height: 556)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.24), radius: 24, y: 12)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }

    @ViewBuilder private var notice: some View {
        if !app.message.isEmpty {
            Divider()
            Text(app.message).textSelection(.enabled).padding(.vertical, 14)
            if app.showUsage { chatGPTUsageLink.padding(.bottom, 14) }
        }
    }

    private func section(_ title: String, _ icon: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(title, systemImage: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
            Divider()
            content()
        }
    }

    @ViewBuilder private var general: some View {
        if !app.configured {
            SettingRow("接続先を設定してください", "整文と翻訳に Databricks または ChatGPT を使います。") {
                Button("アカウントを開く") { app.presentPreferences(.account) }
            }
        }
        section("ショートカット", "keyboard") {
            SettingRow("音声入力", "一度押して話し、もう一度押して入力します。") {
                ShortcutPicker(app: app, mode: .dictate)
            }
            SettingRow("翻訳", "Shift を押しながら音声入力キーを押します。") {
                ShortcutPicker(app: app, mode: .translate)
            }
            SettingRow("AI 作文", "書きたい内容を指示し、音声入力キーで止めると、作成した文章をそのまま入力します。") {
                ShortcutPicker(app: app, mode: .compose)
            }
        }
        section("音声と言語", "mic") {
            MicrophonePicker(selection: $app.microphoneID).disabled(app.busy)
            SettingRow("話す言語", "この Mac で文字起こしに使う言語です。") {
                LanguagePicker(selection: $app.language, languages: app.languages, title: "話す言語")
            }
            SettingRow("翻訳先", "翻訳中は録音バーの上に表示されます。") {
                LanguagePicker(selection: $app.targetLanguage, title: "翻訳先")
            }
        }
        section("入力の補助", "text.viewfinder") {
            SettingRow("入力先に合わせて整文", "入力欄に合わせて段落や箇条書きを整えます。画面収録は不要です。") {
                Toggle("入力先に合わせて整文", isOn: $app.formatForField).labelsHidden().toggleStyle(.switch).disabled(app.busy)
            }
            ContextSetting(app: app)
        }
        if app.provider == .databricks, let workspace = app.selectedWorkspace, app.canOpenBrowser(for: workspace) {
            section("データの利用", "hand.raised") {
                SettingRow("Univo のサービス改善への利用を許可", "オンにすると、入力と応答の品質評価やプロンプトの調整を許可し、入力先のアプリ名も送ります。画像付きの Slack 返信案は改善対象外で、アプリ名も送りません。すべての Databricks OAuth 接続で入力の種類と言語設定は常に送ります。ログの保存設定は変わりません。") {
                    Toggle("Univo のサービス改善への利用を許可", isOn: $app.allowServiceImprovement)
                        .labelsHidden().toggleStyle(.switch).disabled(app.busy)
                }
            }
        }
        section("アクセス許可", "hand.raised") { PermissionsView(app: app) }
        Button("開発者設定…") { app.presentPreferences(.advanced) }
            .buttonStyle(.plain).foregroundStyle(.secondary)
    }

    @ViewBuilder private var advanced: some View {
        Button("設定に戻る", systemImage: "chevron.left") { app.presentPreferences(.general) }.buttonStyle(.plain)
        section(app.provider.labels.service, "slider.horizontal.3") {
            let custom = app.provider == .chatGPT ? $app.customChatGPT : $app.customDatabricks
            SettingRow("モデル設定を上書き", "実験用の設定です。オフにすると、この接続先の推奨設定に戻ります。") {
                Toggle("モデル設定を上書き", isOn: custom).labelsHidden().toggleStyle(.switch)
            }
            if custom.wrappedValue {
                if app.provider == .databricks {
                    SettingRow("モデル", "Unity Gateway のサービス名を入力します。") {
                        TextField("system.ai.…", text: $app.databricksModel)
                            .textFieldStyle(.plain).padding(.horizontal, 12).frame(width: 246, height: 40)
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.14)))
                            .accessibilityLabel("モデル")
                    }
                } else if let session = app.chatGPT {
                    SettingRow("モデル", "ChatGPT プランで利用できるモデルです。") {
                        ChoiceMenu(title: "モデル", selection: $app.chatGPTModel,
                                   options: session.models.map { ($0.slug, $0.display_name) })
                    }
                } else {
                    Button("アカウントを開いて ChatGPT にログイン") { app.presentPreferences(.account) }
                }
                let effort = app.provider == .chatGPT ? $app.chatGPTEffort : $app.databricksEffort
                SettingRow("推論の強さ", "モデルが対応する effort を選んでください。") {
                    ChoiceMenu(title: "推論の強さ", selection: effort,
                               options: [("", "指定なし")] + ["none", "minimal", "low", "medium", "high"].map { ($0, $0) })
                }
            } else if let provider = app.configuredProvider(for: .dictate) {
                if let draft = app.configuredProvider(for: .compose), draft.model != provider.model {
                    LabeledContent("音声入力・翻訳") {
                        Text(provider.model).font(.body.monospaced()).textSelection(.enabled)
                    }
                    LabeledContent("AI 作文") {
                        Text(draft.model).font(.body.monospaced()).textSelection(.enabled)
                    }
                } else {
                    Text(provider.model).font(.body.monospaced()).textSelection(.enabled)
                }
            }
        }.disabled(app.busy || app.loginBusy)
        privacy
    }

    private var privacy: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock").accessibilityHidden(true)
            Text(app.privacyNote).lineSpacing(4)
        }
        .foregroundStyle(.secondary)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

}

struct SettingRow<Control: View>: View {
    let title: String
    let note: String
    let control: Control

    init(_ title: String, _ note: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.note = note
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            control.fixedSize()
        }
    }
}

struct PermissionsView: View {
    let app: App
    var body: some View {
        SettingRow("マイク", "声を録音するために必要です。") {
            if app.microphone { allowed }
            else { Button("マイクを許可") { Task { await app.allowMic() } } }
        }
        SettingRow("アクセシビリティ", "ショートカットと入力欄への自動入力に必要です。") {
            if app.trusted { allowed }
            else { Button("許可する") { app.allowAccessibility() }.buttonStyle(.borderedProminent).disabled(app.busy) }
        }
        if app.modifierState == .unavailable {
            Text("キーを検出できません。Univo を開き直してください。").foregroundStyle(.orange)
        }
    }
    private var allowed: some View {
        Label("許可済み", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    }
}

struct ChoiceMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(id: Value, name: String)]
    var width: CGFloat = 246
    var keycap = false
    var unavailable: Value?
    var displayName: String?

    private let open = State(initialValue: false)
    private let hovered = State(initialValue: false)
    private let highlighted = State<Value?>(initialValue: nil)
    @FocusState private var listFocused: Bool

    var body: some View {
        let label = displayName ?? options.first { $0.id == selection }?.name ?? String(describing: selection)
        let shape = RoundedRectangle(cornerRadius: 10)
        Button { open.wrappedValue.toggle() } label: {
            HStack(spacing: 8) {
                if keycap { Keycaps(keys: [label]) }
                else { Text(label).lineLimit(1).truncationMode(.middle) }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary).rotationEffect(.degrees(open.wrappedValue ? 180 : 0))
            }
            .padding(.leading, keycap ? 7 : 12).padding(.trailing, 13).frame(width: width, height: 40)
            .background(Color(nsColor: .textBackgroundColor), in: shape)
            .overlay(shape.fill(.primary.opacity(hovered.wrappedValue ? 0.035 : 0)))
            .overlay(shape.strokeBorder(.primary.opacity(open.wrappedValue ? 0.45 : 0.14)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered.wrappedValue = $0 }
        .accessibilityLabel(title).accessibilityValue(label).help(label)
        .disabled(options.isEmpty)
        .popover(isPresented: open.projectedValue) {
            ScrollViewReader { proxy in
                let ids = options.map(\.id).filter { $0 != unavailable }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(options, id: \.id) { option in
                            let selected = selection == option.id
                            Button { choose(option.id) } label: {
                                HStack(spacing: 8) {
                                    Text(option.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 0)
                                    if selected { Image(systemName: "checkmark").fontWeight(.semibold) }
                                }
                                .padding(.horizontal, 10).frame(height: 36)
                                .background(.primary.opacity(highlighted.wrappedValue == option.id ? 0.09 : selected ? 0.045 : 0),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).disabled(option.id == unavailable)
                            .focusable(false)
                            .onHover { if $0 && option.id != unavailable { highlighted.wrappedValue = option.id } }
                            .accessibilityAddTraits(selected ? .isSelected : []).help(option.name)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: width, height: CGFloat(min(9, options.count)) * 36).padding(6)
                .focusable(true, interactions: .edit).focusEffectDisabled().focused($listFocused)
                .onAppear { listFocused = true }
                .onChange(of: ids, initial: true) { previous, current in
                    if previous != current, let id = highlighted.wrappedValue, current.contains(id) { return }
                    highlighted.wrappedValue = current.contains(selection) ? selection : current.first
                    if let id = highlighted.wrappedValue { proxy.scrollTo(id, anchor: .center) }
                }
                .onKeyPress(keys: [.upArrow, .downArrow, .return, .space]) { key in
                    guard let id = highlighted.wrappedValue else { return .ignored }
                    if key.key == .return || key.key == .space {
                        choose(id)
                        return .handled
                    }
                    guard let index = ids.firstIndex(of: id) else { return .ignored }
                    let next = index + (key.key == .upArrow ? -1 : 1)
                    if ids.indices.contains(next) {
                        highlighted.wrappedValue = ids[next]
                        proxy.scrollTo(ids[next])
                    }
                    return .handled
                }
                .onExitCommand { open.wrappedValue = false }
            }
        }
    }

    private func choose(_ value: Value) {
        guard value != unavailable, options.contains(where: { $0.id == value }) else { return }
        selection = value
        open.wrappedValue = false
    }
}

private struct MicrophonePicker: View {
    @Binding var selection: String
    private let inputs = State(initialValue: (devices: [Microphone](), defaultName: String?.none))

    var body: some View {
        let (devices, defaultName) = inputs.wrappedValue
        let selected = devices.first { $0.id == selection }
        let system = "システムのデフォルト"
        let missing = !selection.isEmpty && selected == nil
        let note = if selection.isEmpty {
            defaultName ?? "入力機器がありません。"
        } else if missing {
            "再接続するか、別のマイクを選んでください。"
        } else {
            "Univo だけでこのマイクを使います。"
        }
        SettingRow("使用するマイク", note) {
            let choices = [("", defaultName.map { "\(system)（\($0)）" } ?? system)]
                + (missing ? [(selection, "未接続")] : []) + devices.map { ($0.id, $0.name) }
            ChoiceMenu(title: "使用するマイク", selection: $selection, options: choices,
                       unavailable: missing ? selection : nil, displayName: selection.isEmpty ? system : selected?.name)
        }
        .task {
            await Microphone.observe { inputs.wrappedValue = ($0, $1) }
        }
    }
}

struct LanguagePicker: View {
    @Binding var selection: String
    var languages = ["en_US", "en_GB", "ja_JP", "ko_KR", "zh_Hans_CN", "zh_Hant_TW", "fr_FR", "de_DE",
                     "es_ES", "it_IT", "pt_BR", "nl_NL", "th_TH", "vi_VN", "id_ID", "hi_IN", "ar_SA"]
    let title: String

    static func name(_ id: String) -> String { Locale(identifier: "ja").localizedString(forIdentifier: id) ?? id }

    var body: some View {
        ChoiceMenu(title: title, selection: $selection, options: languages.map { ($0, Self.name($0)) })
    }
}

struct ShortcutPicker: View {
    let app: App
    let mode: Mode

    var body: some View {
        if mode == .dictate {
            ChoiceMenu(title: "音声入力キー", selection: Binding(get: { app.shortcutStyle }, set: app.setShortcutStyle),
                       options: ShortcutStyle.allCases.map { ($0, $0.title) }, keycap: true)
                .disabled(app.busy)
                .help("音声入力キーを変更すると、翻訳キーも切り替わります。")
        } else {
            HStack(spacing: 5) { Keycaps(keys: app.shortcutStyle.keys(for: mode)) }
                .padding(.horizontal, 7).frame(width: 246, height: 40, alignment: .leading)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)
        }
    }
}

struct Keycaps: View {
    let keys: [String]
    var active = false
    var body: some View {
        if keys.isEmpty { Text("メニューバーから開始").font(.callout).foregroundStyle(.secondary) }
        ForEach(keys, id: \.self) { part in
            Text(part).font(.system(size: 12, weight: .medium)).fixedSize()
                .padding(.horizontal, 7).frame(height: 25)
                .foregroundStyle(active ? Color.white : .primary)
                .background(active ? Color.blue : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.primary.opacity(0.14)))
                .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
        }
    }
}

struct RecordingView: View {
    let app: App

    static func size(for target: Locale?, composing: Bool = false) -> CGSize {
        CGSize(width: 284, height: target == nil && !composing ? 56 : 98)
    }

    var body: some View {
        if case let .recording(run, clip, started) = app.phase {
            TimelineView(.periodic(from: started, by: 0.08)) { context in
                recording(target: run.formatter.target, elapsed: context.date.timeIntervalSince(started), level: clip.level)
            }
        } else {
            bar(target: app.phase.target) {
                ProgressView().controlSize(.small)
                Text(app.phase.status).fontWeight(.medium)
                Spacer(minLength: 0)
            }
        }
    }

    func recording(target: Locale?, elapsed: TimeInterval, level: Float) -> some View {
        let seconds = max(0, Int(elapsed))
        let volume = min(1, CGFloat(level) * 6)
        let peaks: [CGFloat] = [5, 12, 7, 17, 11, 21, 8, 15, 6, 10, 4]
        return bar(target: target) {
            HStack(spacing: 3) {
                ForEach(peaks.indices, id: \.self) { i in
                    Capsule().frame(width: 3, height: 3 + volume * peaks[i])
                }
            }.accessibilityHidden(true)
            Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                .font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit().fixedSize()
                .accessibilityLabel(app.phase.run?.mode.title ?? "音声入力")
                .accessibilityValue("録音中、\(seconds / 60)分\(seconds % 60)秒")
            Spacer(minLength: 0)
            Button { app.stopRecording() } label: {
                Image(systemName: "checkmark").foregroundStyle(.black)
                    .frame(width: 30, height: 30).background(.white, in: Circle())
            }.help("録音を停止").accessibilityLabel("録音を停止")
        }
    }

    private func bar(target: Locale?, @ViewBuilder content: () -> some View) -> some View {
        let composing = app.phase.run?.mode == .compose
        let size = Self.size(for: target, composing: composing)
        return VStack(spacing: 7) {
            if target != nil || composing {
                HStack(spacing: 8) {
                    if let target {
                        Label("翻訳先", systemImage: "globe").foregroundStyle(.white.opacity(0.76))
                        Text(LanguagePicker.name(target.identifier)).fontWeight(.semibold)
                    } else {
                        Label("AI 作文", systemImage: "pencil")
                        Text(app.phase.run?.imageTarget == nil ? "画像なし" : "確認できた会話画像を Databricks に送信")
                    }
                }
                .font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, 13).frame(height: 35)
                .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                Button { app.cancel() } label: {
                    Image(systemName: "xmark").frame(width: 30, height: 30)
                        .background(.white.opacity(0.16), in: Circle())
                }.help("キャンセル").accessibilityLabel("キャンセル")
                    .disabled(!app.phase.canCancel)
                Spacer(minLength: 0)
                content()
            }
            .font(.system(size: 13, weight: .semibold)).buttonStyle(.plain)
            .padding(.horizontal, 7).frame(width: 216, height: 44)
            .background(.black.opacity(0.94), in: Capsule())
        }
        .foregroundStyle(.white).colorScheme(.dark)
        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
        .frame(width: size.width, height: size.height)
    }
}
