import AppKit
import Testing
@testable import UnityVoice
@testable import VoiceCore

@Test func fieldAndHostMustAgree() {
    let docs = URL(string: "https://docs.google.com/document/d/test/edit")
    let slack = URL(string: "https://app.slack.com/client/test")
    #expect(Destination.classify(bundle: nil, url: docs, labels: ["Document content"]) == .body)
    #expect(Destination.classify(bundle: nil, url: docs, labels: ["ドキュメントのコンテンツ"]) == .body)
    #expect(Destination.classify(bundle: nil, url: docs, labels: ["返信を入力"]) == .comment)
    #expect(Destination.classify(bundle: nil, url: docs, labels: ["Search"]) == .unknown)
    #expect(Destination.classify(bundle: nil, url: slack, labels: ["開発のスレッドに返信する"]) == .thread)
    #expect(Destination.classify(bundle: nil, url: slack, labels: ["スレッドに返信する へのメッセージ"]) == .unknown)
    #expect(Destination.classify(bundle: nil, url: slack, labels: ["Message #ops"]) == .channel)
    #expect(Destination.classify(bundle: nil, url: slack, labels: ["Message Alex"]) == .dm)
    #expect(Destination.classify(bundle: "com.tinyspeck.slackmacgap", url: nil, labels: ["スレッドに返信"]) == .thread)
    #expect(Destination.classify(bundle: nil, url: URL(string: "https://example.org"), labels: ["Comment"]) == .unknown)
    #expect(Destination.classify(bundle: nil, url: nil, labels: ["Message #ops"]) == .unknown)
}

@Test func japaneseSlackChecksTheConversationBeforeChoosingAStyle() {
    func field(_ label: String, _ title: String?) -> WritingField {
        Destination.classify(bundle: "com.tinyspeck.slackmacgap", url: nil, labels: [label], title: title)
    }
    #expect(field("ops へのメッセージ", "* ops（チャンネル） - Example - Slack") == .channel)
    #expect(field("Alex Lee へのメッセージ", "Alex Lee（DM） - Example - Slack") == .dm)
    #expect(field("ops へのメッセージ", "dev-ops（チャンネル） - Example - Slack") == .unknown)
    #expect(field("ops へのメッセージ", "Alex Lee（DM） - Example - Slack") == .unknown)
    #expect(field("ops へのメッセージ", nil) == .unknown)
}

@Test func onlyDictationInKnownFieldsUsesMarkdown() throws {
    var formatter = TranscriptFormatter()
    let base = try formatter.input(for: "確認します", spellings: ["Atlas"])
    formatter.field = .channel
    let rich = try formatter.input(for: "確認します", spellings: ["Atlas"])
    #expect(rich.instructions.contains("Markdown"))
    #expect(rich.instructions.contains(FormattingInput.literalSpans))
    #expect(!rich.instructions.contains("plain text"))
    let originalJSON = try #require(JSONSerialization.jsonObject(with: Data(base.transcript.utf8)) as? NSDictionary)
    let richJSON = try #require(JSONSerialization.jsonObject(with: Data(rich.transcript.utf8)) as? NSDictionary)
    #expect(richJSON == originalJSON)
    var translation = TranscriptFormatter(target: Locale(identifier: "en_US"))
    let original = try translation.input(for: "説明")
    translation.field = .body
    #expect(try translation.input(for: "説明") == original)
    let raw = "**重要**"
    #expect(HistoryItem.result(mode: .dictate, raw: raw, output: raw, field: .unknown).text == raw)
    #expect(HistoryItem.result(mode: .translate, raw: raw, output: raw, field: .body).html == nil)
    #expect(HistoryItem.result(mode: .dictate, raw: raw, output: nil, field: .body).text == raw)
}

@Test func formatBeforeInsertionAndCopy() throws {
    let markdown = "## 進捗\n- **確認中**\n- `a < b && c`\n\n3. <img src=x>\n4. 変更しない"
    let item = HistoryItem.result(mode: .dictate, raw: "進捗", output: markdown, field: .body)
    #expect(item.text == "進捗\n• 確認中\n• a < b && c\n\n3. <img src=x>\n4. 変更しない")
    let saved = try JSONDecoder().decode(HistoryItem.self, from: JSONEncoder().encode(item))
    let html = try #require(saved.html)
    #expect(html.contains("<h2>進捗</h2><ul><li><strong>確認中</strong></li>"))
    #expect(html.contains(">a &lt; b &amp;&amp; c</code></li></ul>"))
    #expect(html.contains("<ol start=\"3\"><li>&lt;img src=x&gt;</li><li>変更しない</li></ol>"))
    #expect(!html.contains("<img"))
    #expect(FormattedText(markdown: "**未完の記号 & C++").plain == "**未完の記号 & C++")
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
func renderScreensPasteFormats() throws {
    let sample = FormattedText(markdown: "## 予定\n- **`config.yaml` の確認**\n- `echo \"a  b\"`\n\n明日")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try #require(UnityVoice.App.copy(sample.plain, html: sample.html, to: board))
    let plain = NSTextView()
    plain.isRichText = false
    try #require(plain.readSelection(from: board))
    #expect(plain.string == sample.plain)
    let rich = NSTextView()
    rich.isRichText = true
    try #require(rich.readSelection(from: board, type: .html))
    #expect(rich.string.contains("echo \"a  b\""))
    #expect(!rich.string.contains("**"))
    for word in ["config.yaml", "確認"] {
        let range = (rich.string as NSString).range(of: word)
        try #require(range.location != NSNotFound)
        let font = try #require(rich.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    }
    let labels = FormattedText(markdown: "101. Build failed\n104. Deploy passed")
    try #require(UnityVoice.App.copy(labels.plain, html: labels.html, to: board))
    let pasted = NSTextView()
    pasted.isRichText = true
    try #require(pasted.readSelection(from: board, type: .html))
    #expect(pasted.string.trimmingCharacters(in: .newlines) == labels.plain)
    for mode in [Mode.dictate, .compose] {
        let item = HistoryItem.result(mode: mode, raw: "git status", output: "`git status`", field: .thread)
        #expect(item.text == item.raw && item.hasDistinctOriginal)
        try #require(UnityVoice.App.copy(item.raw, html: nil, to: board))
        #expect(board.string(forType: .string) == "git status" && board.data(forType: .html) == nil)
    }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
func renderScreensGeneratedFormats() throws {
    struct Sample: Decodable { let markdown: String }
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let rows = try String(contentsOf: root.appending(path: "Results/scene-writing.jsonl"), encoding: .utf8)
        .split(separator: "\n")
    try #require(rows.count == 16)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for (index, row) in rows.enumerated() {
        let sample = FormattedText(markdown: try JSONDecoder().decode(Sample.self, from: Data(row.utf8)).markdown)
        try #require(UnityVoice.App.copy(sample.plain, html: sample.html, to: board))
        let plain = NSTextView()
        plain.isRichText = false
        try #require(plain.readSelection(from: board))
        #expect(plain.string == sample.plain)
        #expect(!plain.string.contains(/## |\*\*|`/))
        let rich = NSTextView()
        rich.isRichText = true
        try #require(rich.readSelection(from: board, type: .html))
        for line in sample.plain.split(separator: "\n") {
            let content = line.replacing(/^(• |[0-9]+\. )/, with: "")
            #expect(rich.string.contains(content), "row \(index + 1) lost \(content)")
        }
    }
}

@Test func boldAndCodeCanOverlapWithoutParsingLiterals() {
    let text = FormattedText(markdown: "## **`config.yaml` の変更**\n**値は `🍎 x**2 < y`** と `**そのまま**`")
    #expect(text.plain == "config.yaml の変更\n値は 🍎 x**2 < y と **そのまま**")
    #expect(text.html.contains("<h2><strong><code style=\"white-space: pre-wrap\">config.yaml</code> の変更</strong></h2>"))
    #expect(text.html.contains("🍎 x**2 &lt; y</code></strong> と "))
    #expect(text.html.contains(">**そのまま**</code>"))
    let sql = FormattedText(markdown: "**``SELECT `name` FROM t``**")
    #expect(sql.plain == "SELECT `name` FROM t")
    #expect(sql.html.contains(">SELECT `name` FROM t</code></strong>"))
    let spelling = Spelling(dictionary: ["New York": "NY & **", "リニア": "Linear"])
    let mixed = FormattedText(markdown: "**`New` York** と **`リニア`モーターカー**", spelling: spelling)
    #expect(mixed.plain == "NY & ** と リニアモーターカー")
    #expect(mixed.html.contains("<strong>NY &amp; **</strong> と <strong><code"))
}

@Test func dictionaryMatchesVisibleWordsAcrossStyles() {
    let spelling = Spelling(dictionary: ["リニア": "Linear", "AI": "人工知能", "New York": "NY & **", "New": "NEW"])
    for (source, expected) in [
        ("**リニア**モーターカー", "リニアモーターカー"), ("ノン**リニア**", "ノンリニア"),
        ("**リニ**ア", "Linear"), ("m`AI`l", "mAIl"), ("**ＡＩ**bot", "ＡＩbot"),
        ("🍎 **リニア**で確認", "🍎 Linearで確認"), ("**New** York", "NY & **")
    ] {
        let result = FormattedText(markdown: source, spelling: spelling)
        #expect(result.plain == expected)
        #expect(result.plain == spelling.apply(to: FormattedText(markdown: source).plain))
    }
    let mixed = FormattedText(markdown: "🍎 **リニア**で **New** York と `AI`", spelling: spelling)
    #expect(mixed.plain == "🍎 Linearで NY & ** と 人工知能")
    #expect(mixed.html.contains("🍎 <strong>Linear</strong>で NY &amp; ** と <code"))
    #expect(mixed.html.contains(">人工知能</code>"))
}

@Test func dictionaryValuesRemainLiteralAfterHistoryReload() throws {
    let spelling = Spelling(dictionary: ["グロブ": "**/build/**", "タグ": "<img> & `x`"])
    for mode in [Mode.compose, .dictate] {
        let item = HistoryItem.result(mode: mode, raw: "グロブ", output: "グロブ\n**タグ**",
                                      field: .thread, spelling: spelling)
        let saved = try JSONDecoder().decode(HistoryItem.self, from: JSONEncoder().encode(item))
        #expect(saved.text == "**/build/**\n<img> & `x`")
        #expect(saved.html?.contains("<div>**/build/**</div><div><strong>&lt;img&gt; &amp; `x`</strong>") == true)
    }
    let plain = HistoryItem.result(mode: .translate, raw: "test", output: "グロブ", field: .unknown, spelling: spelling)
    #expect(plain.text == "**/build/**" && plain.html == nil)
}

@Test func markdownLineEndings() {
    let text = FormattedText(markdown: "## 進捗\r\n- 完了\r\n\r\n- 次回\r以上")
    #expect(text.plain == "進捗\n• 完了\n\n• 次回\n以上")
    #expect(text.html.contains("<h2>進捗</h2><ul><li>完了</li></ul><div><br></div><ul><li>次回</li></ul><div>以上</div>"))
}

@Test func numberedStepsShareOneSequencePerBlock() {
    let text = FormattedText(markdown: "1. 設定を開く\n1. 通知をオンにする\n\n3. A\n1. B\n- 例\n1. C")
    #expect(text.plain == "1. 設定を開く\n2. 通知をオンにする\n\n3. A\n4. B\n• 例\n1. C")
    #expect(text.html.contains("<ol start=\"1\"><li>設定を開く</li><li>通知をオンにする</li></ol>"))
    #expect(text.html.contains("<ol start=\"3\"><li>A</li><li>B</li></ol><ul><li>例</li></ul><ol start=\"1\"><li>C</li></ol>"))
}

@Test func numberedLabelsKeepExplicitValues() {
    for mode in [Mode.dictate, .compose] {
        let source = "101. **Build** failed\n104. Deploy passed\n\n1. A\n1. B"
        let item = HistoryItem.result(mode: mode, raw: "", output: source, field: .body)
        #expect(item.text == "101. Build failed\n104. Deploy passed\n\n1. A\n2. B")
        #expect(item.html?.contains("<div>101. <strong>Build</strong> failed</div><div>104. Deploy passed</div>") == true)
    }
    for labels in ["3. C\n1. A\n2. B", "7. A\n7. B", "003. X\n002. Y"] {
        let text = FormattedText(markdown: labels)
        #expect(text.plain == labels && !text.html.contains("<ol"))
    }
}

@Test func boldSpansStayPairedAcrossSeparators() {
    for separator in ["／", "/", "・", "｜", "、", "→", "—", "【済】", "✅"] {
        let result = FormattedText(markdown: "**調査**\(separator)**対応**は**明日**です。")
        #expect(result.plain == "調査\(separator)対応は明日です。")
        #expect(result.html.contains("<strong>調査</strong>\(separator)<strong>対応</strong>は<strong>明日</strong>です。"))
    }
    let mixed = FormattedText(markdown: "`a**b`**対応**は**明日**です。")
    #expect(mixed.html.contains("a**b</code><strong>対応</strong>は<strong>明日</strong>です。"))
    let labels = FormattedText(markdown: "【重要】**締切**（金曜）\n(Done)**Friday**2日前")
    #expect(labels.plain == "【重要】締切（金曜）\n(Done)Friday2日前")
    #expect(labels.html.contains("【重要】<strong>締切</strong>（金曜）"))
    #expect(labels.html.contains("(Done)<strong>Friday</strong>2日前"))
    for label in ["read-only", "GET/POST", "A+B"] {
        let api = FormattedText(markdown: "(API)**\(label)**(GET)")
        #expect(api.plain == "(API)\(label)(GET)")
        #expect(api.html.contains("(API)<strong>\(label)</strong>(GET)"))
    }
}

@Test func boldDelimitersPreserveLiteralOperators() {
    let expression = "2 ** 3 ** 2\n2**3 + 4**5\nx**2 + y**2\n(x)**2 + y**(z)\nα**2 + β**-2"
    let markdown = "\(expression)\n**A** と **太い 文字**"
    let text = FormattedText(markdown: markdown)
    #expect(text.plain == "\(expression)\nA と 太い 文字")
    for line in expression.split(separator: "\n") {
        #expect(text.html.contains("<div>\(line)</div>"))
    }
    #expect(text.html.contains("<strong>A</strong> と <strong>太い 文字</strong>"))
    #expect(FormattedText(markdown: "締切は**明日**です (**Friday**)").plain == "締切は明日です (Friday)")
    let mixed = FormattedText(markdown: "**締切**(金曜) `甲**2 + 乙**2`")
    #expect(mixed.plain == "締切(金曜) 甲**2 + 乙**2")
    #expect(mixed.html.contains("<strong>締切</strong>(金曜)"))
    #expect(mixed.html.contains(">甲**2 + 乙**2</code>"))
    let sum = FormattedText(markdown: "x**2 + y**2 - z**3 は**確認済み**")
    #expect(sum.html.contains("x**2 + y**2 - z**3 は<strong>確認済み</strong>"))
}
