import Foundation
import Testing
@testable import VoiceCore

enum Scene: String, Codable, CaseIterable {
    case unknown, mail, chat, document

    func apply(to base: FormattingInput) -> FormattingInput {
        let hint: String
        switch self {
        case .unknown: return base
        case .mail: hint = "Email body. Put a spoken addressee on a line of its own. Separate any spoken opening, body and closing into paragraphs."
        case .chat: hint = "Chat message. Keep related sentences together in a compact message."
        case .document: hint = "Document body. Start a new paragraph at each clear topic change."
        }
        return FormattingInput(instructions: base.instructions +
            "\nFirst complete all cleanup above, including removing fillers and resolving corrections. Then format the cleaned text for insertion. " +
            hint + " Preserve explicit lists. Never add headings, greetings, sign-offs or facts.",
            transcript: base.transcript)
    }
}

@Test func sceneKeepsDictationAndAbstainsOnUnknown() throws {
    let base = try TranscriptFormatter().input(for: "明日の予定です", spellings: ["Atlas"])
    #expect(Scene.unknown.apply(to: base) == base)
    for scene in Scene.allCases where scene != .unknown {
        let input = scene.apply(to: base)
        #expect(input.transcript == base.transcript)
        #expect(input.instructions.hasPrefix(base.instructions + "\n"))
    }
}

private let environment = ProcessInfo.processInfo.environment
private let profile = environment["VOICE_CONTEXT_PROFILE"]

@Test(.enabled(if: profile?.isEmpty == false && environment["VOICE_SCENE_MATRIX"] == "1"))
func compareSceneFormatting() async throws {
    struct Output: Encodable {
        let sample, trial: Int
        let scene: Scene
        let text: String
        let model, effort: String?
    }
    let provider = try await sceneProvider()
    let scenes = Scene.allCases
    let utterances = [
        "田中様 お世話になっております えっと 資料を添付しました 金曜の15時までにご確認いただけますか よろしくお願いいたします",
        "ごめん 10分遅れる 先に始めてて あと 会議室はAじゃなくてBだよ",
        "今月の売上は前月比で12パーセント増えました 要因は新規契約の増加です 一方で解約率は3パーセントでした 来月は継続率の改善に取り組みます",
        "お願いは2つです 1つ目はアトラスの見積もりを木曜 いや金曜までに確認してください 2つ目は承認が出るまで先方にはまだ送らないでください"
    ]
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    for (sample, words) in utterances.enumerated() {
        let base = try TranscriptFormatter().resolved(for: provider).input(for: words, spellings: ["Atlas", "Nexora"])
        for trial in 0..<3 {
            for index in scenes.indices {
                let scene = scenes[(index + trial + sample) % scenes.count]
                let result = try await provider.complete(scene.apply(to: base))
                let row = Output(sample: sample, trial: trial, scene: scene, text: result.text,
                                 model: result.model, effort: result.effort)
                print("SCENE\t" + String(decoding: try encoder.encode(row), as: UTF8.self))
            }
        }
    }
}

private func sceneProvider() async throws -> DatabricksProvider {
    let name = try #require(profile)
    let workspace = try #require(try await Workspace.connections().first { $0.workspace.name == name && $0.oauth }?.workspace)
    // Match the published scene experiments independently of the app's current defaults.
    return DatabricksProvider(workspace: workspace, model: "system.ai.gpt-6-luna", effort: "medium")
}

@Test(.enabled(if: profile?.isEmpty == false && environment["VOICE_SCENE_DECISIONS"] != nil))
func compareScenePredictions() async throws {
    struct Decision: Decodable {
        struct Prediction: Decodable { let choice: Scene }
        let id: Int
        let decide_image: Prediction
    }
    struct Pair: Encodable {
        let id: Int
        let scene: Scene
        let words, baseline, contextual: String
    }
    let examples = [
        "佐々木様 お世話になっております 来週の打ち合わせですが 木曜の15時からでいかがでしょうか ご検討のほどよろしくお願いいたします",
        "ご連絡ありがとうございます 見積もりは水曜の夕方までにお送りします 送料はまだ含まれていません どうぞよろしくお願いいたします",
        "サポートご担当者様 あのー 今朝のログインには心当たりがありません 調査をお願いできますか",
        "検証終わりました タイムアウトは30秒のままで大丈夫です",
        "今日のレビュー あ ごめん 明日のレビューは3時で大丈夫だよ",
        "日本語版も今日中に追加します まだ公開しないでください",
        "初日は開発環境を準備します 2日目はチームで課題を選びます 翌週からは担当者と実装に取り組みます 進捗は金曜に共有します",
        "リリース日は1月20日に変更します 担当は中川さんです 問い合わせフォームについては次回改めて検討します",
        "現在の課題は情報を探すのに時間がかかることです 検索結果が部署によって異なります 今後は全社共通の検索画面を用意します ただし閲覧権限は変更しません"
    ]
    let file = URL(fileURLWithPath: try #require(environment["VOICE_SCENE_DECISIONS"]))
    let decisions = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
        try JSONDecoder().decode(Decision.self, from: Data($0.utf8))
    }
    try #require(decisions.map(\.id) == Array(0..<12))
    let provider = try await sceneProvider()
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    for (id, words) in examples.enumerated() {
        let scene = decisions[id].decide_image.choice
        let base = try TranscriptFormatter().resolved(for: provider).input(for: words, spellings: ["Atlas", "Nexora"])
        let inputs = id.isMultiple(of: 2) ? [base, scene.apply(to: base)] : [scene.apply(to: base), base]
        let first = try await provider.complete(inputs[0]).text
        let second = inputs[0] == inputs[1] ? first : try await provider.complete(inputs[1]).text
        let pair = Pair(id: id, scene: scene, words: words, baseline: id.isMultiple(of: 2) ? first : second,
                        contextual: id.isMultiple(of: 2) ? second : first)
        print("PAIR\t" + String(decoding: try encoder.encode(pair), as: UTF8.self))
    }
}

@Test(.enabled(if: profile?.isEmpty == false && environment["VOICE_FIELD_DECISIONS"] != nil))
func compareWritingFields() async throws {
    struct Decision: Decodable {
        struct Prediction: Decodable { let choice: WritingField }
        let id: Int
        let expected: WritingField
        let decide_image: Prediction
    }
    struct Output: Encodable {
        let id: Int
        let field, predicted: WritingField
        let words, baseline, coarse, detail, markdown: String
        let model, effort: String
    }
    let file = URL(fileURLWithPath: try #require(environment["VOICE_FIELD_DECISIONS"]))
    let decisions = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
        try JSONDecoder().decode(Decision.self, from: Data($0.utf8))
    }
    try #require(decisions.map(\.id) == Array(0..<16))
    let status = "今日の進捗です APIの実装は完了しました テストはまだです 明日の予定です 認証周りを確認します"
    let review = "集計期間は先週の月曜から金曜です 土日は含みません この条件を注記にも入れていただけますか"
    let cases: [(Int, Scene, String)] = [
        (15, .chat, status), (14, .chat, status), (12, .document, status),
        (12, .document, review), (13, .document, review),
        (3, .chat, "今日の進捗です アトラスは検証完了 ネクソラはまだテスト中です 明日の予定です 15時 いや16時に再確認します 承認が出るまで公開しないでください"),
        (5, .chat, "まず git status を実行してください 次に config.yaml の timeout_ms を確認してください 値が3000でも変更しないでください"),
        (4, .chat, "今日のレビュー あ ごめん 明日のレビューは3時で大丈夫だよ"),
        (6, .document, "移行手順です 最初にバックアップを取ります 次にサービスを停止します 最後にデータを移します 失敗した場合は再起動しないでください"),
        (7, .document, "決定事項です 公開は木曜じゃなくて金曜です 担当は山本さんです 次回までの作業です 田中さんは資料を更新します 山本さんは見積もりを確認します"),
        (0, .mail, "佐々木様 お世話になっております ご確認いただきたい点は2点です 1つ目は納期です 2つ目は送料です よろしくお願いいたします"),
        (5, .chat, "検証終わりました タイムアウトは30秒のままで大丈夫です"),
        (15, .chat, "本日の対応です 在庫の同期を再開しました 注文の取り込みはまだ停止中です 次の確認です 17時に件数を照合します"),
        (14, .chat, "本日の対応です 在庫の同期を再開しました 注文の取り込みはまだ停止中です 次の確認です 17時に件数を照合します"),
        (12, .document, "本日の対応です 在庫の同期を再開しました 注文の取り込みはまだ停止中です 次の確認です 17時に件数を照合します"),
        (13, .document, "本日の対応です 在庫の同期を再開しました 注文の取り込みはまだ停止中です 次の確認です 17時に件数を照合します")
    ]
    let provider = try await sceneProvider()
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    for (index, sample) in cases.enumerated() {
        let (id, scene, words) = sample
        let decision = decisions[id]
        if environment["VOICE_FIELD_RECHECK"] == "1", ![.thread, .mail].contains(decision.expected) { continue }
        let spellings = ["Atlas", "Nexora"]
        var formatter = TranscriptFormatter().resolved(for: provider)
        let base = try formatter.input(for: words, spellings: spellings)
        // Hold the destination fixed to isolate generation, even if the classifier abstained.
        formatter.field = decision.expected
        let markdown = try formatter.input(for: words, spellings: spellings)
        formatter.markdown = false
        let detail = try formatter.input(for: words, spellings: spellings)
        let inputs = [base, scene.apply(to: base), detail, markdown]
        var texts = Array(repeating: "", count: inputs.count)
        for offset in inputs.indices {
            let i = (index + offset) % inputs.count
            texts[i] = try await provider.complete(inputs[i]).text
        }
        let row = Output(id: id, field: decision.expected, predicted: decision.decide_image.choice, words: words,
                         baseline: texts[0], coarse: texts[1], detail: texts[2], markdown: texts[3],
                         model: provider.model, effort: provider.effort)
        print("FIELD\t" + String(decoding: try encoder.encode(row), as: UTF8.self))
    }
}
