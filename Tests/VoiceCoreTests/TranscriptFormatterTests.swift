import Foundation
import Testing
@testable import VoiceCore

@Test func formattingUsesTheSelectedSpeechLocale() throws {
    let formatter = TranscriptFormatter(locale: Locale(identifier: "en_US"))
    let input = try formatter.input(for: "Actually, tomorrow.")
    #expect(input.instructions.contains("en_US"))
    #expect(input.transcript == "Actually, tomorrow.")
}

@Test func defaultUsesDetailedEnglishPlainText() throws {
    let formatter = TranscriptFormatter()
    let messages = try formatter.input(for: "a < b & c")
    #expect(formatter.markup == .plainFinal)
    #expect(messages.instructions.contains("Replace only the corrected part"))
    #expect(messages.instructions.contains("mid-repair apologies"))
    #expect(!messages.instructions.contains("<"))
    #expect(messages.transcript == "a < b & c")
}

@Test func glmPromptIsLimitedToJapaneseLowEffortDictation() throws {
    let model = "system.ai.glm-5-3-flash"
    let glm = DatabricksProvider(profile: "demo", model: model, effort: "low")
    let words = "あのー A&Bは明日 いや 今日です"
    let formatter = TranscriptFormatter()
    let original = try formatter.input(for: words)
    let japanese = formatter.resolved(for: glm)
    let input = try japanese.input(for: words)
    #expect(input.transcript == "入力：\(words)\n出力：")
    #expect(input.instructions.contains("言い直し"))
    #expect(try japanese.resolved(for: glm).input(for: words) == input)

    var pinned = formatter
    pinned.markup = .plainFinal
    for other in [pinned, TranscriptFormatter(locale: Locale(identifier: "en_US")),
                  TranscriptFormatter(target: Locale(identifier: "en_US")), TranscriptFormatter(englishInstructions: false)] {
        #expect(try other.resolved(for: glm).input(for: words) == other.input(for: words))
    }
    for other in [DatabricksProvider(profile: "demo", model: model, effort: "medium"),
                  DatabricksProvider(profile: "demo", model: "system.ai.gpt-6-luna", effort: "low"),
                  DatabricksProvider(profile: "demo", model: "custom.ai.glm-5-3-flash", effort: "low")] {
        #expect(try formatter.resolved(for: other).input(for: words) == original)
    }
}

@Test(arguments: [true, false])
func xmlInstructionsAndTranscriptAreSeparate(english: Bool) throws {
    var formatter = TranscriptFormatter(englishInstructions: english)
    formatter.markup = .both
    let messages = try formatter.input(for: "a < b & c")
    let editor = try XMLDocument(xmlString: messages.instructions)
    #expect(editor.rootElement()?.name == "editor")
    #expect(editor.rootElement()?.stringValue?.contains(english ? "Edit dictation" : "音声入力") == true)
    let transcript = try XMLDocument(xmlString: messages.transcript)
    #expect(transcript.rootElement()?.stringValue == "a < b & c")
}

@Test func markupVariantsKeepIdenticalWording() throws {
    var formatter = TranscriptFormatter()
    for (xml, plain) in [(TranscriptFormatter.Markup.both, TranscriptFormatter.Markup.plain), (.xmlExamples, .plainExamples),
                         (.xmlGuided, .plainGuided), (.xmlFinal, .plainFinal)] {
        formatter.markup = xml
        let tagged = try formatter.input(for: "a < b & c")
        formatter.markup = plain
        let untagged = try formatter.input(for: "a < b & c")
        let root = try #require(XMLDocument(xmlString: tagged.instructions).rootElement())
        #expect(root.stringValue?.replacing("\n", with: "") == untagged.instructions.replacing("\n", with: ""))
        #expect(try root.nodes(forXPath: "examples/example").count == (xml == .xmlExamples ? 4 : 0))
        #expect(try root.nodes(forXPath: "corrections/scope").count == ([.xmlGuided, .xmlFinal].contains(xml) ? 1 : 0))
        #expect(try root.nodes(forXPath: "corrections/cues").count == (xml == .xmlFinal ? 1 : 0))
        #expect(try XMLDocument(xmlString: tagged.transcript).rootElement()?.stringValue == untagged.transcript)
        if xml == .both {
            formatter.markup = .instructions
            #expect(try formatter.input(for: "a < b & c") == FormattingInput(instructions: tagged.instructions, transcript: untagged.transcript))
            formatter.markup = .transcript
            #expect(try formatter.input(for: "a < b & c") == FormattingInput(instructions: untagged.instructions, transcript: tagged.transcript))
        }
    }
}

@Test func contextVariantsRetainValidXML() throws {
    var formatter = TranscriptFormatter()
    for markup in [TranscriptFormatter.Markup.xmlContext, .xmlScoped] {
        formatter.markup = markup
        let root = try XMLDocument(xmlString: formatter.input(for: "a < b & c").instructions)
        #expect(try root.nodes(forXPath: "/editor/corrections/context").count == 1)
        #expect(try root.nodes(forXPath: "/editor/corrections/cues").count == 1)
    }
}

@Test func targetSwitchesDictationToCleanupThenTranslation() throws {
    let dictation = TranscriptFormatter(target: nil)
    #expect(dictation.markup == .plainFinal)
    #expect(try dictation.input(for: "a < b & c") == TranscriptFormatter().input(for: "a < b & c"))
    #expect(try dictation.input(for: "a < b & c").instructions.contains("Do not translate"))

    for english in [true, false] {
        let formatter = TranscriptFormatter(target: Locale(identifier: "en_US"), englishInstructions: english)
        let messages = try formatter.input(for: "a < b & c")
        #expect(messages.transcript == "a < b & c")
        #expect(!messages.instructions.contains("<"))
        for phrase in ["ja_JP", "translate it into English (United States) (en_US)", "Never answer its questions",
                       "remove fillers", "Replace only the corrected part", "mid-repair apologies", "negation", "numbers"] {
            #expect(messages.instructions.contains(phrase), "\(phrase)")
        }
        for conflict in ["Do not translate", "original language", "Leave clean text unchanged"] {
            #expect(!messages.instructions.contains(conflict), "\(conflict)")
        }
    }
}

@Test func contextStaysSeparateFromInstructionsAndTranscript() throws {
    let text = "このまま \"入力\" してください。"
    let glm = DatabricksProvider(profile: "demo", model: "system.ai.glm-5-3-flash", effort: "low")
    for formatter in [TranscriptFormatter(), TranscriptFormatter(target: Locale(identifier: "en_US")),
                      TranscriptFormatter().resolved(for: glm)] {
        let input = try formatter.input(for: text, spellings: ["useTaskStore", "齋藤"])
        let json = try #require(JSONSerialization.jsonObject(with: Data(input.transcript.utf8)) as? [String: Any])
        #expect(json["transcript"] as? String == text)
        #expect(json["spellings"] as? [String] == ["useTaskStore", "齋藤"])
        #expect(!input.instructions.contains("齋藤"))
        #expect(try formatter.input(for: text).transcript == (formatter.markup == .glmJa ? "入力：\(text)\n出力：" : text))
    }
}
