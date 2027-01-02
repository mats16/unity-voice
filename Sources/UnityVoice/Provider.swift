import AppKit
import VoiceCore

extension App {
    enum Provider: String, CaseIterable {
        case chatGPT, databricks

        struct Labels {
            let name: String
            let service: String
            let connectionPrompt: String
            let practiceCost: String
            let continueTitle: String
        }

        var labels: Labels {
            switch self {
            case .chatGPT:
                Labels(name: "ChatGPT", service: "OpenAI", connectionPrompt: "ChatGPT にログインしてください。",
                       practiceCost: "ChatGPT の利用枠を使います", continueTitle: "続ける")
            case .databricks:
                Labels(name: "Databricks", service: "Unity Gateway", connectionPrompt: "Databricks の接続先を選択してください。",
                       practiceCost: "推論料金がかかります", continueTitle: "このプロファイルで続ける")
            }
        }

        var signInTitle: String {
            if self == .chatGPT && ChatGPTSession.needsConsent { return "ChatGPT プランの利用を許可" }
            return "Continue with " + labels.name
        }
    }

    func configuredProvider(for mode: Mode) -> (any ModelProvider)? {
        if cliState == .ready && databricksRoute == .newWorkspace { return nil }
        switch provider {
        case .databricks:
            guard cliState == .ready, let selectedWorkspace else { return nil }
            var service: DatabricksProvider
            if mode == .compose && !customDatabricks {
                service = .recommendedComposition(workspace: selectedWorkspace)
            } else {
                service = DatabricksProvider(workspace: selectedWorkspace,
                                             model: customDatabricks ? databricksModel.trimmingCharacters(in: .whitespacesAndNewlines)
                                                                      : DatabricksProvider.recommendedModel,
                                             effort: customDatabricks ? databricksEffort : DatabricksProvider.recommendedEffort)
            }
            service.allowServiceImprovement = allowServiceImprovement
            return service
        case .chatGPT:
            guard let chatGPT else { return nil }
            let defaults = ChatGPTProvider.defaults(for: chatGPT)
            return ChatGPTProvider(session: chatGPT, model: customChatGPT ? chatGPTModel : defaults.model,
                                   effort: customChatGPT ? chatGPTEffort : defaults.effort)
        }
    }
}

extension App.Provider {
    var logo: NSImage? {
        let bundle: Bundle?
        if Bundle.main.bundleURL.pathExtension == "app" {
            bundle = Bundle.main.url(forResource: "UnityVoice_UnityVoice", withExtension: "bundle").flatMap(Bundle.init(url:))
        } else {
            bundle = .module
        }
        guard let url = bundle?.url(forResource: rawValue.lowercased(), withExtension: "svg") else { return nil }
        return NSImage(contentsOf: url)
    }
}
