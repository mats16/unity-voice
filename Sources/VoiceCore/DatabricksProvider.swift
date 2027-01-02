import Foundation

public struct DatabricksProvider: ModelProvider {
    public static let recommendedModel = "system.ai.glm-5-3-flash"
    public static let recommendedEffort = "low"

    private let profile: String
    let expectedHost: String?
    public let model: String
    public let effort: String

    public init(workspace: Workspace, model: String, effort: String) {
        self.profile = workspace.name
        self.expectedHost = workspace.host
        self.model = model
        self.effort = effort
    }

    package init(profile: String, model: String, effort: String) {
        self.profile = profile
        self.expectedHost = nil
        self.model = model
        self.effort = effort
    }

    func requestBody(for input: FormattingInput) throws -> Data {
        let name = model.components(separatedBy: ".")
        guard !profile.isEmpty, name.count == 3, !name.contains("") else {
            throw VoiceError("プロファイルとモデル名を確認してください。")
        }
        var json: [String: Any] = [
            "model": model,
            "input": [["role": "system", "content": input.instructions], ["role": "user", "content": input.transcript]],
            "max_output_tokens": 4096
        ]
        if !effort.isEmpty { json["reasoning"] = ["effort": effort] }
        return try JSONSerialization.data(withJSONObject: json)
    }

    func validateDestination(_ profiles: [Workspace]) throws {
        guard let expectedHost else { return }
        guard Workspace(name: profile, host: expectedHost).matches(profiles) else {
            throw VoiceError("接続先が変更されました。プロファイルを再読み込みして確認してください。")
        }
    }

    public func complete(_ input: FormattingInput) async throws -> FormattingResult {
        let body = try requestBody(for: input)
        let matches = try await Workspace.connections().filter { $0.workspace.name == profile }
        try validateDestination(matches.map(\.workspace))
        guard matches.count == 1, let (workspace, oauth) = matches.first else {
            throw VoiceError("Databricks のプロファイルを選び直してください。")
        }
        let data: Data
        if oauth {
            data = try await DatabricksHTTP.post(workspace: workspace, body: body, token: workspace.accessToken)
        } else {
            data = try await DatabricksCLI.run(["api", "post", "/ai-gateway/mlflow/v1/responses",
                                                "--profile", profile, "--json", "@/dev/stdin"], body: body, host: workspace.host)
        }
        try Task.checkCancellation()
        do { return try FormattingResult(responsesData: data) }
        catch is DecodingError { throw VoiceError("Databricks の応答を読み取れませんでした。") }
    }
}
