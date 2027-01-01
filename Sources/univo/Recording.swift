import Foundation
import VoiceCore

enum Mode: String, CaseIterable, Codable {
    case dictate, translate

    var title: String { self == .dictate ? "音声入力" : "翻訳" }
}

struct HistoryItem: Identifiable, Codable {
    private(set) var id = UUID()
    var date = Date()
    let mode: Mode
    let raw: String
    let output: String?
    var text: String { output ?? raw }
    var title: String { output == nil ? "文字起こし" : mode.title }
}

struct RecordingRun {
    enum Delivery { case practice(PracticeDestination?), external(Destination?) }

    let provider: any ModelProvider
    let formatter: TranscriptFormatter
    let delivery: Delivery
    var dictionary: [String: String] = [:]
    var context: ScreenContext?
    var mode: Mode { formatter.target == nil ? .dictate : .translate }
}

enum RecordingPhase {
    case idle, preparing(RecordingRun, Clip? = nil), recording(RecordingRun, Clip, Date)
    case recognizing(RecordingRun, Clip), formatting(RecordingRun), inserting(RecordingRun)

    var canCancel: Bool {
        switch self {
        case .idle, .inserting: false
        case .preparing, .recording, .recognizing, .formatting: true
        }
    }

    var target: Locale? { run?.formatter.target }

    var run: RecordingRun? {
        switch self {
        case .idle: nil
        case .preparing(let run, _), .recording(let run, _, _), .recognizing(let run, _), .formatting(let run), .inserting(let run):
            run
        }
    }

    var status: String {
        switch self {
        case .idle: "待機中"
        case .inserting: "入力中"
        case .preparing: "マイクを準備中"
        case .recording: "録音中"
        case .recognizing: "文字起こし中"
        case .formatting(let run): run.mode == .translate ? "翻訳中" : "整文中"
        }
    }
}
