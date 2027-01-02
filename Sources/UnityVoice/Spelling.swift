import Foundation

struct Spelling {
    let dictionary: [String: String]

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    func apply(to text: String) -> String {
        var result = text
        for edit in edits(in: text) {
            result.replaceSubrange(edit.range, with: edit.word)
        }
        return result
    }

    // Apply from the end so earlier ranges still refer to the original text.
    func edits(in text: String) -> [(range: Range<String.Index>, word: String)] {
        guard !dictionary.isEmpty else { return [] }
        var edits: [(range: Range<String.Index>, word: String)] = []
        for (alias, word) in dictionary.sorted(by: {
            $0.key.count == $1.key.count ? $0.key < $1.key : $0.key.count > $1.key.count
        }) where !alias.isEmpty {
            var start = text.startIndex
            while start < text.endIndex, let range = text.range(of: alias, options: [.caseInsensitive, .widthInsensitive],
                                                                 range: start..<text.endIndex) {
                start = text.index(after: range.lowerBound)
                if let left = text[..<range.lowerBound].last, alias.first?.sharesWord(with: left) == true { continue }
                if let right = text[range.upperBound...].first, alias.last?.sharesWord(with: right) == true { continue }
                if edits.contains(where: { $0.range.overlaps(range) }) { continue }
                edits.append((range, word))
                start = range.upperBound
            }
        }
        return edits.sorted { $0.range.lowerBound > $1.range.lowerBound }
    }
}

extension Character {
    fileprivate func sharesWord(with neighbor: Character) -> Bool {
        if isIdentifier { return neighbor.isIdentifier }
        return isKatakana && neighbor.isKatakana
    }

    private var isKatakana: Bool {
        String(self).wholeMatch(of: /[\p{sc=Katakana}ーｰ]/) != nil
    }

    var isIdentifier: Bool {
        if isASCII { return isLetter || isNumber || self == "_" }
        return String(self).wholeMatch(of: /[\p{Latin}\p{Nd}＿]/) != nil
    }
}
