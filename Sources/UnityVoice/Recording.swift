import Foundation
import VoiceCore

enum Mode: String, CaseIterable, Codable {
    case dictate, translate, compose

    var operation: String { self == .dictate ? "整文" : title }

    var title: String {
        switch self {
        case .dictate: "音声入力"
        case .translate: "翻訳"
        case .compose: "AI 作文"
        }
    }
}

struct HistoryItem: Identifiable, Codable {
    private(set) var id = UUID()
    var date = Date()
    let mode: Mode
    let raw: String
    let output: String?
    var html: String?
    var gatewayRequestId: String?
    var serviceImprovementAllowed: Bool?
    var flaggedAt: Date?
    var text: String { output ?? raw }
    var hasDistinctOriginal: Bool { text != raw || html != nil }

    static func result(mode: Mode, raw: String, output: String?, field: WritingField,
                       spelling: Spelling = Spelling(dictionary: [:])) -> Self {
        guard mode == .compose || (mode == .dictate && field != .unknown), let output else {
            return Self(mode: mode, raw: raw, output: output.map(spelling.apply))
        }
        let formatted = FormattedText(markdown: output, spelling: spelling)
        return Self(mode: mode, raw: raw, output: formatted.plain, html: formatted.html)
    }
}

struct RecordingRun {
    enum Delivery { case practice(PracticeDestination?), external(Destination?) }

    let provider: any ModelProvider
    let formatter: TranscriptFormatter
    let delivery: Delivery
    var dictionary: [String: String] = [:]
    var context: ScreenContext?
    var screenTarget: Destination.ScreenTarget?
    var area: Destination.Area? { screenTarget?.area }
    let mode: Mode
    var imageTarget: SlackImageTarget?
    var requiresThread = false
    var destination: Destination? {
        if case let .external(target) = delivery { return target }
        return nil
    }

    @MainActor var areaIsCurrent: Bool {
        guard let area, let destination, destination.screenArea == area else { return false }
        return !requiresThread || destination.writingField == .thread
    }

    @MainActor var canDeliverToConversation: Bool {
        guard let screenTarget, case .conversation = screenTarget else { return !requiresThread }
        guard let destination, screenTarget.sameConversation(as: destination.screenTarget) else { return false }
        return !requiresThread || destination.writingField == .thread
    }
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
        case .formatting(let run): run.mode == .compose ? "作文中" : run.mode == .translate ? "翻訳中" : "整文中"
        }
    }
}
