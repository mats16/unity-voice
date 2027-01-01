import Foundation
import Testing
import VoiceCore

private struct LocalProvider: ModelProvider {
    let model = "local"

    func complete(_ input: FormattingInput) async throws -> FormattingResult {
        #expect(input.transcript == "明日 <&>")
        #expect(input.instructions.contains("ja_JP"))
        #expect(input.instructions.contains("en_US"))
        return try FormattingResult(text: " Tomorrow. ", model: model)
    }
}

@Test func translationAcceptsAProviderWithoutTheResponsesAPI() async throws {
    let formatter = TranscriptFormatter(target: Locale(identifier: "en_US"))
    let result = try await formatter.format("明日 <&>", using: LocalProvider())
    #expect(result.text == "Tomorrow.")
    #expect(result.model == "local")
    #expect(result.outputTokens == nil)
    #expect(throws: VoiceError.self) { try FormattingResult(text: " \n") }
}

@Test func blankOrCancelledInputDoesNotReachTheProvider() async {
    let formatter = TranscriptFormatter()
    await #expect(throws: VoiceError.self) {
        try await formatter.format(" \n", using: LocalProvider())
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await formatter.format("送信しない", using: LocalProvider())
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}
