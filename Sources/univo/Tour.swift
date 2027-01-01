import SwiftUI

enum TourStep: Int, CaseIterable {
    case welcome, access, keys, message, list, translation, done

    var mode: Mode? {
        switch self {
        case .message, .list: .dictate
        case .translation: .translate
        default: nil
        }
    }

    var title: String {
        switch self {
        case .welcome: "univo へようこそ"
        case .access: "声を入力する準備"
        case .keys: "キーを押してみましょう"
        case .message: "言い直しても、大丈夫。"
        case .list: "話した内容をリストに"
        case .translation: "話した言葉を翻訳"
        case .done: "使い方をおさらい"
        }
    }

    func sample(language: String) -> String {
        if language.hasPrefix("en") {
            return switch self {
            case .message: "Um, can we meet tomorrow at three, sorry, at four?"
            case .list: "I need three things. A notebook, a charger, and, um, a water bottle."
            case .translation: "Are you free next Tuesday, sorry, Wednesday afternoon?"
            default: ""
            }
        }
        if !language.hasPrefix("ja") {
            return switch self {
            case .message: "選択した言語で、打ち合わせの時刻を3時から4時に言い直してみてください。"
            case .list: "選択した言語で、買い物リストを3つ読み上げてください。"
            case .translation: "選択した言語で、来週水曜日の予定を聞いてみてください。"
            default: ""
            }
        }
        return switch self {
        case .message: "えっと、明日の打ち合わせ、3時から、いや、4時からにしませんか？"
        case .list: "持ち物は3つ。ノート、充電器、それから、えーと、水筒です。"
        case .translation: "来週の火曜、じゃなくて、水曜の午後は空いていますか？"
        default: ""
        }
    }
}

struct BrandMark: View {
    let size: CGFloat
    var body: some View {
        Image(systemName: "waveform")
            .font(.system(size: size * 0.57, weight: .semibold))
            .foregroundStyle(.white).frame(width: size, height: size)
            .background(.black.gradient, in: RoundedRectangle(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }
}

private struct Sky: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        MeshGradient(width: 3, height: 3, points: [
            [0,0], [0.48,0], [1,0],
            [0,0.65], [0.55,0.56], [1,0.38],
            [0,1], [0.46,1], [1,1]
        ], colors: [
            Color(red: 0.78, green: 0.86, blue: 0.95), .white, Color(red: 0.85, green: 0.91, blue: 0.97),
            .white, Color(red: 0.87, green: 0.9, blue: 1), Color(red: 0.77, green: 0.86, blue: 0.94),
            Color(red: 0.85, green: 0.9, blue: 0.94), Color(red: 1, green: 0.9, blue: 0.83), .white
        ])
        .overlay {
            ZStack {
                ForEach(0..<34, id: \.self) { i in
                    Ellipse().stroke(.white.opacity(0.46), lineWidth: 1)
                        .frame(width: 1150, height: 360 + CGFloat(i * 8))
                        .rotationEffect(.degrees(-29 + Double(i) * 0.47))
                        .offset(x: 100, y: 190)
                }
            }.accessibilityHidden(true)
        }.clipped()
        .overlay(scheme == .dark ? Color.black.opacity(0.78) : Color.clear)
    }
}

struct ContinueButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .foregroundStyle(enabled ? Color(nsColor: .textBackgroundColor) : Color.secondary)
            .padding(.horizontal, 23).frame(height: 42)
            .background(Color.primary.opacity(enabled ? 1 : 0.08), in: Capsule())
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct TourView: View {
    @Bindable var app: App
    let step: TourStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if step == .welcome {
                Sky().opacity(0.65)
                welcome
            } else if step == .done {
                Sky()
                recap
            } else {
                HStack(spacing: 0) {
                    instructions
                    ZStack {
                        Sky()
                        illustration
                    }
                    .environment(\.colorScheme, .light)
                }
            }
            VStack(spacing: 0) {
                Text("セットアップ").fontWeight(.semibold).frame(height: 46)
                    .frame(maxWidth: .infinity).background(Color(nsColor: .textBackgroundColor))
                GeometryReader { bar in
                    Rectangle().fill(.primary.opacity(0.06)).overlay(alignment: .leading) {
                        Rectangle().fill(.primary)
                            .frame(width: bar.size.width * CGFloat(step.rawValue + 1) / CGFloat(TourStep.allCases.count))
                    }
                }.frame(height: 3)
                .accessibilityLabel("ステップ \(step.rawValue + 1) / \(TourStep.allCases.count)")
                HStack {
                    if step != .welcome {
                        Button { app.tour = TourStep(rawValue: step.rawValue - 1) } label: {
                            Label("戻る", systemImage: "arrow.left")
                        }
                    }
                    Spacer()
                    if step != .done {
                        Button("ツアーを終了") { app.finishTour() }
                            .padding(.horizontal, 13).padding(.vertical, 7)
                            .background(.white.opacity(0.65), in: Capsule()).environment(\.colorScheme, .light)
                    }
                }.buttonStyle(.plain).padding(.horizontal, 28).padding(.top, 15)
                    .disabled(app.busy || app.loginBusy || app.cliState == .installing)
            }
        }.background(Color(nsColor: .textBackgroundColor))
    }

    private var showsContinue: Bool {
        switch app.provider {
        case .chatGPT: app.configured
        case .databricks:
            app.showingDatabricks && app.databricksRoute == .workspaces && app.cliState == .ready && !app.profiles.isEmpty
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            if !app.showingDatabricks {
                Image(systemName: "waveform").font(.system(size: 40, weight: .bold)).accessibilityHidden(true)
                VStack(spacing: 7) {
                    Text(step.title).font(.system(size: 25, weight: .bold))
                    Text("話した内容を整えて、カーソルの位置に入力します。").foregroundStyle(.secondary)
                }
            }
            LoginView(app: app)
                .padding(.top, 6)
            if !app.message.isEmpty { notice }
            if showsContinue {
                Button { app.tour = .access } label: {
                    Text(app.provider.labels.continueTitle).frame(maxWidth: .infinity)
                }.buttonStyle(ContinueButton()).disabled(app.loginBusy || !app.configured)
            }
            Text(app.privacyNote)
                .font(.callout).foregroundStyle(.secondary).lineSpacing(2).multilineTextAlignment(.center)
        }
        .padding(30).frame(width: 480)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: app.databricksRoute)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.04), radius: 24, y: 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 50)
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 21) {
            Spacer(minLength: 0)
            Text(step.title).font(.system(size: 26, weight: .bold))
            switch step {
            case .access:
                Text("話す言語を選び、マイクの使用を許可します。")
                LanguagePicker(selection: $app.language, languages: app.languages, title: "話す言語")
                Divider()
                PermissionsView(app: app)
                Text("アクセシビリティを許可する前でも、ボタンで練習できます。").foregroundStyle(.secondary)
            case .keys:
                Text("音声入力のキーを押して離すと、右のキーが青くなります。ここでは録音しません。")
                    .font(.system(size: 15)).lineSpacing(5)
                ShortcutPicker(app: app, mode: .dictate)
                if app.modifierState == .needsPermission {
                    Text("キーを試すにはアクセシビリティを許可してください。").foregroundStyle(.secondary)
                    Button("アクセシビリティを許可") { app.allowAccessibility() }
                } else if app.modifierState == .unavailable {
                    Text("キーを検出できません。univo を開き直してください。").foregroundStyle(.orange)
                } else if app.shortcutVerified {
                    Label("キーを確認できました", systemImage: "checkmark.circle.fill").foregroundStyle(.blue)
                } else if app.shortcutStyle == .capsLock {
                    Text("Caps Lock はランプが切り替わるまで押してください。").foregroundStyle(.secondary)
                }
            case .message, .list, .translation:
                if step == .translation {
                    HStack {
                        Text("翻訳先")
                        LanguagePicker(selection: $app.targetLanguage, title: "翻訳先").disabled(app.busy)
                    }
                }
                if let mode = step.mode {
                    HStack { Keycaps(keys: app.shortcutStyle.keys(for: mode), active: app.recording) }
                    Text(app.modifierState == .ready
                         ? "一度押して話し、もう一度押して停止します。下のボタンでも試せます。"
                         : "下のボタンで録音を開始・停止できます。")
                        .font(.system(size: 14)).lineSpacing(4)
                    Text(step.sample(language: app.language)).font(.system(size: 16, weight: .medium)).lineSpacing(6)
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
                    Text("練習でも文字起こしを \(app.provider.labels.service) に送り、\(app.provider.labels.practiceCost)。結果はこの画面だけに表示します。")
                        .font(.callout).foregroundStyle(.secondary).lineSpacing(3)
                }
            default: EmptyView()
            }
            if !app.message.isEmpty { notice }
            Spacer(minLength: 0)
            HStack {
                if let mode = step.mode {
                    Button { app.toggleRecording(mode) } label: {
                        Label(app.recording ? "録音を停止" : "録音して試す", systemImage: app.recording ? "stop.fill" : "mic")
                    }.controlSize(.large).disabled(app.busy && !app.recording)
                }
                Spacer()
                Button((step == .keys && !app.shortcutVerified) || (step.mode != nil && app.practiceText.isEmpty)
                       ? "スキップ" : "続ける") {
                    app.tour = TourStep(rawValue: step.rawValue + 1)
                }.buttonStyle(ContinueButton()).disabled(app.busy)
            }
        }.padding(.top, 105).padding(.bottom, 40).padding(.horizontal, 44).frame(width: 500)
    }

    private var notice: some View {
        ScrollView {
            Text(app.message).foregroundStyle(.secondary).textSelection(.enabled)
            if app.showUsage { chatGPTUsageLink }
        }.frame(maxHeight: app.showUsage ? 70 : 46)
    }

    @ViewBuilder private var illustration: some View {
        if step == .keys {
            VStack(spacing: 12) {
                ForEach([7, 6, 5], id: \.self) { count in
                    HStack(spacing: 8) {
                        ForEach(0..<count, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 8).stroke(.black.opacity(0.12)).frame(height: 40)
                        }
                    }
                }
                HStack(spacing: 6) { Keycaps(keys: app.shortcutStyle.keys(for: .dictate), active: app.shortcutVerified) }
                    .scaleEffect(1.24).padding(.vertical, 8)
            }.padding(18).frame(width: 362)
            .background(.white, in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.09), radius: 20, y: 9)
            .accessibilityElement(children: .combine)
        } else if step == .access {
            VStack(spacing: 20) {
                Image(systemName: "mic.fill").font(.system(size: 44))
                    .frame(width: 108, height: 108).background(.white, in: Circle())
                Text(LanguagePicker.name(app.language)).font(.headline)
                Text(app.microphone ? "マイクを使用できます" : "マイクの許可が必要です").foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                Label(step == .list ? "メモ" : step == .translation ? "翻訳" : "メッセージ",
                      systemImage: step == .list ? "list.bullet" : step == .translation ? "globe" : "bubble.left")
                    .font(.headline)
                Divider()
                if step == .message {
                    Text("明日の打ち合わせ、何時にしましょうか？")
                        .padding(12).background(.black.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
                }
                ScrollView {
                    if app.busy {
                        Label(app.phase.status, systemImage: "waveform").foregroundStyle(.blue)
                    } else {
                        Text(app.practiceText.isEmpty ? "ここに練習の結果が表示されます" : app.practiceText)
                            .textSelection(.enabled).lineSpacing(4).foregroundStyle(app.practiceText.isEmpty ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(13).frame(height: 136)
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(app.recording ? Color.blue : .black.opacity(0.14)))
            }.padding(22).frame(width: 358)
                .background(.white, in: RoundedRectangle(cornerRadius: 20))
                .shadow(color: .black.opacity(0.12), radius: 24, y: 12)
        }
    }

    private var recap: some View {
        VStack(spacing: 28) {
            Text(step.title).font(.system(size: 29, weight: .bold))
            VStack(spacing: 20) {
                ForEach(Mode.allCases, id: \.self) { mode in
                    HStack {
                        Text(mode.title).font(.headline)
                        Spacer()
                        ShortcutPicker(app: app, mode: mode)
                    }
                    if mode == .dictate { Divider() }
                }
            }.padding(26).frame(width: 486)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 19))
            if !app.message.isEmpty { notice }
            if !app.microphone {
                Text("設定でマイクを許可すると、音声入力と翻訳を使えます。")
            } else if app.modifierState != .ready {
                Text("メニューバーから録音できます。ショートカットを使うには設定でアクセス許可を確認してください。")
            } else {
                Text("入力欄を選び、ショートカットで話し始めましょう。")
            }
            Button("完了") { app.finishTour() }.buttonStyle(ContinueButton())
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 42)
    }
}
