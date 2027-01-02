import Foundation

struct Spelling {
    let dictionary: [String: String]

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    func apply(to text: String) -> String {
        guard !dictionary.isEmpty else { return text }
        var edits: [(range: Range<String.Index>, word: String)] = []
        for (alias, word) in dictionary.sorted(by: {
            $0.key.count == $1.key.count ? $0.key < $1.key : $0.key.count > $1.key.count
        }) where !alias.isEmpty {
            var start = text.startIndex
            while start < text.endIndex, let range = text.range(of: alias, options: [.caseInsensitive, .widthInsensitive],
                                                                 range: start..<text.endIndex) {
                start = text.index(after: range.lowerBound)
                if alias.first?.isIdentifier == true, text[..<range.lowerBound].last?.isIdentifier == true { continue }
                if alias.last?.isIdentifier == true, text[range.upperBound...].first?.isIdentifier == true { continue }
                if edits.contains(where: { $0.range.overlaps(range) }) { continue }
                edits.append((range, word))
                start = range.upperBound
            }
        }
        var result = text
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            result.replaceSubrange(edit.range, with: edit.word)
        }
        return result
    }
}

extension Character {
    var isIdentifier: Bool {
        if isASCII { return isLetter || isNumber || self == "_" }
        return String(self).wholeMatch(of: /[\p{Latin}\p{Nd}＿]/) != nil
    }
}
