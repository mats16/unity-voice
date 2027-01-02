import AVFoundation
import Speech

public enum SpeechError: Error, Equatable {
    case unavailable
    case unsupportedLocale
    case noSpeech
    case microphoneUnavailable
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

// The serial input queue owns writes until synchronous disposal returns.
private final class RecordingFile {
    private let file: ExtAudioFileRef
    private var failed = false

    init(url: URL, format: inout AudioStreamBasicDescription) throws {
        var result: ExtAudioFileRef?
        guard ExtAudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, &format, nil, 0, &result) == noErr,
              let result else { throw SpeechError.notRecording }
        file = result
    }

    func makeQueue(format: inout AudioStreamBasicDescription) throws -> AudioQueueRef {
        var queue: AudioQueueRef?
        let status = AudioQueueNewInputWithDispatchQueue(&queue, &format, 0, DispatchQueue(label: "unity-voice.recording")) {
            queue, buffer, _, _, _ in self.append(queue, buffer)
        }
        guard status == noErr, let queue else { throw SpeechError.notRecording }
        return queue
    }

    private func append(_ queue: AudioQueueRef, _ buffer: AudioQueueBufferRef) {
        let bytes = buffer.pointee.mAudioDataByteSize
        if bytes > 0 {
            let audio = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: buffer.pointee.mAudioData)
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: audio)
            if ExtAudioFileWrite(file, bytes / 2, &list) != noErr { failed = true }
        }
        let status = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        if status != noErr && status != kAudioQueueErr_EnqueueDuringReset { failed = true }
    }

    func close() -> Bool {
        ExtAudioFileDispose(file) == noErr && !failed
    }
}

@MainActor
public final class Clip {
    private let url = FileManager.default.temporaryDirectory.appending(path: "clip-\(UUID()).caf")
    private let microphoneID: String?
    private var queue: AudioQueueRef?
    private var file: RecordingFile?

    private init(preparing microphoneID: String?) throws {
        self.microphoneID = microphoneID
        var format = AudioStreamBasicDescription(mSampleRate: 16_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        do {
            if let microphoneID, !Microphone.available.contains(where: { $0.id == microphoneID }) {
                throw SpeechError.microphoneUnavailable
            }
            let sink = try RecordingFile(url: url, format: &format)
            file = sink
            let queue = try sink.makeQueue(format: &format)
            self.queue = queue
            if let microphoneID {
                let status = withUnsafePointer(to: microphoneID as CFString) {
                    AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, $0, UInt32(MemoryLayout<CFString>.size))
                }
                guard status == noErr, matchesInput(queue) else { throw SpeechError.microphoneUnavailable }
            }
            var enabled: UInt32 = 1
            AudioQueueSetProperty(queue, kAudioQueueProperty_EnableLevelMetering, &enabled, 4)
            for _ in 0..<3 {
                var buffer: AudioQueueBufferRef?
                guard AudioQueueAllocateBuffer(queue, 1024, &buffer) == noErr, let buffer,
                      AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr else { throw SpeechError.notRecording }
            }
        } catch {
            discard()
            throw error
        }
    }

    private func matchesInput(_ queue: AudioQueueRef) -> Bool {
        guard let microphoneID else { return true }
        var uid: CFString?
        var size = UInt32(MemoryLayout.size(ofValue: uid))
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentDevice, $0, &size)
        }
        return status == noErr && uid as String? == microphoneID
    }

    package static func warmUp(microphoneID: String? = nil) {
        try? Clip(preparing: microphoneID).discard()
    }

    public convenience init(microphoneID: String? = nil) throws {
        try self.init(preparing: microphoneID)
        guard let queue, AudioQueueStart(queue, nil) == noErr else {
            discard()
            throw SpeechError.notRecording
        }
    }

    isolated deinit { discard() }

    public func discard() {
        if let queue { AudioQueueDispose(queue, true) }
        queue = nil
        _ = file?.close()
        file = nil
        try? FileManager.default.removeItem(at: url)
    }

    package var isRunning: Bool {
        guard let queue else { return false }
        var running: UInt32 = 0
        var size: UInt32 = 4
        return AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &running, &size) == noErr && running != 0
    }

    public func stop() throws -> URL {
        guard let queue, let file, matchesInput(queue), isRunning,
              AudioQueueStop(queue, true) == noErr else { throw SpeechError.interrupted }
        let status = AudioQueueDispose(queue, true)
        self.queue = nil
        self.file = nil
        guard file.close(), status == noErr else { throw SpeechError.interrupted }
        return url
    }

    public var level: Float {
        var meter = AudioQueueLevelMeterState()
        var size = UInt32(MemoryLayout.size(ofValue: meter))
        guard let queue, AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentLevelMeter, &meter, &size) == noErr else { return 0 }
        return meter.mAveragePower
    }
}
