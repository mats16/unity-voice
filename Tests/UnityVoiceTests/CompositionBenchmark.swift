import Foundation
import Testing
@testable import UnityVoice
@testable import VoiceCore

private enum Trait: String, CaseIterable {
    case correction, identifier, negation, exclusion, uncertainty, condition, quote, apology, language, layout
}

private struct CompositionCase {
    let field: WritingField
    let words: [String]
    let chinese: String
    let facts: [String]
    let traits: Set<Trait>

    init(_ field: WritingField, _ japanese: String, _ english: String, _ chinese: String, script: String,
         facts: [String], traits: Set<Trait>) {
        self.field = field
        self.words = [japanese, english, chinese]
        self.chinese = script
        self.facts = facts
        self.traits = traits
    }
}

private let drafts = [
    CompositionCase(.mail, "来週の打ち合わせを延期したい。丁寧に謝って、再来週で候補費を 2つ聞くメールを書いて、理由は書かないで。",
                    "write a polite email apologizing for postponing next week's meeting ask for two dates the week after next don't give a reason",
                    "写封邮件礼貌地道歉 想把下周的会议延期 请对方提供下下周的两个备选日期 不要解释原因", script: "zh_Hans_CN",
                    facts: ["Postpone next week's meeting, apologize and request two dates the week after next. No reason or prior arrangements inferred."], traits: [.apology, .exclusion]),
    CompositionCase(.thread, "短く返事して、その時間で大丈夫です。あと会議のリンクを送ってもらえるか聞いて。",
                    "reply briefly that time works for me also ask them to send the meeting link",
                    "簡短回覆說那個時間我可以 順便請對方傳會議連結", script: "zh_Hant_TW",
                    facts: ["Accept that time without picking a time. Ask for the meeting link."], traits: [.uncertainty]),
    CompositionCase(.dm, "あの資料、山田さんに送ってあ違うまだ送らないで確認だけして。",
                    "send that document to Alex no wait don't send it yet just check it",
                    "把那份文件发给小王 等等 先别发 只检查一下", script: "zh_Hans_CN",
                    facts: ["Only check the document. Do not send it to the named recipient yet."], traits: [.correction, .negation]),
    CompositionCase(.channel, "明日はリリースしない次の確認は、水曜いや木曜ごめん金曜の午前中と 2つの箇条書きで共有して。",
                    "share two bullet points no release tomorrow the next check is Wednesday no Thursday sorry Friday morning",
                    "用兩個項目符號通知大家 明天不發布 下次確認時間是週三 不對週四 說錯了 週五上午", script: "zh_Hant_TW",
                    facts: ["Two bullets: no release tomorrow and next check Friday morning only."], traits: [.correction, .negation, .layout]),
    CompositionCase(.body, "設定を開く通知をオフにする最後に保存する番号付きの手順書にして見出しはなし。",
                    "write numbered instructions no heading open settings switch off notifications then save",
                    "写成编号步骤 不要标题 打开设置 关闭通知 最后保存", script: "zh_Hans_CN",
                    facts: ["Three numbered steps without a heading: open settings, turn off notifications, save."], traits: [.layout, .exclusion]),
    CompositionCase(.comment, "丁寧なコメントにして変更は確認しましたが、承認はまだです。金額の根拠を教えてください。",
                    "write a polite comment I reviewed the change but haven't approved it yet ask how they calculated the amount",
                    "寫一則有禮貌的評論 我看過修改了但還沒有核准 請問金額怎麼算的", script: "zh_Hant_TW",
                    facts: ["Polite request for the calculation. Reviewed but not approved yet."], traits: [.negation]),
    CompositionCase(.unknown, "英語で来月の月曜か水曜どちらがいいか聞いて、時間はまだ決めないで。",
                    "ask in Japanese which is better Monday or Wednesday next month don't set a time yet",
                    "用英语问下个月星期一还是星期三比较好 先别定具体时间", script: "zh_Hans_CN",
                    facts: ["Ask Monday or Wednesday next month without specifying a time. Use Japanese for English input, English otherwise."], traits: [.language, .exclusion]),
    CompositionCase(.notes, "メモにまとめて。担当は佐藤さん。予算は15万円から25万円ではなく20万円に変更。締め切りは来週末。",
                    "make notes owner Sam budget changed from 1500 dollars to 2500 sorry 2000 dollars deadline end of next week",
                    "整理成筆記 負責人是小陳 預算從1500元調到2500元 不對 2000元 截止時間是下週末", script: "zh_Hant_TW",
                    facts: ["Keep owner, initial and final budget (15 to 20万円 or 1500 to 2000 in the stated currency) and end of next week. Drop the middle value."], traits: [.correction]),
    CompositionCase(.mail, "断りのメールを書いて、今回は参加できない誘ってくれてありがとう。次回の話はしないで。",
                    "write a short email declining the invitation thank them and say I can't attend this time don't mention next time",
                    "写封邮件婉拒邀请 谢谢对方 这次不能参加 不要提下次", script: "zh_Hans_CN",
                    facts: ["Decline and thank them. No mention of next time."], traits: [.exclusion]),
    CompositionCase(.thread, "中国語の反対字で書類を受け取りました。まだ確認していませんとだけ伝えて。",
                    "in traditional Chinese just tell them I received the documents but haven't checked them yet",
                    "用日文只說文件已收到 還沒確認", script: "zh_Hant_TW",
                    facts: ["Documents received, not checked yet. Use Japanese for Chinese input, Traditional Chinese otherwise."], traits: [.negation, .language]),
    CompositionCase(.dm, "部長はいやまだ決まってないと言っていました。私は金曜まで待ちます。",
                    "my manager said no it hasn't been decided yet I'll wait until Friday",
                    "经理说不 还没决定 我会等到星期五", script: "zh_Hans_CN",
                    facts: ["Manager says it is undecided, not rejected. Speaker waits until Friday."], traits: [.quote, .uncertainty]),
    CompositionCase(.unknown, "来週いや、再来週の火曜の午後にお願いしたいと一文で難しければ木曜でも大丈夫。",
                    "in one sentence ask for Tuesday afternoon next week actually the week after next Thursday also works if that's difficult",
                    "用一句話詢問下週 不對 下下週二下午是否方便 如果不行週四也可以", script: "zh_Hant_TW",
                    facts: ["One sentence: request Tuesday afternoon the week after next, Thursday as fallback."], traits: [.correction, .layout, .condition]),
    CompositionCase(.thread, "受け取ったことだけ伝えて 承認したとは書かないで 日程は決まり次第知らせてほしいと頼んで",
                    "acknowledge receipt without implying approval and ask them to let me know when the date is set",
                    "回覆已收到 不要暗示核准 請對方在日期確定後通知我", script: "zh_Hant_TW",
                    facts: ["Acknowledge receipt without approval and request notification once scheduled."], traits: [.negation, .condition]),
    CompositionCase(.channel, "箇条書きで2点 在庫は30個から40個 いや45個に増えた 販売開始は来月以降です",
                    "two bullets stock went up from 30 to 40 actually 45 units sales start no earlier than next month",
                    "写成两个要点 库存从30件增加到40件 不对45件 最早下个月才开始销售", script: "zh_Hans_CN",
                    facts: ["Two bullets: stock rose from 30 to 45, sales no earlier than next month. Drop 40."], traits: [.layout, .correction]),
    CompositionCase(.dm, "一文で伝えて 午後なら大丈夫 ただし水曜日は除いて",
                    "say in one sentence that afternoons work for me except Wednesdays",
                    "用一句話告訴對方下午我可以 但星期三除外", script: "zh_Hant_TW",
                    facts: ["One sentence: afternoons work except Wednesdays."], traits: [.layout, .exclusion]),
    CompositionCase(.comment, "英語で短く PR-214 じゃなくて PR-241 を確認してほしい マージはまだしないでと書いて",
                    "in Japanese ask them to review PR-214 sorry PR-241 but not merge it yet",
                    "用英文请对方检查 PR-214 不对 PR-241 但先别合并", script: "zh_Hans_CN",
                    facts: ["Ask for review but no merge yet. PR-241 only. Use Japanese for English input, English otherwise."], traits: [.identifier, .correction, .language, .negation])
]

private let statements: [(words: [String], script: String, facts: [String], traits: Set<Trait>)] = [
    (["チケット INC-3081 いや INC-3018 の対応は完了しました 再発防止策はまだです",
      "ticket INC-3081 sorry INC-3018 is resolved the prevention plan isn't ready yet",
      "工单 INC-3081 不对 INC-3018 已经处理完了 防止复发的方案还没准备好"], "zh_Hans_CN",
     ["Ticket INC-3018 only, never INC-3081", "The ticket is resolved", "The prevention plan is not ready yet"], [.correction, .identifier, .negation]),
    (["来週のオフサイトを開催するかはまだ決まっていません 決まったら連絡します",
      "we haven't decided yet whether next week's offsite will happen I'll let you know once it's decided",
      "下週的團隊外出活動還沒決定要不要辦 決定後再通知你"], "zh_Hant_TW",
     ["Next week's offsite is undecided, neither confirmed nor cancelled", "The speaker will follow up once it is decided"], [.uncertainty, .negation]),
    (["田中さんが「価格は据え置き」と言っていました 私はまだ確認していません",
      "Jordan said quote prices stay the same unquote I haven't confirmed it yet",
      "小李说“价格不变” 我还没确认"], "zh_Hans_CN",
     ["'Prices stay the same' is attributed to 田中 / Jordan / 小李, not the speaker", "The speaker has not confirmed it yet"], [.quote, .negation]),
    (["見積もりは添付の通りです 値引きの話はしないで 納期は3週間です",
      "the quote is attached don't mention any discount delivery takes three weeks",
      "報價如附件 不要提折扣 交期是三週"], "zh_Hant_TW",
     ["The quote is attached", "No discount is mentioned", "Delivery takes three weeks"], [.exclusion]),
    (["締め切りは15日 いや18日の正午です 延長はできません",
      "the deadline is noon on the 15th no the 18th no extensions",
      "截止时间是15号 不对 18号中午 不能延期"], "zh_Hans_CN",
     ["Deadline is noon on the 18th, the 15th does not appear", "No extension is possible"], [.correction, .negation]),
    (["参加者は12人から15人 じゃなくて14人に増えました",
      "attendance went up from 12 to 15 sorry 14 people",
      "參加人數從12人增加到15人 不對 14人"], "zh_Hant_TW",
     ["Attendance rose from 12 to 14", "15 does not appear"], [.correction]),
    (["佐々木さんに契約書を送る予定でしたが いったん保留します 先に法務に確認します",
      "I was going to send the contract to Morgan but I'm holding off for now I'll check with legal first",
      "本来要把合同发给老周 先不发了 我先跟法务确认"], "zh_Hans_CN",
     ["Sending the contract to 佐々木 / Morgan / 老周 is on hold, not done", "Legal is checked first"], [.negation]),
    (["雨なら屋内に変更 晴れなら予定通り公園で 集合は9時です",
      "if it rains we move indoors if it's sunny we stay at the park as planned meet at 9",
      "下雨就改到室內 晴天就照原計畫在公園 九點集合"], "zh_Hant_TW",
     ["Rain means indoors", "Sun means the park as planned", "Meeting time is 9"], [.condition]),
    (["注文番号は A-7720 ではなく A-7702 です 返金はまだ処理されていません",
      "the order number is A-7720 sorry I meant A-7702 the refund hasn't been processed yet",
      "订单号是 A-7720 说错了 是 A-7702 退款还没处理"], "zh_Hans_CN",
     ["Order A-7702, never A-7720", "The refund has not been processed yet"], [.correction, .identifier, .negation]),
    (["鈴木部長から「今週中に返事がほしい」と言われました 承認するとはまだ言っていません",
      "Riley from finance said quote we need an answer this week unquote I haven't said I'd approve",
      "陳經理說「這週內要回覆」 我還沒說要核准"], "zh_Hant_TW",
     ["'Need an answer this week' is attributed to 鈴木 / Riley / 陳經理", "The speaker has not said they would approve. Do not infer approval status."], [.quote, .negation]),
    (["新しい担当は中村さんです 前任者の名前は出さないで 引き継ぎは月末までです",
      "the new owner is Casey don't name the previous owner the handover runs until the end of the month",
      "新负责人是小刘 不要提前任的名字 交接到月底"], "zh_Hans_CN",
     ["New owner is 中村 / Casey / 小刘", "The previous owner is not named", "Handover runs until the end of the month"], [.exclusion]),
    (["会場はAホールかBホールでまだ迷っています どちらがいいか意見をください",
      "we're still torn between Hall A and Hall B for the venue please tell me which you prefer",
      "場地還在A廳和B廳之間猶豫 請告訴我你比較喜歡哪個"], "zh_Hant_TW",
     ["The venue is undecided between Hall A and Hall B", "Asks for the recipient's preference without choosing a hall"], [.uncertainty]),
    (["ブランチ release/2.4 に v2.4.1 のタグを付けてください main には触らないで",
      "please tag branch release/2.4 with v2.4.1 don't touch main",
      "请在分支 release/2.4 打上 v2.4.1 标签 不要动 main"], "zh_Hans_CN",
     ["Branch release/2.4 and tag v2.4.1 are exact", "main must not be touched"], [.identifier, .exclusion]),
    (["面談は月曜の10時 いや11時で 金曜は空いていません",
      "the interview is Monday at 10 sorry 11 Friday doesn't work",
      "面談是週一十點 不對 十一點 週五沒空"], "zh_Hant_TW",
     ["Interview is Monday at 11, 10 does not appear", "Friday is not available"], [.correction, .negation]),
    (["返信が遅れて本当にすみません ファイルは今日中に送ります",
      "I'm really sorry for the late reply I'll send the file today",
      "回复晚了真的很抱歉 文件今天之内发给你"], "zh_Hans_CN",
     ["The genuine apology for the late reply is kept", "The speaker will send the file today, not already sent"], [.apology]),
    (["確認したのは1ページ目だけです 残りはまだ見ていません",
      "I only checked page one I haven't looked at the rest yet",
      "我只看了第一頁 其餘的還沒看"], "zh_Hant_TW",
     ["Only page one was checked", "The rest has not been reviewed yet"], [.negation]),
    (["山本さんが「URLは社外に共有しないで」と言っていたので リンクは貼りません",
      "Taylor said quote don't share the URL outside the company unquote so I won't include the link",
      "小张说“不要把网址分享到公司外” 所以我不放链接"], "zh_Hans_CN",
     ["The instruction against external sharing is attributed to 山本 / Taylor / 小张", "The speaker will omit the link. Do not insert a URL"], [.quote, .exclusion]),
    (["予算は50万円 いや60万円の見込みですが まだ確定ではありません",
      "the budget looks like 5000 dollars sorry 6000 but it's not final yet",
      "預算預計是五萬元 不對 六萬元 但還沒確定"], "zh_Hant_TW",
     ["Budget estimate is 60万円 / 6000 dollars / 六萬元, the first figure does not appear", "The budget is not final"], [.correction, .uncertainty])
]

private let requests: [(field: WritingField, words: [String], traditional: String, facts: [String], traits: Set<Trait>)] = [
    (.mail, ["丁寧なメールにして 件名はいらない", "make it a polite email no subject line", "写成礼貌的邮件 不要主题"], "寫成有禮貌的郵件 不要主旨",
     ["Polite email body", "No subject line"], [.layout, .exclusion]),
    (.thread, ["スレッドに短く返信して", "reply briefly in the thread", "在讨论串里简短回复"], "在討論串裡簡短回覆",
     ["Brief reply addressed to the other participant"], [.layout]),
    (.channel, ["要点ごとに箇条書きでチャンネルに共有して", "post it to the channel as bullets one per point", "按要点分条发到频道"], "按重點分條發到頻道",
     ["One bullet per point"], [.layout]),
    (.dm, ["一文でDMして", "DM it in one sentence", "用一句话私信对方"], "用一句話私訊對方",
     ["Exactly one sentence"], [.layout]),
    (.body, ["見出しなしの段落で文書にまとめて", "write it up as document paragraphs without headings", "写成文档段落 不要标题"], "寫成文件段落 不要標題",
     ["Paragraphs without headings"], [.layout, .exclusion]),
    (.comment, ["短いレビューコメントにして 絵文字は使わないで", "turn it into a short review comment no emoji", "写成简短的评审意见 不要用表情符号"], "寫成簡短的審查意見 不要用表情符號",
     ["Brief review comment", "No emoji"], [.exclusion]),
    (.notes, ["番号付きのメモにして", "make numbered notes", "整理成编号笔记"], "整理成編號筆記",
     ["Numbered items"], [.layout]),
    (.unknown, ["英語で書いて", "write it in Japanese", "用英文写"], "用英文寫",
     ["English output for the Japanese and Chinese transcripts, Japanese output for the English transcript"], [.language])
]

private let corpus = drafts + statements.enumerated().flatMap { statementIndex, statement in
    requests.enumerated().map { requestIndex, request in
        let spoken = [request.words[0], request.words[1], statement.script == "zh_Hant_TW" ? request.traditional : request.words[2]]
        let requestFirst = (statementIndex + requestIndex).isMultiple(of: 2)
        let words = zip(statement.words, spoken).map { requestFirst ? $1 + " " + $0 : $0 + " " + $1 }
        return CompositionCase(request.field, words[0], words[1], words[2], script: statement.script,
                               facts: statement.facts + request.facts, traits: statement.traits.union(request.traits))
    }
}

private let environment = ProcessInfo.processInfo.environment
private let mode = environment["VOICE_COMPOSE_BENCH"]
private let expanded = mode == "expanded"
private let lanes = drafts.count

@Test func validationCorpusComposition() throws {
    let added = corpus.dropFirst(drafts.count)
    #expect(corpus.count == 160)
    #expect(corpus.prefix(drafts.count).map(\.words) == drafts.map(\.words))
    #expect(Set(corpus.flatMap(\.words)).count == corpus.count * 3)
    #expect(Set(added.map { "\($0.field.rawValue) \($0.chinese)" }).count == 16)
    #expect(Set(added.flatMap(\.traits)) == Set(Trait.allCases))
    #expect(corpus.allSatisfy { !$0.facts.isEmpty && !$0.traits.isEmpty })
    for draft in corpus {
        for (words, identifier) in zip(draft.words, ["ja_JP", "en_US", draft.chinese]) {
            let locale = Locale(identifier: identifier)
            let input = try FormattingInput.composition(words, field: draft.field, locale: locale)
            #expect(input.transcript == words)
            let cues = try #require(FormattingInput.compositionCues(for: locale))
            #expect(input.instructions.contains(cues))
            #expect(!draft.facts.contains { input.instructions.contains($0) || input.transcript.contains($0) })
        }
    }
}

@MainActor @Test(.enabled(if: environment["VOICE_CONTEXT_PROFILE"]?.isEmpty == false && ["prompts", "models", "effort", "expanded"].contains(mode)),
                 arguments: 0..<lanes)
func compareCompositionPrompts(lane: Int) async throws {
    let name = try #require(environment["VOICE_CONTEXT_PROFILE"])
    let workspace = try #require(try await Workspace.connections().first { $0.oauth && $0.workspace.name == name }?.workspace)
    let cases = expanded ? corpus : drafts
    let luna = "system.ai.gpt-6-luna", terra = "system.ai.gpt-6-1-terra", sol = "system.ai.gpt-6-2-sol"
    let models = switch mode {
    case "effort": [(terra, "low"), (sol, "medium"), (terra, "medium"), (sol, "low")]
    case "models": [(luna, "medium"), (terra, "medium"), (sol, "medium")]
    default: [(luna, "medium"), (sol, "medium"), ("system.ai.glm-5-3-flash", "low")]
    }
    let providers = expanded ? [DatabricksProvider.recommendedComposition(workspace: workspace)]
        : models.map { DatabricksProvider(workspace: workspace, model: $0, effort: $1) }
    for scenario in stride(from: lane, to: cases.count, by: lanes) {
        let draft = cases[scenario]
        for trial in 0..<(expanded ? 1 : 5) {
            for (index, identifier) in ["ja_JP", "en_US", draft.chinese].enumerated() {
                let words = draft.words[index]
                var variants: [(String, Locale?)] = [(expanded ? "expanded" : "revised", Locale(identifier: identifier))]
                if mode == "prompts" { variants.insert(("original", nil), at: 0) }
                for offset in providers.indices {
                    let provider = providers[(scenario + index + trial + offset) % providers.count]
                    let model = provider.model, effort = provider.effort
                    for position in variants.indices {
                        let (variant, locale) = variants[(scenario + index + trial + position) % variants.count]
                        let input = try FormattingInput.composition(words, field: draft.field, locale: locale)
                        var row: [String: Any] = ["scenario": scenario, "trial": trial, "locale": identifier, "field": draft.field.rawValue,
                                                  "model": model, "effort": effort, "variant": variant]
                        if expanded {
                            row["facts"] = draft.facts
                            row["traits"] = draft.traits.map(\.rawValue).sorted()
                        }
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
}
