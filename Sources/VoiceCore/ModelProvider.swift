import Foundation

public protocol ModelProvider: Sendable {
    var model: String { get }
    func complete(_ input: FormattingInput) async throws -> FormattingResult
}

public struct FormattingInput: Sendable, Equatable {
    public let instructions: String
    public let transcript: String
}

public struct FormattingResult: Sendable {
    package typealias Gateway = (requestID: String?, serviceImprovementAllowed: Bool)
    package internal(set) var gateway: Gateway?
    public let text: String
    public let model: String?
    public let effort: String?
    public let outputTokens: Int?
    public let inputTokens: Int?
    public let totalTokens: Int?
    public let reasoningTokens: Int?
    public let cachedTokens: Int?
    public let cacheWriteTokens: Int?

    public init(text: String, model: String? = nil, effort: String? = nil, outputTokens: Int? = nil,
                inputTokens: Int? = nil, totalTokens: Int? = nil, reasoningTokens: Int? = nil,
                cachedTokens: Int? = nil, cacheWriteTokens: Int? = nil) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw VoiceError("整文結果が空か、途中で途切れました。") }
        self.text = text
        self.model = model
        self.effort = effort
        self.outputTokens = outputTokens
        self.inputTokens = inputTokens
        self.totalTokens = totalTokens
        self.reasoningTokens = reasoningTokens
        self.cachedTokens = cachedTokens
        self.cacheWriteTokens = cacheWriteTokens
    }
}
