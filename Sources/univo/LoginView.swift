import SwiftUI
import VoiceCore

@MainActor var chatGPTUsageLink: some View {
    Link("ChatGPT の利用状況を管理", destination: URL(string: "https://chatgpt.com/settings/usage")!)
}

private struct ProviderButton: ButtonStyle {
    let provider: App.Provider
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let ink = Color(red: 0.12, green: 0.11, blue: 0.11)
        let shape = Capsule(style: .circular)
        HStack(spacing: 14) {
            if let logo = provider.logo {
                Image(nsImage: logo).renderingMode(.original)
                    .resizable().scaledToFit().frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }
            configuration.label.font(.system(size: 16, weight: .semibold))
        }
        .frame(minWidth: 232, alignment: .leading)
        .frame(maxWidth: .infinity, minHeight: 48)
        .foregroundStyle(ink)
        .background(.white, in: shape)
        .overlay(shape.strokeBorder(ink.opacity(0.13)))
        .contentShape(shape)
        .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

struct LoginView: View {
    @Bindable var app: App
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var urlFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if app.showingDatabricks {
                databricksPage.transition(.opacity)
            } else if app.waitingForBrowser || (app.provider == .chatGPT && app.loginBusy) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(app.waitingForBrowser ? "ブラウザでログインを完了してください。" : "ChatGPT のログイン状態を確認中…")
                    Spacer()
                    if app.waitingForBrowser { Button("キャンセル") { app.cancelSignIn() } }
                }
            } else if app.provider == .chatGPT, let session = app.chatGPT {
                HStack {
                    Label(session.email ?? "ChatGPT にログイン済み", systemImage: "checkmark.circle.fill").lineLimit(1)
                    Spacer()
                    Button("ログアウト") { app.signOut() }
                }
                Text("ChatGPT プランを使用中です。").foregroundStyle(.secondary)
                if let client = ChatGPTSession.currentClient {
                    Text("登録 ID 末尾: \(client.suffix(8))").font(.caption).foregroundStyle(.secondary)
                }
                chatGPTUsageLink
                switchProviderButtons
            } else {
                providerButtons.disabled(app.loginBusy).transition(.opacity)
            }
            if !app.loginBusy && app.cliState != .installing &&
                (!app.showingDatabricks || (app.tour == nil && app.databricksRoute == .account)) {
                if app.provider == .databricks, app.databricksRoute == .account, let session = app.chatGPT {
                    Divider()
                    HStack {
                        Label(session.email ?? "ChatGPT", systemImage: "person.crop.circle")
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        switchProviderButtons
                        Button("ChatGPT からログアウト") { app.signOut() }
                    }
                } else if app.chatGPTNeedsLogout || (app.provider != .chatGPT && app.chatGPT != nil) {
                    Button("ChatGPT からログアウト") { app.signOut() }.buttonStyle(.link)
                } else if app.chatGPT == nil && !app.chatGPTClients.isEmpty {
                    Menu {
                        ForEach(app.chatGPTClients, id: \.self) { client in
                            Button("ChatGPT · \(client.suffix(8))") {
                                if client == ChatGPTSession.currentClient { app.selectProvider(.chatGPT) }
                                else { app.signIn(clientID: client) }
                            }
                        }
                        Button("新しいアカウントを追加") { app.signIn(clientID: nil) }
                    } label: {
                        Label("別の ChatGPT アカウントでログイン", systemImage: "person.crop.circle.badge.plus")
                    }.menuStyle(.button).buttonStyle(.plain).foregroundStyle(.secondary)
                     .frame(maxWidth: .infinity, alignment: app.tour == nil ? .leading : .center)
                }
            }
        }.disabled(app.busy)
        .onAppear { app.showSelectedWorkspaceFirst() }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: app.databricksRoute)
    }

    private var switchProviderButtons: some View {
        ForEach(App.Provider.allCases.filter { $0 != app.provider }, id: \.self) { provider in
            Button("\(provider.labels.name) に切り替える") { app.selectProvider(provider) }.buttonStyle(.link)
        }
    }

    private var providerButtons: some View {
        VStack(spacing: 15) {
            ForEach(App.Provider.allCases, id: \.self) { provider in
                Button(provider.signInTitle) { app.selectProvider(provider) }
                    .buttonStyle(ProviderButton(provider: provider))
            }
            Text("ChatGPT ではプランの利用枠またはクレジットを使います。")
                .font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: 390).frame(maxWidth: .infinity, alignment: app.tour == nil ? .leading : .center)
    }

    private var databricksPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack {
                HStack(spacing: 9) {
                    if let logo = App.Provider.databricks.logo {
                        Image(nsImage: logo).resizable().scaledToFit().frame(width: 26, height: 26).accessibilityHidden(true)
                    }
                    Text("Databricks").font(.system(size: 21, weight: .bold))
                }.accessibilityAddTraits(.isHeader)
                HStack {
                    Button { app.leaveDatabricksRoute() } label: {
                        Image(systemName: "chevron.left").frame(width: 32, height: 32)
                            .background(.primary.opacity(0.055), in: Circle())
                    }.help("戻る").accessibilityLabel("戻る")
                    Spacer()
                    if app.cliState == .ready && (app.databricksRoute == .workspaces || app.databricksRoute == .account) {
                        Button { Task { await app.refreshWorkspaces() } } label: {
                            Image(systemName: "arrow.clockwise").frame(width: 32, height: 32)
                                .background(.primary.opacity(0.055), in: Circle())
                        }.help("プロファイルを再読み込み").accessibilityLabel("プロファイルを再読み込み")
                    }
                }.buttonStyle(.plain).disabled(app.loginBusy || app.cliState == .installing)
            }
            if let attempt = app.databricksAttempt {
                workspaceCard(attempt.workspace) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(attempt.method == .profile ? "ログインを確認中…" : "ブラウザでログインを完了してください")
                    }
                }
                Button("キャンセル") { app.cancelSignIn() }.frame(maxWidth: .infinity)
            } else {
                databricksControls.disabled(app.loginBusy)
            }
        }
    }

    @ViewBuilder private var databricksControls: some View {
        switch app.cliState {
        case .missing:
            Text("ログインに必要なツールをこの Mac にインストールします。")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            Button { app.confirmInstallation() } label: {
                Text("Databricks CLI をインストール…").frame(maxWidth: .infinity)
            }.buttonStyle(ContinueButton())
            Button("CLI を再確認") { Task { await app.refreshWorkspaces() } }
                .buttonStyle(.plain).frame(maxWidth: .infinity)
        case .checking:
            loading("Databricks CLI を確認中…")
        case .installing:
            loading("Databricks CLI をインストール中…")
        case .ready:
            readyContent
        }
    }

    @ViewBuilder private var readyContent: some View {
        if app.loginBusy {
            loading("プロファイルを読み込み中…")
        } else if app.databricksRoute == .newWorkspace {
            urlEntry
        } else if case .failed(let workspace) = app.databricksRoute {
            workspaceCard(workspace) {
                Label {
                    Text("ログインを確認できませんでした")
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                }
            }
            HStack {
                Button("もう一度試す") { app.signIn(to: workspace, via: .profile) }
                if app.canOpenBrowser(for: workspace) {
                    Button("ブラウザで再ログイン", systemImage: "safari") { app.signIn(to: workspace, via: .browser) }
                }
            }.controlSize(.large)
        } else if app.databricksRoute == .account, let workspace = app.selectedWorkspace {
            workspaceCard(workspace) {
                if let user = app.databricksUserName {
                    Label {
                        Text(user)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }.accessibilityLabel("ログイン済み、\(user)")
                } else {
                    Label("使用中のプロファイル", systemImage: "person.crop.circle")
                }
            }
            HStack {
                Button("プロファイルを変更", systemImage: "arrow.left.arrow.right") {
                    app.databricksRoute = .workspaces
                    app.message = ""
                }
                if app.databricksUserName == nil {
                    Button("ログインを確認", systemImage: "person.crop.circle.badge.checkmark") {
                        app.signIn(to: workspace, via: .profile)
                    }
                } else if app.canOpenBrowser(for: workspace) {
                    Button("再ログイン", systemImage: "safari") { app.signIn(to: workspace, via: .browser) }
                }
            }.controlSize(.large)
        } else {
            workspaceList
        }
    }

    private func workspaceCard(_ workspace: Workspace, @ViewBuilder status: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            status().font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
            Text(workspace.name).font(.title3.bold()).lineLimit(2).truncationMode(.middle)
            Text(workspace.host).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var urlEntry: some View {
        let empty = app.workspaceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Text("ワークスペース URL").font(.headline)
        TextField("ワークスペース URL", text: $app.workspaceURL, prompt: Text("https://…cloud.databricks.com"))
            .textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 42)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(urlFocused ? 0.55 : 0.16)))
            .autocorrectionDisabled()
            .focused($urlFocused)
            .onAppear { urlFocused = true }
            .onSubmit { if !empty { app.signInWithURL() } }
        Text("プロファイル名は「\(Workspace.newProfileName)」です。認証はブラウザで行います。").font(.callout).foregroundStyle(.secondary)
        Button { app.signInWithURL() } label: {
            Label("ブラウザでログイン", systemImage: "safari").frame(maxWidth: .infinity)
        }
        .buttonStyle(ContinueButton())
        .disabled(empty)
    }

    @ViewBuilder private var workspaceList: some View {
        if !app.profiles.isEmpty {
            HStack {
                Text("プロファイルを選んでログイン").font(.headline)
                Spacer()
                Text("\(app.profiles.count) 件").foregroundStyle(.secondary).font(.callout)
            }
            ViewThatFits(in: .vertical) {
                workspaceRows
                ScrollView { workspaceRows }
            }
            .frame(maxHeight: app.tour == nil ? 226 : 172)
            .background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.10)))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else {
            Text("この Mac に利用できるプロファイルがありません。")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        Button { app.showWorkspaceURL() } label: {
            Label("ワークスペース URL でログイン", systemImage: "link")
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).font(.callout.weight(.semibold))
        .background(.primary.opacity(0.055), in: Capsule())
    }

    private var workspaceRows: some View {
        let profiles = app.profiles
        let active = app.provider == .databricks ? app.selectedWorkspace : nil
        return VStack(spacing: 2) {
            ForEach(Array(profiles.enumerated()), id: \.offset) { _, profile in
                WorkspaceRow(profile: profile, selected: profile == active,
                             ambiguous: !profile.matches(profiles)) { app.signIn(to: profile, via: .profile) }
            }
        }.padding(4)
    }

    private func loading(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .accessibilityElement(children: .combine)
    }
}

private struct WorkspaceRow: View {
    let profile: Workspace
    let selected: Bool
    let ambiguous: Bool
    let choose: () -> Void
    private let hovering = State(initialValue: false)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        Button(action: choose) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(profile.host).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if ambiguous {
                        Text("同じ名前のプロファイルが複数あるため選択できません").font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                if selected { Text("使用中").font(.caption).foregroundStyle(.secondary).fixedSize() }
                if !ambiguous {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.primary.opacity(0.06) : hovering.wrappedValue && !ambiguous ? Color.primary.opacity(0.05) : .clear,
                        in: shape)
            .overlay(shape.strokeBorder(selected ? Color.primary.opacity(0.26) : .clear))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(ambiguous)
        .onHover { hovering.wrappedValue = $0 }
        .help("\(profile.name)\n\(profile.host)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
