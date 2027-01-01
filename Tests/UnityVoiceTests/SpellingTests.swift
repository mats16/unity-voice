import Testing
@testable import UnityVoice

@Test func screenSpellingOnlyCorrectsSpokenTerms() {
    let context = Spelling(terms: ["useTaskStore", "User_ID", "佐藤", "otherSecret"])
    let words = "サトウさんに use task store と user id を確認。"
    #expect(context.apply(to: words, spoken: words) == "佐藤さんに useTaskStore と User_ID を確認。")
    #expect(context.apply(to: "use task store", spoken: "other") == "use task store")
    #expect(context.apply(to: "abuse task store", spoken: words) == "abuse task store")
    #expect(Spelling(terms: ["useTaskStore", "UseTaskStore"]).apply(to: words, spoken: words) == words)
    #expect(Spelling().apply(to: words, spoken: words) == words)
}

@Test func dictionaryWinsWithoutCascading() {
    let spelling = Spelling(dictionary: ["ゆにぼ": "univo", "univo": "UNIVO", "use task store": "UseTaskStore"],
                            terms: ["useTaskStore"])
    let words = "ゆにぼで Use Task Store、univo と univocal"
    #expect(spelling.apply(to: words, spoken: words) == "univoで UseTaskStore、UNIVO と univocal")
}

@Test func namesTouchingLabelsUseTheLastWord() {
    let hints = ScreenContext.terms(in: ["参加者渡邊さん 鈴木さん更新日時"])
    #expect(hints == ["渡邊", "鈴木"])
    let words = "渡辺さんの資料を確認してください"
    #expect(Spelling(terms: hints).apply(to: words, spoken: words) == "渡邊さんの資料を確認してください")
}
