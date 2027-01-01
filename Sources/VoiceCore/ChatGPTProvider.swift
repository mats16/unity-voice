import Foundation

public struct ChatGPTProvider: ModelProvider {
    private let session: ChatGPTSession
    public let model: String

    public init(session: ChatGPTSession, model: String) {
        self.session = session
        self.model = model
    }

    func requestBody(for input: FormattingInput) throws -> Data {
        guard session.models.contains(where: { $0.slug == model }) else {
            throw VoiceError("ChatGPT のモデルを選び直してください。")
        }
        return try JSONSerialization.data(withJSONObject: [
            "model": model,
            "instructions": input.instructions,
            "input": [["role": "user", "content": input.transcript]],
            "store": false,
            "stream": true
        ])
    }

    public func complete(_ input: FormattingInput) async throws -> FormattingResult {
        try await session.respond(requestBody(for: input))
    }
}
