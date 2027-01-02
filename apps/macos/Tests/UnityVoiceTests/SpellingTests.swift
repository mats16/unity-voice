import Testing
@testable import UnityVoice

@Test func dictionaryWinsWithoutCascading() {
    let spelling = Spelling(dictionary: ["ゆにぼ": "univo", "univo": "UNIVO", "use task store": "UseTaskStore"])
    let words = "ゆにぼで Use Task Store、univo と univocal"
    #expect(spelling.apply(to: words) == "univoで UseTaskStore、UNIVO と univocal")
}

@Test func namesTouchingLabelsUseTheLastWord() {
    let hints = ScreenContext.terms(in: ["参加者渡邊さん 鈴木さん更新日時"])
    #expect(hints == ["渡邊", "鈴木"])
}

@Test func dictionaryRespectsIdentifierWidths() {
    for alias in ["AI", "ＡＩ"] {
        let text = "mail ｍaiｌ ＡＩ ai"
        #expect(Spelling(dictionary: [alias: "人工知能"]).apply(to: text) == "mail ｍaiｌ 人工知能 人工知能")
    }
}

@Test func preserveDictionaryWordBoundaries() {
    let text = "I phone my mother at the café"
    let spelling = Spelling(dictionary: ["CAF": "Coffee", "iPhone": "PHONE"])
    #expect(spelling.apply(to: text) == text)
    let names = "渡辺さんと鈴木さん"
    #expect(spelling.apply(to: names) == names)
}

@Test func contextRejectsPartialIdentifiers() {
    let line = String(repeating: " ", count: 390) + "class_name_extra"
    #expect(ScreenContext.terms(in: ["_class_name _useTaskStore 9class_name ＿class_name éclass_name", line]).isEmpty)
}

@Test func equalLengthAliasesUseLexicalOrder() {
    let pairs = [("New York", "NY"), ("York Ave", "YA")]
    for entries in [pairs, Array(pairs.reversed())] {
        let spelling = Spelling(dictionary: Dictionary(uniqueKeysWithValues: entries))
        #expect(spelling.apply(to: "New York Ave") == "NY Ave")
    }
}

@Test func consecutiveHonorificsKeepEachSurname() {
    for title in ["様", "氏", "先生", "さん"] {
        let hints = ScreenContext.terms(in: ["Meet 林\(title)渡邊\(title)鈴木\(title) User_ID"])
        #expect(hints == ["Meet", "渡邊", "鈴木", "User_ID"])
    }
    #expect(ScreenContext.terms(in: ["担当氏原様"]) == ["氏原"])
}

@Test func rejectedDictionaryPrefixDoesNotHideLaterMatch() {
    let words = "Chicago Go Go"
    #expect(Spelling(dictionary: ["go go": "GO"]).apply(to: words) == "Chicago GO")
}

@Test func overlappingLongerAliasDoesNotHideLaterMatch() {
    let spelling = Spelling(dictionary: ["Ready Go": "開始", "Go Go": "進め"])
    #expect(spelling.apply(to: "Ready Go Go Go") == "開始 進め")
}

@MainActor @Test func dictionaryEditPreservesOnlyExplicitReadings() {
    var draft = DictionaryView.Draft(original: "Nexroa", word: "Nexroa")
    draft.word = "Nexora"
    #expect(draft.reading.isEmpty)
    #expect(DictionaryView.Draft(original: "ネクソラ", word: "Nexora").reading == "ネクソラ")
}

@Test func katakanaAliasesRespectWordBoundaries() {
    let spelling = Spelling(dictionary: ["リニア": "Linear"])
    #expect(spelling.apply(to: "リニアで確認します。リニア・テスト") == "Linearで確認します。Linear・テスト")
    for word in ["リニアモーターカー", "ノンリニア", "リニアー", "ﾘﾆｱﾓｰﾀｰｶｰ"] {
        #expect(spelling.apply(to: word) == word)
    }
}
