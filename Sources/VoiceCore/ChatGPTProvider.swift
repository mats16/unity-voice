import Foundation

public struct ChatGPTProvider: ModelProvider {
    public static let recommendedModel = "gpt-6-luna"
    public static func defaults(for session: ChatGPTSession) -> (model: String, effort: String) {
        if session.models.contains(where: { $0.slug == recommendedModel }) { return (recommendedModel, "medium") }
        return (session.models.first?.slug ?? "", "")
    }

    private let session: ChatGPTSession
    public let model: String
    public let effort: String

    public init(session: ChatGPTSession, model: String, effort: String = "") {
        self.session = session
        self.model = model
        self.effort = effort
    }

    func requestBody(for input: FormattingInput) throws -> Data {
        guard session.models.contains(where: { $0.slug == model }) else {
            throw VoiceError("ChatGPT のモデルを選び直してください。")
        }
        var body: [String: Any] = [
            "model": model,
            "instructions": input.instructions,
            "input": [["role": "user", "content": input.transcript]],
            "store": false,
            "stream": true
        ]
        if !effort.isEmpty { body["reasoning"] = ["effort": effort] }
        return try JSONSerialization.data(withJSONObject: body)
    }

    public func complete(_ input: FormattingInput) async throws -> FormattingResult {
        try await session.respond(requestBody(for: input))
    }
}
