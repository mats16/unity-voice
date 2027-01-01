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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if app.waitingForBrowser || (app.provider == .chatGPT && app.loginBusy) {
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
            } else if app.provider == .databricks && (app.showWorkspace || app.configured || app.cliState == .installing) {
                Text("Databricks").font(.headline)
                databricksControls.disabled(app.loginBusy)
                Group {
                    if app.configured { switchProviderButtons }
                    else {
                        Button("ログイン方法に戻る") { app.showWorkspace = false; app.message = "" }
                            .buttonStyle(.link)
                    }
                }.disabled(app.loginBusy || app.cliState == .installing)
            } else {
                providerButtons.disabled(app.loginBusy)
            }
            if !app.loginBusy && app.cliState != .installing {
                if app.chatGPTNeedsLogout || (app.provider != .chatGPT && app.chatGPT != nil) {
                    Button("ChatGPT からログアウト") { app.signOut() }.buttonStyle(.link)
                } else if app.chatGPT == nil && !app.chatGPTClients.isEmpty {
                    Menu("別の ChatGPT アカウントでログイン") {
                        ForEach(app.chatGPTClients, id: \.self) { client in
                            Button("ChatGPT · \(client.suffix(8))") {
                                if client == ChatGPTSession.currentClient { app.selectProvider(.chatGPT) }
                                else { app.signIn(clientID: client) }
                            }
                        }
                        Button("新しいアカウントを追加") { app.signIn(clientID: nil) }
                    }.fixedSize()
                }
            }
        }.disabled(app.busy)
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

    @ViewBuilder private var databricksControls: some View {
        switch app.cliState {
        case .missing:
            Text("Databricks を使うには CLI が必要です。")
            HStack {
                Button("インストール…") { app.confirmInstallation() }.buttonStyle(.borderedProminent)
                Button("CLI を再確認") { Task { await app.refreshWorkspaces() } }
            }
        case .installing:
            HStack {
                ProgressView().controlSize(.small)
                Text("Databricks CLI をインストール中…")
            }
        case .ready:
            loginControls
        }
    }

    @ViewBuilder private var loginControls: some View {
        if app.addingWorkspace {
            TextField("ワークスペース URL", text: $app.workspaceURL,
                      prompt: Text("https://…cloud.databricks.com"))
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .autocorrectionDisabled()
            Text("ブラウザで認証し、新しいプロファイルを保存します。").font(.caption).foregroundStyle(.secondary)
            Button { Task { await app.logInToDatabricks() } } label: {
                Text(app.loginBusy ? "認証中…" : "Databricks にログイン").frame(maxWidth: .infinity)
            }
            .buttonStyle(ContinueButton())
            .disabled(app.workspaceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } else {
            HStack {
                Picker("プロファイル", selection: $app.selectedWorkspace) {
                    Text(app.profiles.isEmpty ? "プロファイルがありません" : "プロファイルを選択").tag(nil as Workspace?)
                    ForEach(app.profiles, id: \.name) { profile in
                        Text(profile.name).tag(Optional(profile))
                    }
                }.labelsHidden().lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
                Button { Task { await app.refreshWorkspaces() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("プロファイルを再読み込み")
                Button(app.loginBusy ? "認証中…" : "再ログイン") { Task { await app.logInToDatabricks() } }
                    .disabled(app.selectedWorkspace == nil)
            }
            if let selected = app.selectedWorkspace {
                Text(selected.host).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
            }
        }
        Button(app.addingWorkspace ? "既存のプロファイルを使う" : "ワークスペース URL でログイン") {
            app.showWorkspace = true
            app.addingWorkspace.toggle()
            app.message = ""
        }.buttonStyle(.link)
    }

}
