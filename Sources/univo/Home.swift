import SwiftUI

struct HomeView: View {
    let app: App

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(spacing: 0) {
                ForEach(Mode.allCases, id: \.self) { mode in
                    if mode == .translate { Divider() }
                    Button { app.openSettings() } label: {
                        HStack(spacing: 14) {
                            Image(systemName: mode == .dictate ? "waveform" : "translate")
                                .font(.system(size: 20)).frame(width: 40, height: 40)
                                .background((mode == .dictate ? Color.blue : Color.teal).opacity(0.11), in: Circle())
                            VStack(alignment: .leading, spacing: 5) {
                                Text(mode.title).font(.system(size: 15, weight: .semibold))
                                Text(mode == .dictate ? "話した内容を読みやすい文章に整えます。" :
                                        LanguagePicker.name(app.targetLanguage) + " に翻訳します。")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Keycaps(keys: app.shortcutStyle.keys(for: mode))
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }.padding(.vertical, 18).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: 28).fill(LinearGradient(colors: [.blue.opacity(0.12), .purple.opacity(0.06), .teal.opacity(0.11)],
                                                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            if !app.configured || !app.microphone || app.modifierState != .ready {
                Button {
                    app.pane = app.configured ? .general : .account
                } label: {
                    Label(!app.configured ? "アカウントで接続先を選択する" :
                           !app.microphone ? "設定でマイクを許可する" : "ショートカットの設定を確認する",
                          systemImage: "exclamationmark.circle")
                }.buttonStyle(.link)
            } else {
                Label("入力欄を選び、キーを一度押して話します。もう一度押すと入力できます。", systemImage: "keyboard")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                shortcut(.dictionary, "book.closed", "辞書", app.dictionary.isEmpty ? "よく使う名前や用語を登録" : "\(app.dictionary.count) 件の登録")
                shortcut(.general, "text.viewfinder", "ディープコンテキスト",
                         !app.deepContext ? "オフ" : app.screenAllowed && app.trusted ? "オン" : "アクセス許可が必要です")
            }
            HStack {
                Text("直前の結果").font(.system(size: 17, weight: .bold))
                Spacer()
                Button("履歴を開く") { app.showResult() }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            if let item = app.history.first {
                HStack {
                    Text(item.text).lineLimit(2).lineSpacing(4)
                    Spacer()
                    Button("コピー", systemImage: "doc.on.doc") { app.copyLatest() }
                }
            } else {
                Text("音声入力や翻訳をすると、ここから結果をコピーできます。").foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 2)
    }

    private func shortcut(_ pane: App.Pane, _ icon: String, _ title: String, _ detail: String) -> some View {
        Button {
            app.pane = pane
            app.message = ""
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon).font(.title2)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail).foregroundStyle(.secondary)
            }.padding(17).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }
}

struct ContextSetting: View {
    @Bindable var app: App

    var body: some View {
        SettingRow("ディープコンテキスト", "録音開始時に入力先のウィンドウを1回読み取り、候補語を \(app.provider.labels.service) に送ります。話していない人名や機密情報が含まれることがあります。画像はこの Mac で処理し、保存しません。") {
            Toggle("ディープコンテキスト", isOn: $app.deepContext)
                .labelsHidden().toggleStyle(.switch).disabled(app.busy)
                .onChange(of: app.deepContext) { _, enabled in
                    if enabled { app.screenAllowed = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() }
                }
        }
        if app.deepContext && !app.trusted {
            Text("入力先を確認するには、下の「アクセシビリティ」を許可してください。").foregroundStyle(.secondary)
        }
        if app.deepContext && !app.screenAllowed {
            SettingRow("画面収録の許可が必要です", "システム設定で univo を許可し、必要に応じて開き直してください。許可するまでは通常の入力を使います。") {
                Button("システム設定を開く") { app.openPrivacy("ScreenCapture") }
            }
        }
    }
}

struct HistoryView: View {
    @Bindable var app: App
    private let filter = State<Mode?>(initialValue: nil)

    var body: some View {
        SettingRow("履歴を保持", "この Mac のメモリにのみ保持し、univo の終了時に消去します。") {
            ChoiceMenu(title: "履歴を保持", selection: $app.keepHistory,
                       options: [(false, "直前の1件"), (true, "直近20件")], width: 152)
        }.padding(16).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        HistoryTabs(selection: filter.projectedValue)
            .onChange(of: app.history.first?.id) { filter.wrappedValue = nil }
        let items = app.history.filter { filter.wrappedValue == nil || filter.wrappedValue == $0.mode }
        if items.isEmpty {
            ContentUnavailableView("履歴はありません", systemImage: "clock.arrow.circlepath",
                                   description: Text("音声入力や翻訳の結果をここからコピーできます。")).frame(height: 260)
        } else {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    HistoryRow(app: app, item: item)
                    if item.id != items.last?.id { Divider() }
                }
            }.padding(.horizontal, 16).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
        }
    }
}

private struct HistoryTabs: View {
    @Binding var selection: Mode?
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Int?
    private let hovered = State<Int?>(initialValue: nil)
    private let modes: [Mode?] = [nil] + Mode.allCases.map(Optional.some)

    var body: some View {
        HStack(spacing: 2) {
            ForEach(modes.indices, id: \.self) { index in
                let mode = modes[index]
                let selected = mode == selection
                Button { selection = mode } label: {
                    Text(mode?.title ?? "すべて")
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected || hovered.wrappedValue == index ? .primary : .secondary)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background {
                            if selected {
                                Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.16) : .white)
                                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).focused($focused, equals: index)
                .onHover { hovered.wrappedValue = $0 ? index : nil }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4).background(.primary.opacity(0.055), in: Capsule())
        .accessibilityElement(children: .contain).accessibilityLabel("履歴の種類")
        .onMoveCommand { direction in
            guard direction == .left || direction == .right, let focused else { return }
            let next = focused + (direction == .left ? -1 : 1)
            if modes.indices.contains(next) {
                self.focused = next
                selection = modes[next]
            }
        }
    }
}

private struct HistoryRow: View {
    let app: App
    let item: HistoryItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(item.date, style: .time).monospacedDigit().foregroundStyle(.secondary)
                Text(item.title).fontWeight(.medium)
                Spacer()
                Button("コピー", systemImage: "doc.on.doc") { app.copyText(item.text) }
                Menu("その他", systemImage: "ellipsis") {
                    if item.text != item.raw {
                        Button("原文をコピー") { app.copyText(item.raw) }
                    }
                    Button("削除", role: .destructive) { app.history.removeAll { $0.id == item.id } }
                }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            Text(item.text).font(.system(size: 15)).textSelection(.enabled).lineSpacing(4)
            if item.text != item.raw {
                DisclosureGroup("文字起こし") {
                    Text(item.raw).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.foregroundStyle(.secondary)
            }
        }.padding(.vertical, 15)
    }
}
