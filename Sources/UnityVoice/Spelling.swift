import Foundation

struct Spelling {
    private let dictionary: [String: String]
    private var visible: [String: Set<String>] = [:]

    init(dictionary: [String: String] = [:], terms: [String] = []) {
        self.dictionary = dictionary
        for word in terms {
            if word.wholeMatch(of: /[\p{Han}々]+/) != nil, let (_, reading) = Self.name(in: word[...]) {
                visible[reading, default: []].insert(word)
            } else if word.dropFirst().contains(where: \.isUppercase) || word.contains("_") {
                visible[Self.key(word), default: []].insert(word)
            }
        }
    }

    static func name(in text: Substring) -> (word: Substring, reading: String)? {
        let string = String(text)
        let range = CFRange(location: 0, length: string.utf16.count)
        guard range.length > 0, let tokenizer = CFStringTokenizerCreate(nil, string as CFString, range,
            kCFStringTokenizerUnitWord, Locale(identifier: "ja_JP") as CFLocale),
              !CFStringTokenizerGoToTokenAtIndex(tokenizer, range.length - 1).isEmpty,
              let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
        else { return nil }
        let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
        guard token.location >= 0, token.location + token.length == range.length else { return nil }
        let word = text.suffix(string[String.Index(utf16Offset: token.location, in: string)...].count)
        guard word.count >= 2 else { return nil }
        return (word, "ja:" + latin)
    }

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .filter { !$0.isWhitespace && $0 != "_" }
    }

    func apply(to text: String, spoken: String) -> String {
        guard !dictionary.isEmpty || !visible.isEmpty else { return text }
        var edits: [(range: Range<String.Index>, word: String)] = []
        func add(_ range: Range<String.Index>, _ word: String) {
            if !edits.contains(where: { $0.range.overlaps(range) }) { edits.append((range, word)) }
        }
        for (alias, word) in dictionary.sorted(by: { $0.key.count > $1.key.count }) where !alias.isEmpty {
            var start = text.startIndex
            while start < text.endIndex, let range = text.range(of: alias, options: [.caseInsensitive, .widthInsensitive],
                                                                 range: start..<text.endIndex) {
                start = range.upperBound
                if alias.first?.isASCII == true, text[..<range.lowerBound].last?.isIdentifier == true { continue }
                if alias.last?.isASCII == true, text[range.upperBound...].first?.isIdentifier == true { continue }
                add(range, word)
            }
        }
        var terms = visible
        for (alias, word) in dictionary where alias.allSatisfy({ $0.isIdentifier || $0 == " " }) {
            terms[Self.key(alias)] = [word]
        }
        let speech = Self.key(spoken)
        for match in text.matches(of: /([ぁ-んァ-ヶー々\p{Han}]{2,12})(?:さん|様|先生|氏)/) {
            if let (name, reading) = Self.name(in: match.1), let choices = terms[reading], choices.count == 1,
               let word = choices.first, spoken.contains(name) {
                add(name.startIndex..<name.endIndex, word)
            }
        }
        let tokens = text.matches(of: /[A-Za-z0-9_]+/)
        for i in tokens.indices {
            for j in (i...min(i + 5, tokens.count - 1)).reversed() {
                let range = tokens[i].range.lowerBound..<tokens[j].range.upperBound
                let fragment = text[range]
                guard fragment.allSatisfy({ $0.isIdentifier || $0 == " " }) else { continue }
                let key = Self.key(String(fragment))
                guard !key.isEmpty, let choices = terms[key], choices.count == 1, let word = choices.first,
                      speech.contains(key) else { continue }
                add(range, word)
                break
            }
        }
        var result = text
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            result.replaceSubrange(edit.range, with: edit.word)
        }
        return result
    }
}

private extension Character {
    var isIdentifier: Bool { isASCII && (isLetter || isNumber || self == "_") }
}
