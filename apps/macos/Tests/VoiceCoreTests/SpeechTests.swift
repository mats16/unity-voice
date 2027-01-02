import Foundation
import Testing
@testable import VoiceCore
import AVFoundation

@Test func microphoneLabelsFollowDevicesAcrossDisconnects() {
    let a = Microphone(id: "a-common-suffix", name: "USB")
    let b = Microphone(id: "b-common-suffix", name: "USB")
    let c = Microphone(id: "c-common-suffix", name: "USB")
    let all = Microphone.choices([a, b, c], defaultID: b.id)
    let remaining = Microphone.choices([c, b], defaultID: b.id)
    #expect(Set(all.devices.map(\.name)).count == 3)
    #expect(remaining.devices.map(\.id) == [c.id, b.id])
    #expect(remaining.devices.map(\.name) == [all.devices[2].name, all.devices[1].name])
    #expect(remaining.defaultName == all.devices[1].name)
    #expect(Microphone.choices([b, a, c], defaultID: c.id).defaultName == all.devices[2].name)
    #expect(Microphone.choices([b], defaultID: b.id).defaultName == "USB")
    #expect(Microphone.choices([b], defaultID: a.id).defaultName == nil)
}

@Test func microphoneLabelsAvoidExistingDeviceNames() {
    let a = Microphone(id: "a", name: "USB")
    let b = Microphone(id: "b", name: "USB")
    let label = Microphone.choices([a, b], defaultID: a.id).devices[0].name
    let other = Microphone(id: "other", name: label)
    let choices = Microphone.choices([a, b, other], defaultID: other.id)
    #expect(Set(choices.devices.map(\.name)).count == 3)
    #expect(choices.defaultName == label)
}

@MainActor @Test func missingMicrophoneDoesNotRecordFromDefaultDevice() {
    #expect(throws: SpeechError.microphoneUnavailable) {
        _ = try Clip(microphoneID: UUID().uuidString)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_AUDIO"] != nil))
func japaneseAudio() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["VOICE_TEST_AUDIO"])
    let text = try await Transcriber.transcribe(URL(filePath: path))
    print(text)
    #expect(text.contains("明日"))
    #expect(text.contains("時"))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_AUDIO"] != nil))
func silence() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32000))
    buffer.frameLength = 32000
    buffer.floatChannelData![0].update(repeating: 0, count: 32000)
    let output = try AVAudioFile(forWriting: url, settings: format.settings)
    try output.write(from: buffer)
    output.close()
    await #expect(throws: SpeechError.noSpeech) { try await Transcriber.transcribe(url) }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_PROFILE"] != nil && ProcessInfo.processInfo.environment["VOICE_TEST_AUDIO"] != nil))
func formattedSpeech() async throws {
    let env = ProcessInfo.processInfo.environment
    let profile = try #require(env["VOICE_TEST_PROFILE"])
    let path = try #require(env["VOICE_TEST_AUDIO"])
    let provider = DatabricksProvider(profile: profile, model: DatabricksProvider.recommendedModel, effort: DatabricksProvider.recommendedEffort)
    let formatter = TranscriptFormatter()
    for _ in 0..<5 {
        let start = DispatchTime.now().uptimeNanoseconds
        let text = try await Transcriber.transcribe(URL(filePath: path))
        let recognized = DispatchTime.now().uptimeNanoseconds
        let output = try await formatter.format(text, using: provider)
        let finished = DispatchTime.now().uptimeNanoseconds
        print("Speech \((recognized - start) / 1_000_000) ms + Gateway \((finished - recognized) / 1_000_000) ms = \((finished - start) / 1_000_000) ms | \(text) → \(output.text)")
        #expect(output.text.contains("明日"))
        #expect(output.text.contains("4時"))
        #expect(!output.text.contains("3時"))
        #expect(!output.text.contains("いや"))
        #expect(!output.text.contains("えーと"))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TEST_ENGLISH"] != nil))
func englishAudio() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["VOICE_TEST_ENGLISH"])
    let text = try await Transcriber.transcribe(URL(filePath: path), locale: Locale(identifier: "en_US"))
    print(text)
    #expect(text.lowercased().contains("tomorrow"))
    #expect(text.lowercased().contains("meeting"))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TRANSLATION_PROFILE"] != nil))
func translateCorrectedQuestion() async throws {
    let profile = try #require(ProcessInfo.processInfo.environment["VOICE_TRANSLATION_PROFILE"])
    let provider = DatabricksProvider(profile: profile, model: DatabricksProvider.recommendedModel, effort: DatabricksProvider.recommendedEffort)
    let formatter = TranscriptFormatter(target: Locale(identifier: "en_US"))
    let result = try await formatter.format("来週の火曜、じゃなくて、水曜の午後は空いていますか？", using: provider)
    print(result.text)
    #expect(result.text.contains("Wednesday"))
    #expect(!result.text.contains("Tuesday"))
    #expect(result.text.contains("?"))
}
