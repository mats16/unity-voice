import SwiftUI

struct HomeView: View {
    let app: App
    private let hovered = State(initialValue: false)

    private func details(for mode: Mode) -> (icon: String, tint: Color, description: String) {
        switch mode {
        case .dictate: ("waveform", .blue, "話した内容を読みやすい文章に整えます。")
        case .translate: ("translate", .teal, LanguagePicker.name(app.targetLanguage) + " に翻訳します。")
        case .compose: ("pencil", .purple, "話した指示から文章を作り、そのまま入力します。")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(spacing: 0) {
                ForEach(Mode.allCases, id: \.self) { mode in
                    if mode != .dictate { Divider() }
                    Button { app.presentPreferences(.general) } label: {
                        let detail = details(for: mode)
                        HStack(spacing: 14) {
                            Image(systemName: detail.icon)
                                .font(.system(size: 20)).frame(width: 40, height: 40)
                                .background(detail.tint.opacity(0.11), in: Circle())
                            VStack(alignment: .leading, spacing: 5) {
                                Text(mode.title).font(.system(size: 15, weight: .semibold))
                                Text(detail.description).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Keycaps(keys: app.shortcutStyle.keys(for: mode))
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }.padding(.vertical, 12).contentShape(Rectangle())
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
                    app.presentPreferences(app.configured ? .general : .account)
                } label: {
                    Label(!app.configured ? "アカウントで接続先を選択する" :
                           !app.microphone ? "設定でマイクを許可する" : "ショートカットの設定を確認する",
                          systemImage: "exclamationmark.circle")
                }.buttonStyle(.link)
            } else {
                Label("入力欄を選び、ショートカットを押してから話します。音声入力キーで録音を止めます。", systemImage: "keyboard")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                shortcut("book.closed", "辞書", app.dictionary.isEmpty ? "よく使う名前や用語を登録" : "\(app.dictionary.count) 件の登録") {
                    app.pane = .dictionary
                    app.message = ""
                }
                shortcut("text.viewfinder", "ディープコンテキスト",
                         !app.deepContext ? "オフ" : app.screenAllowed && app.trusted ? "オン" : "アクセス許可が必要です") {
                    app.presentPreferences(.general)
                }
            }
            HStack {
                Text("直前の結果").font(.system(size: 17, weight: .bold))
                Spacer()
                Button("履歴を開く") {
                    app.pane = .history
                    app.message = ""
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            if let warning = app.history.warning { Text(warning).foregroundStyle(.orange) }
            if let item = app.history.latest {
                HStack {
                    if app.history.recovery?.id == item.id || app.history.unsaved.contains(item.id) { Text("未保存").font(.caption).foregroundStyle(.orange) }
                    Text(item.text).lineLimit(2).lineSpacing(4)
                    Spacer()
                    CopyIcon(visible: hovered.wrappedValue) { app.copyResult(item) }
                }.contentShape(Rectangle()).onHover { hovered.wrappedValue = $0 }
            } else if app.history.retention == .off {
                Text("履歴の保存はオフです。").foregroundStyle(.secondary)
            } else {
                Text("音声入力・翻訳・AI 作文の結果をここからコピーできます。").foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 2)
    }

    private func shortcut(_ icon: String, _ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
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
        SettingRow("ディープコンテキスト", "入力先の画面から候補語だけを抽出し、\(app.provider.labels.service) に送ります。Slack では対象の会話に限定します。候補語に人名や機密情報が含まれることがあります。この設定で画像を送信することはありません。") {
            Toggle("ディープコンテキスト", isOn: $app.deepContext)
                .labelsHidden().toggleStyle(.switch).disabled(app.busy)
                .onChange(of: app.deepContext) { _, enabled in
                    if enabled { app.screenAllowed = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() }
                }
        }
        if let target = app.imageTarget {
            SettingRow("Slack 返信案の画像送信", "Slack のスレッドで AI 作文を開始すると、返信欄の上に見える会話の画像を Databricks に送ります。投稿者名や機密情報も含まれます。音声入力と翻訳では送りません。\n送信先  \(target.workspace.host)\nモデル  \(target.model)") {
                Toggle("Slack 返信案の画像送信", isOn: Binding(get: { app.sendSlackImages }, set: { enabled in
                    app.sendSlackImages = enabled
                    if enabled { app.screenAllowed = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() }
                }))
                .labelsHidden().toggleStyle(.switch).disabled(app.busy)
            }
        }
        if (app.deepContext || app.sendSlackImages) && !app.trusted {
            Text("入力先を確認するには、下の「アクセシビリティ」を許可してください。").foregroundStyle(.secondary)
        }
        if (app.deepContext || app.sendSlackImages) && !app.screenAllowed {
            SettingRow("画面収録の許可が必要です", "システム設定で Univo を許可し、必要に応じて開き直してください。許可するまでは通常の入力を使います。") {
                Button("システム設定を開く") { app.openPrivacy("ScreenCapture") }
            }
        }
    }
}

struct HistoryView: View {
    @Bindable var app: App
    private let filter = State<Mode?>(initialValue: nil)

    private let pending = State<History.Confirmation?>(initialValue: nil)

    var body: some View {
        let history = app.history
        let policy = Binding(get: { history.retention }, set: { value in
            pending.wrappedValue = history.setRetention(value)
        })
        SettingRow("履歴を保持", history.retention == .off
                   ? "音声入力と翻訳の履歴を保存しません。"
                   : "文字起こしと結果をこの Mac に保存します。音声は保存しません。") {
            ChoiceMenu(title: "履歴を保持", selection: policy,
                       options: history.availableRetentions.map { ($0, $0.title) }, width: 152,
                       displayName: history.retention.title).disabled(app.busy)
        }
        .padding(16).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        .alert("履歴の保持期間を変更しますか？", isPresented: Binding(
            get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } }
        ), presenting: pending.wrappedValue) { value in
            Button("削除して変更", role: .destructive) {
                if let updated = history.setRetention(value.policy, confirmed: value) {
                    Task { @MainActor in pending.wrappedValue = updated }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { value in
            if value.unknownStoredRows {
                Text("未保存の結果を今すぐ\(value.ids.count)件削除し、保存済みの履歴は次に開けたときに全件削除します。保存済みの件数は確認できません。この操作は取り消せません。")
            } else {
                Text("「\(value.policy.title)」に変更すると、履歴が\(value.ids.count)件削除されます。この操作は取り消せません。")
            }
        }
        if let warning = history.warning { Text(warning).foregroundStyle(.orange) }
        if let recovery = history.recovery {
            VStack(alignment: .leading, spacing: 6) {
                Text("この結果は保存されません。ウィンドウを閉じる前にコピーしてください。")
                HistoryRow(app: app, item: recovery)
            }.padding(16).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        } else if history.retention == .off {
            ContentUnavailableView("履歴の保存はオフです", systemImage: "clock.badge.xmark")
        }
        if history.retention != .off {
            HistoryTabs(selection: filter.projectedValue)
            let items = history.items.filter { filter.wrappedValue == nil || filter.wrappedValue == $0.mode }
            if items.isEmpty {
                ContentUnavailableView("履歴はありません", systemImage: "clock.arrow.circlepath",
                                       description: Text("音声入力・翻訳・AI 作文の結果をここからコピーできます。")).frame(height: 260)
            } else {
                let calendar = Calendar.current
                let days = Dictionary(grouping: items) { calendar.startOfDay(for: $0.date) }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days.keys.sorted(by: >), id: \.self) { date in
                        Text(calendar.isDateInToday(date) ? "今日" : calendar.isDateInYesterday(date) ? "昨日" :
                             date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "ja_JP"))))
                            .font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 10)
                        let entries = days[date] ?? []
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { item in
                                if item.id != entries.first?.id {
                                    Rectangle().fill(.primary.opacity(0.065)).frame(height: 1)
                                }
                                HistoryRow(app: app, item: item)
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08)))
                        .padding(.bottom, 16)
                    }
                }
            }
        }
    }
}

private struct CopyIcon: View {
    let visible: Bool
    let action: () -> Void
    @FocusState private var focused: Bool
    private let hovered = State(initialValue: false)

    var body: some View {
        Button(action: action) {
            Image(systemName: "doc.on.doc")
                .frame(width: 30, height: 30)
                .background(.primary.opacity(hovered.wrappedValue ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused($focused)
        .onHover { hovered.wrappedValue = $0 }
        .foregroundStyle(visible || focused || hovered.wrappedValue ? Color.primary : .clear)
        .accessibilityLabel("コピー").help("コピー")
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
    private let hovered = State(initialValue: false)
    private let showRaw = State(initialValue: false)
    private let flagSaveFailed = State(initialValue: false)

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(item.date, style: .time)
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).fixedSize().frame(height: 30)
                .help(item.mode.title).accessibilityHint(item.mode.title)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if app.history.unsaved.contains(item.id) { Text("未保存").font(.caption).foregroundStyle(.orange) }
                    Text(item.text).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                    if item.output == nil {
                        let note = item.mode.operation + "に失敗したため、原文を表示しています。"
                        Image(systemName: "info.circle").font(.system(size: 12))
                            .foregroundStyle(.secondary).help(note).accessibilityLabel(note)
                    }
                }
                if showRaw.wrappedValue {
                    Text("原文").font(.caption).foregroundStyle(.secondary)
                    Text(item.raw).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            HStack(spacing: 6) {
                if item.output != nil, app.history.recovery?.id != item.id, !app.history.unsaved.contains(item.id) {
                    let flagged = item.flaggedAt != nil
                    let title = flagged ? "フラグを外す" : "フラグを付ける"
                    Button {
                        do { try app.history.toggleFlag(item.id) }
                        catch { flagSaveFailed.wrappedValue = true }
                    } label: {
                        Image(systemName: flagged ? "flag.fill" : "flag")
                            .foregroundStyle(flagged ? Color.orange : Color.secondary)
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(title).help(title)
                    .alert("フラグを保存できませんでした。", isPresented: flagSaveFailed.projectedValue) {
                        Button("OK", role: .cancel) {}
                    }
                }
                CopyIcon(visible: hovered.wrappedValue || app.history.recovery?.id == item.id) { app.copyResult(item) }
                Menu("その他", systemImage: "ellipsis") {
                    if item.text != item.raw {
                        Button(showRaw.wrappedValue ? "原文を隠す" : "原文を表示") { showRaw.wrappedValue.toggle() }
                    }
                    if item.hasDistinctOriginal {
                        Button("原文をコピー") { app.copyText(item.raw) }
                    }
                    Button("削除", role: .destructive) {
                        if app.history.recovery?.id == item.id { app.history.recovery = nil }
                        else { app.history.delete(item) }
                    }
                }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .contentShape(Rectangle()).onHover { hovered.wrappedValue = $0 }
    }
}
