import Foundation

extension FormattingResult {
    init(responsesData data: Data) throws {
        struct Response: Decodable {
            struct Item: Decodable {
                struct Part: Decodable { let type: String; let text: String? }
                let type: String
                let content: [Part]?
            }
            struct Usage: Decodable {
                struct Input: Decodable { let cached_tokens, cache_write_tokens: Int? }
                struct Output: Decodable { let reasoning_tokens: Int? }
                let input_tokens, output_tokens, total_tokens: Int?
                let input_tokens_details: Input?
                let output_tokens_details: Output?
            }
            struct Reasoning: Decodable { let effort: String? }
            let status: String
            let output: [Item]
            let model: String?
            let usage: Usage?
            let reasoning: Reasoning?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        let parts = response.output.filter { $0.type == "message" }.flatMap { $0.content ?? [] }
        guard response.status == "completed", parts.allSatisfy({ $0.type == "output_text" && $0.text != nil }) else {
            throw VoiceError("整文結果が空か、途中で途切れました。")
        }
        let usage = response.usage
        try self.init(text: parts.compactMap(\.text).joined(), model: response.model, effort: response.reasoning?.effort,
                      outputTokens: usage?.output_tokens, inputTokens: usage?.input_tokens, totalTokens: usage?.total_tokens,
                      reasoningTokens: usage?.output_tokens_details?.reasoning_tokens,
                      cachedTokens: usage?.input_tokens_details?.cached_tokens,
                      cacheWriteTokens: usage?.input_tokens_details?.cache_write_tokens)
    }
}
