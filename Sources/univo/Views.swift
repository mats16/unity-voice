import SwiftUI
import VoiceCore

struct SettingsView: View {
    @Bindable var app: App

    var body: some View {
        Group {
            if let step = app.tour {
                TourView(app: app, step: step)
            } else {
                HStack(spacing: 0) {
                    sidebar
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        Text(app.pane.rawValue).font(.system(size: 25, weight: .bold))
                            .padding(.top, 40).padding(.bottom, 26)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 24) {
                                switch app.pane {
                                case .general: general
                                case .account:
                                    section("整文・翻訳の接続先", "person.crop.circle") { LoginView(app: app) }
                                    privacy
                                case .advanced: advanced
                                case .result: result
                                }
                            }.padding(.horizontal, 2).padding(.bottom, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !app.message.isEmpty {
                            Divider()
                            Text(app.message).textSelection(.enabled).padding(.vertical, 14)
                            if app.showUsage { chatGPTUsageLink.padding(.bottom, 14) }
                        }
                    }
                    .padding(.horizontal, 38)
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
        }
        .frame(width: 940, height: 640)
        .ignoresSafeArea()
        .alert("ChatGPT プランを使用します", isPresented: $app.confirmPlan) {
            Button("確認しました") { UserDefaults.standard.set(true, forKey: "chatGPTPlanConfirmed") }
        } message: {
            Text("練習を含む整文と翻訳に、ChatGPT の利用枠またはクレジットを使います。利用上限は ChatGPT の設定で管理できます。")
        }
        .task(id: app.modifierState) {
            while !Task.isCancelled && app.modifierState == .needsPermission {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled && !app.busy && AXIsProcessTrusted() { app.configureShortcuts() }
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                BrandMark(size: 30)
                Text("univo").font(.system(size: 16, weight: .semibold))
            }.padding(.leading, 10).padding(.bottom, 23)
            ForEach(App.Pane.allCases, id: \.self) { page in
                Button {
                    app.pane = page
                    app.message = ""
                } label: {
                    Label(page.rawValue, systemImage: page.icon)
                        .font(.system(size: 14, weight: app.pane == page ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).frame(height: 38).contentShape(Rectangle())
                        .background(.primary.opacity(app.pane == page ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(app.pane == page ? .isSelected : [])
            }
            Spacer()
            Button { app.startTour() } label: {
                Label("セットアップツアー", systemImage: "play.circle")
            }.buttonStyle(.plain).disabled(app.busy || app.loginBusy)
                .padding(.leading, 10).padding(.bottom, 12)
        }
        .padding(.horizontal, 14).padding(.top, 48).padding(.bottom, 17)
        .frame(width: 202).background(.primary.opacity(0.035))
        .background(Color(nsColor: .textBackgroundColor))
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
                Button("アカウントを開く") { app.pane = .account; app.message = "" }
            }
        }
        section("ショートカット", "keyboard") {
            SettingRow("音声入力", "一度押して話し、もう一度押して入力します。") {
                ShortcutPicker(app: app, mode: .dictate)
            }
            SettingRow("翻訳", "話した内容を翻訳して入力します。") {
                ShortcutPicker(app: app, mode: .translate)
            }
        }
        section("言語", "globe") {
            SettingRow("話す言語", "この Mac で文字起こしに使う言語です。") {
                LanguagePicker(selection: $app.language, languages: app.languages, title: "話す言語")
            }
            SettingRow("翻訳先", "翻訳のショートカットで使います。") {
                LanguagePicker(selection: $app.targetLanguage, title: "翻訳先")
            }
        }
        section("アクセス許可", "hand.raised") { PermissionsView(app: app) }
    }

    @ViewBuilder private var advanced: some View {
        switch app.provider {
        case .chatGPT:
            section("ChatGPT", "slider.horizontal.3") {
                if let session = app.chatGPT {
                    SettingRow("モデル", "ChatGPT プランを使用中です。") {
                        Picker("モデル", selection: $app.chatGPTModel) {
                            ForEach(session.models, id: \.slug) { model in Text(model.display_name).tag(model.slug) }
                        }.labelsHidden().frame(width: 245)
                    }
                    chatGPTUsageLink
                } else {
                    Button("アカウントを開いて ChatGPT にログイン") { app.pane = .account; app.message = "" }
                }
            }.disabled(app.busy || app.loginBusy)
        case .databricks:
            databricksSettings
        }
        privacy
    }

    private var databricksSettings: some View {
        section("Unity Gateway", "slider.horizontal.3") {
            SettingRow("モデル", "音声入力と翻訳の両方に使います。") {
                TextField("system.ai.…", text: $app.databricksModel).textFieldStyle(.roundedBorder).frame(width: 275)
            }
            SettingRow("推論の強さ", "モデルが対応する effort を選んでください。") {
                Picker("推論の強さ", selection: $app.databricksEffort) {
                    Text("指定なし").tag("")
                    ForEach(["none", "minimal", "low", "medium", "high"], id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width: 160)
            }
            Button("推奨設定に戻す") {
                app.databricksModel = DatabricksProvider.recommendedModel
                app.databricksEffort = DatabricksProvider.recommendedEffort
            }
        }.disabled(app.busy)
    }

    private var privacy: some View {
        Text(app.privacyNote)
            .foregroundStyle(.secondary).lineSpacing(4)
    }

    @ViewBuilder private var result: some View {
        if app.latest.isEmpty {
            ContentUnavailableView("まだ結果がありません", systemImage: "waveform",
                                   description: Text("音声入力や翻訳をすると、ここに直前の結果が表示されます。"))
                .frame(height: 380)
        } else {
            section(app.resultTitle, "text.alignleft") {
                Text(app.latest).font(.body).lineSpacing(5).textSelection(.enabled)
                Button("コピー") { app.copyLatest() }.buttonStyle(.borderedProminent)
            }
            if app.raw != app.latest {
                section("文字起こし", "waveform") {
                    Text(app.raw).lineSpacing(4).textSelection(.enabled)
                    Button("原文をコピー") { app.copyText(app.raw) }
                }
            }
            Text("直前の1件だけをアプリ終了まで保持します。").foregroundStyle(.secondary)
        }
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
            Text("キーを検出できません。univo を開き直してください。").foregroundStyle(.orange)
        }
    }
    private var allowed: some View {
        Label("許可済み", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    }
}

struct LanguagePicker: View {
    @Binding var selection: String
    var languages = ["en_US", "en_GB", "ja_JP", "ko_KR", "zh_Hans_CN", "zh_Hant_TW", "fr_FR", "de_DE",
                     "es_ES", "it_IT", "pt_BR", "nl_NL", "th_TH", "vi_VN", "id_ID", "hi_IN", "ar_SA"]
    let title: String

    static func name(_ id: String) -> String { Locale(identifier: "ja").localizedString(forIdentifier: id) ?? id }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(languages, id: \.self) { id in Text(Self.name(id)).tag(id) }
        }.labelsHidden().controlSize(.large).frame(width: 212)
    }
}

struct ShortcutPicker: View {
    let app: App
    let mode: Mode

    private let choosing = State(initialValue: false)

    var body: some View {
        if mode == .dictate {
            Button { choosing.wrappedValue = true } label: { field }
            .buttonStyle(.plain)
            .popover(isPresented: choosing.projectedValue) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ShortcutStyle.allCases, id: \.self) { style in
                        Button {
                            app.setShortcutStyle(style)
                            choosing.wrappedValue = false
                        } label: {
                            HStack {
                                Image(systemName: "checkmark").opacity(style == app.shortcutStyle ? 1 : 0)
                                Text(style.title)
                                Spacer()
                            }.padding(6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(8).frame(width: 160)
            }
            .disabled(app.busy)
            .help("音声入力キーを変更すると、翻訳キーも切り替わります。")
            .accessibilityLabel("音声入力キー " + app.shortcutStyle.title)
        } else {
            field.accessibilityElement(children: .combine)
        }
    }

    private var field: some View {
        HStack(spacing: 5) {
            Keycaps(keys: app.shortcutStyle.keys(for: mode))
            Spacer(minLength: 0)
            if mode == .dictate {
                Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary).padding(.trailing, 6)
            }
        }
        .padding(.horizontal, 6).frame(width: 212, height: 40)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.16)))
        .contentShape(Rectangle())
    }
}

struct Keycaps: View {
    let keys: [String]
    var active = false
    var body: some View {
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

    static func size(for target: Locale?) -> CGSize {
        CGSize(width: 284, height: target == nil ? 56 : 98)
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
                .accessibilityLabel(target == nil ? "音声入力" : "翻訳")
                .accessibilityValue("録音中、\(seconds / 60)分\(seconds % 60)秒")
            Spacer(minLength: 0)
            Button { app.stopRecording() } label: {
                Image(systemName: "checkmark").foregroundStyle(.black)
                    .frame(width: 30, height: 30).background(.white, in: Circle())
            }.help("録音を停止").accessibilityLabel("録音を停止")
        }
    }

    private func bar(target: Locale?, @ViewBuilder content: () -> some View) -> some View {
        let size = Self.size(for: target)
        return VStack(spacing: 7) {
            if let target {
                HStack(spacing: 8) {
                    Label("翻訳先", systemImage: "globe").foregroundStyle(.white.opacity(0.76))
                    Text(LanguagePicker.name(target.identifier)).fontWeight(.semibold)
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
