import Foundation
import Testing
@testable import VoiceCore

@Test func responseMustBeComplete() throws {
    let reply = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":" 明日です。 "}]}]}"#
    #expect(try FormattingResult(responsesData: Data(reply.utf8)).text == "明日です。")
    for invalid in [reply.replacing("completed", with: "incomplete"), reply.replacing("明日です。", with: ""), reply.replacing("output_text", with: "refusal"), "{}"] {
        #expect(throws: (any Error).self) { try FormattingResult(responsesData: Data(invalid.utf8)) }
    }
}

@Test func usageKeepsReasoningSeparateFromVisibleOutput() async throws {
    let reply = """
    {"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"明日。"}]}],
     "model":"demo","reasoning":{"effort":"medium"},
     "usage":{"input_tokens":10,"output_tokens":3,"total_tokens":20,
              "input_tokens_details":{"cached_tokens":2,"cache_write_tokens":1},
              "output_tokens_details":{"reasoning_tokens":7}}}
    """
    let stream = AsyncThrowingStream<String, any Error> { continuation in
        continuation.yield(#"data: {"type":"response.completed","response":\#(reply.replacing("\n", with: ""))}"#)
        continuation.finish()
    }
    let streamed = try await ChatGPTSession.parseStream(stream)
    for result in [try FormattingResult(responsesData: Data(reply.utf8)), streamed] {
        #expect(result.text == "明日。")
        #expect(result.model == "demo")
        #expect(result.effort == "medium")
        #expect(result.inputTokens == 10)
        #expect(result.outputTokens == 3)
        #expect(result.totalTokens == 20)
        #expect(result.reasoningTokens == 7)
        #expect(result.cachedTokens == 2)
        #expect(result.cacheWriteTokens == 1)
    }
}
