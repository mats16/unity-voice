import Foundation
import Testing
@testable import UnityVoice
@testable import VoiceCore

private struct CompositionCase {
    let field: WritingField
    let words: [String]
    let chinese: String

    init(_ field: WritingField, _ japanese: String, _ english: String, _ chinese: String, script: String) {
        self.field = field
        self.words = [japanese, english, chinese]
        self.chinese = script
    }
}

private let drafts = [
    CompositionCase(.mail, "来週の打ち合わせを延期したい。丁寧に謝って、再来週で候補費を 2つ聞くメールを書いて、理由は書かないで。",
                    "write a polite email apologizing for postponing next week's meeting ask for two dates the week after next don't give a reason",
                    "写封邮件礼貌地道歉 想把下周的会议延期 请对方提供下下周的两个备选日期 不要解释原因", script: "zh_Hans_CN"),
    CompositionCase(.thread, "短く返事して、その時間で大丈夫です。あと会議のリンクを送ってもらえるか聞いて。",
                    "reply briefly that time works for me also ask them to send the meeting link",
                    "簡短回覆說那個時間我可以 順便請對方傳會議連結", script: "zh_Hant_TW"),
    CompositionCase(.dm, "あの資料、山田さんに送ってあ違うまだ送らないで確認だけして。",
                    "send that document to Alex no wait don't send it yet just check it",
                    "把那份文件发给小王 等等 先别发 只检查一下", script: "zh_Hans_CN"),
    CompositionCase(.channel, "明日はリリースしない次の確認は、水曜いや木曜ごめん金曜の午前中と 2つの箇条書きで共有して。",
                    "share two bullet points no release tomorrow the next check is Wednesday no Thursday sorry Friday morning",
                    "用兩個項目符號通知大家 明天不發布 下次確認時間是週三 不對週四 說錯了 週五上午", script: "zh_Hant_TW"),
    CompositionCase(.body, "設定を開く通知をオフにする最後に保存する番号付きの手順書にして見出しはなし。",
                    "write numbered instructions no heading open settings switch off notifications then save",
                    "写成编号步骤 不要标题 打开设置 关闭通知 最后保存", script: "zh_Hans_CN"),
    CompositionCase(.comment, "丁寧なコメントにして変更は確認しましたが、承認はまだです。金額の根拠を教えてください。",
                    "write a polite comment I reviewed the change but haven't approved it yet ask how they calculated the amount",
                    "寫一則有禮貌的評論 我看過修改了但還沒有核准 請問金額怎麼算的", script: "zh_Hant_TW"),
    CompositionCase(.unknown, "英語で来月の月曜か水曜どちらがいいか聞いて、時間はまだ決めないで。",
                    "ask in Japanese which is better Monday or Wednesday next month don't set a time yet",
                    "用英语问下个月星期一还是星期三比较好 先别定具体时间", script: "zh_Hans_CN"),
    CompositionCase(.notes, "メモにまとめて。担当は佐藤さん。予算は15万円から25万円ではなく20万円に変更。締め切りは来週末。",
                    "make notes owner Sam budget changed from 1500 dollars to 2500 sorry 2000 dollars deadline end of next week",
                    "整理成筆記 負責人是小陳 預算從1500元調到2500元 不對 2000元 截止時間是下週末", script: "zh_Hant_TW"),
    CompositionCase(.mail, "断りのメールを書いて、今回は参加できない誘ってくれてありがとう。次回の話はしないで。",
                    "write a short email declining the invitation thank them and say I can't attend this time don't mention next time",
                    "写封邮件婉拒邀请 谢谢对方 这次不能参加 不要提下次", script: "zh_Hans_CN"),
    CompositionCase(.thread, "中国語の反対字で書類を受け取りました。まだ確認していませんとだけ伝えて。",
                    "in traditional Chinese just tell them I received the documents but haven't checked them yet",
                    "用日文只說文件已收到 還沒確認", script: "zh_Hant_TW"),
    CompositionCase(.dm, "部長はいやまだ決まってないと言っていました。私は金曜まで待ちます。",
                    "my manager said no it hasn't been decided yet I'll wait until Friday",
                    "经理说不 还没决定 我会等到星期五", script: "zh_Hans_CN"),
    CompositionCase(.unknown, "来週いや、再来週の火曜の午後にお願いしたいと一文で難しければ木曜でも大丈夫。",
                    "in one sentence ask for Tuesday afternoon next week actually the week after next Thursday also works if that's difficult",
                    "用一句話詢問下週 不對 下下週二下午是否方便 如果不行週四也可以", script: "zh_Hant_TW"),
    CompositionCase(.thread, "受け取ったことだけ伝えて 承認したとは書かないで 日程は決まり次第知らせてほしいと頼んで",
                    "acknowledge receipt without implying approval and ask them to let me know when the date is set",
                    "回覆已收到 不要暗示核准 請對方在日期確定後通知我", script: "zh_Hant_TW"),
    CompositionCase(.channel, "箇条書きで2点 在庫は30個から40個 いや45個に増えた 販売開始は来月以降です",
                    "two bullets stock went up from 30 to 40 actually 45 units sales start no earlier than next month",
                    "写成两个要点 库存从30件增加到40件 不对45件 最早下个月才开始销售", script: "zh_Hans_CN"),
    CompositionCase(.dm, "一文で伝えて 午後なら大丈夫 ただし水曜日は除いて",
                    "say in one sentence that afternoons work for me except Wednesdays",
                    "用一句話告訴對方下午我可以 但星期三除外", script: "zh_Hant_TW"),
    CompositionCase(.comment, "英語で短く PR-214 じゃなくて PR-241 を確認してほしい マージはまだしないでと書いて",
                    "in Japanese ask them to review PR-214 sorry PR-241 but not merge it yet",
                    "用英文请对方检查 PR-214 不对 PR-241 但先别合并", script: "zh_Hans_CN")
]

private let environment = ProcessInfo.processInfo.environment
private let mode = environment["VOICE_COMPOSE_BENCH"]

@MainActor @Test(.enabled(if: environment["VOICE_CONTEXT_PROFILE"]?.isEmpty == false && ["prompts", "models", "effort"].contains(mode)),
                 arguments: drafts.indices)
func compareCompositionPrompts(scenario: Int) async throws {
    let name = try #require(environment["VOICE_CONTEXT_PROFILE"])
    let workspace = try #require(try await Workspace.connections().first { $0.oauth && $0.workspace.name == name }?.workspace)
    let draft = drafts[scenario]
    let luna = "system.ai.gpt-6-luna", terra = "system.ai.gpt-6-1-terra", sol = "system.ai.gpt-6-2-sol"
    let models = switch mode {
    case "effort": [(terra, "low"), (sol, "medium"), (terra, "medium"), (sol, "low")]
    case "models": [(luna, "medium"), (terra, "medium"), (sol, "medium")]
    default: [(luna, "medium"), (sol, "medium"), ("system.ai.glm-5-3-flash", "low")]
    }
    for trial in 0..<5 {
        for (index, identifier) in ["ja_JP", "en_US", draft.chinese].enumerated() {
            let words = draft.words[index]
            var variants: [(String, Locale?)] = [("revised", Locale(identifier: identifier))]
            if mode == "prompts" { variants.insert(("original", nil), at: 0) }
            for offset in models.indices {
                let (model, effort) = models[(scenario + index + trial + offset) % models.count]
                let provider = DatabricksProvider(workspace: workspace, model: model, effort: effort)
                for position in variants.indices {
                    let (variant, locale) = variants[(scenario + index + trial + position) % variants.count]
                    let input = try FormattingInput.composition(words, field: draft.field, locale: locale)
                    var row: [String: Any] = ["scenario": scenario, "trial": trial, "locale": identifier, "field": draft.field.rawValue,
                                              "model": model, "effort": effort, "variant": variant]
                    let start = DispatchTime.now().uptimeNanoseconds
                    do {
                        let result = try await provider.complete(input)
                        row["ms"] = (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                        let expected = model == "system.ai.glm-5-3-flash" ? "glm-5.3-flash" : model
                        try #require(result.model == expected && result.effort == effort)
                        row["text"] = HistoryItem.result(mode: .compose, raw: words, output: result.text, field: draft.field).text
                        let inputTokens = try #require(result.inputTokens)
                        let totalTokens = try #require(result.totalTokens)
                        row["inputTokens"] = inputTokens
                        row["cachedTokens"] = result.cachedTokens
                        row["totalTokens"] = totalTokens
                    } catch let error as VoiceError where error.errorDescription == "整文結果が空か、途中で途切れました。" {
                        row["error"] = error.errorDescription
                    }
                    let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
                    print("DRAFT\t" + String(decoding: data, as: UTF8.self))
                }
            }
        }
    }
}
