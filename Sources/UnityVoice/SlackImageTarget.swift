import VoiceCore

struct SlackImageTarget: Codable, Equatable {
    let workspace: Workspace
    let model: String

    init?(_ provider: (any ModelProvider)?) {
        guard let provider = provider as? DatabricksProvider, let workspace = provider.imageWorkspace,
              !provider.model.isEmpty else { return nil }
        self.workspace = workspace
        model = provider.model
    }
}

extension App {
    var imageTarget: SlackImageTarget? { SlackImageTarget(configuredProvider(for: .compose)) }

    var sendSlackImages: Bool {
        get { imageConsent != nil && imageConsent == imageTarget }
        set { imageConsent = newValue ? imageTarget : nil }
    }

    var approvedImageTarget: SlackImageTarget? {
        guard let imageConsent, imageConsent == imageTarget, screenAllowed else { return nil }
        return imageConsent
    }

    func imageProvider(for run: RecordingRun) -> DatabricksProvider? {
        guard let target = run.imageTarget, target == approvedImageTarget,
              run.mode == .compose, run.requiresThread, target == SlackImageTarget(run.provider),
              case .conversation = run.area, run.areaIsCurrent else { return nil }
        return run.provider as? DatabricksProvider
    }
}
