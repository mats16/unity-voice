import AVFoundation
import Speech

public enum SpeechError: Error, Equatable {
    case unavailable
    case unsupportedLocale
    case noSpeech
    case notRecording
    case interrupted
}

public enum Transcriber {
    public static func transcribe(_ url: URL, locale requested: Locale = Locale(identifier: "ja_JP")) async throws -> String {
        guard SpeechTranscriber.isAvailable else { throw SpeechError.unavailable }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw SpeechError.unsupportedLocale
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let modules: [any SpeechModule] = [SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: false), transcriber]
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: url)
        let results = transcriber.results
        let analyzer = SpeechAnalyzer(modules: modules)
        async let text = results.reduce(into: "") { text, result in
            if result.isFinal { text += String(result.text.characters) }
        }
        let transcript: String
        do {
            try await withTaskCancellationHandler {
                _ = try await analyzer.analyzeSequence(from: file)
                try Task.checkCancellation()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            transcript = try await text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            await analyzer.cancelAndFinishNow()
            try Task.checkCancellation()
            // Speech may reject silent input instead of returning an empty transcript.
            let failure = error as NSError
            if failure.domain == SFSpeechErrorDomain && failure.localizedDescription == "RecogRejected" {
                throw SpeechError.noSpeech
            }
            throw error
        }
        try Task.checkCancellation()
        guard !transcript.isEmpty else { throw SpeechError.noSpeech }
        return transcript
    }
}

@MainActor
public final class Clip {
    private let url = FileManager.default.temporaryDirectory.appending(path: "clip-\(UUID().uuidString).caf")
    private let recorder: AVAudioRecorder

    public init() throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
        do {
            recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw SpeechError.notRecording }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    isolated deinit { discard() }

    public func discard() {
        recorder.stop()
        try? FileManager.default.removeItem(at: url)
    }

    public func stop() throws -> URL {
        guard recorder.isRecording else { throw SpeechError.interrupted }
        recorder.stop()
        return url
    }

    public var level: Float {
        guard recorder.isRecording else { return 0 }
        recorder.updateMeters()
        return min(max(pow(10, recorder.averagePower(forChannel: 0) / 20), 0), 1)
    }
}
