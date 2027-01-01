import Foundation
import VoiceCore

enum Mode: CaseIterable {
    case dictate, translate

    var title: String { self == .dictate ? "音声入力" : "翻訳" }
}

struct RecordingRun {
    enum Delivery { case practice, external(Destination?) }

    let provider: any ModelProvider
    let formatter: TranscriptFormatter
    let delivery: Delivery
    var mode: Mode { formatter.target == nil ? .dictate : .translate }
}

enum RecordingPhase {
    case idle, preparing, recording(RecordingRun, Clip, Date), recognizing(Clip), formatting(RecordingRun)

    var status: String {
        switch self {
        case .idle: "待機中"
        case .preparing: "マイクを準備中"
        case .recording: "録音中"
        case .recognizing: "文字起こし中"
        case .formatting(let run): run.mode == .translate ? "翻訳中" : "整文中"
        }
    }
}
