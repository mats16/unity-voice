import Foundation
import RegexBuilder

// Interpret only the subset requested by WritingField. All other input stays literal.
struct FormattedText {
    private(set) var plain = ""
    private(set) var html = "<meta charset=\"utf-8\">"

    private static let bold = NSAttributedString.Key("bold")
    private static let code = NSAttributedString.Key("code")

    init(markdown: String, spelling: Spelling = Spelling(dictionary: [:])) {
        var list: String?
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let markers = lines.map { line in
            line.prefixMatch(of: /(0|[1-9][0-9]{0,8})\.[ ]/).flatMap { Int($0.1) }
        }
        var listEnd = 0
        var next = 1
        var numbered = false
        for (index, line) in lines.enumerated() {
            if index > 0 { plain += "\n" }
            if index >= listEnd, let start = markers[index] {
                next = start
                listEnd = markers[index...].firstIndex(of: nil) ?? lines.count
                let rest = (index + 1)..<listEnd
                // Rich editors can renumber arbitrary labels. Keep those blocks literal.
                numbered = rest.allSatisfy { markers[$0] == 1 }
                    || rest.allSatisfy { markers[$0] == start + $0 - index }
            }
            let kind = line.hasPrefix("- ") ? "ul" : index < listEnd && numbered ? "ol" : nil
            if list != kind {
                if let list { html += "</\(list)>" }
                if let kind {
                    html += kind == "ol" ? "<ol start=\"\(next)\">" : "<ul>"
                }
                list = kind
            }
            let tag: String
            let prefix: Int
            if kind == "ol", let marker = markers[index] {
                tag = "li"
                prefix = String(marker).count + 2
                plain += "\(next). "
                next += 1
            } else if kind == "ul" {
                tag = "li"
                prefix = 2
                plain += "• "
            } else if line.hasPrefix("## ") {
                tag = "h2"
                prefix = 3
            } else {
                tag = "div"
                prefix = 0
            }
            html += "<\(tag)>"
            if line.isEmpty { html += "<br>" }
            appendLine(line.dropFirst(prefix), spelling)
            html += "</\(tag)>"
        }
        if let list { html += "</\(list)>" }
        if plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            plain = spelling.apply(to: markdown)
            html = "<div>" + Self.escape(plain) + "</div>"
        }
    }

    private static func inline(_ source: String) -> NSMutableAttributedString {
        let content = NSMutableAttributedString(string: source)
        var delimiters: [NSRange] = []
        func mark(_ style: NSAttributedString.Key, _ range: NSRange, width: Int) {
            content.addAttribute(style, value: true, range: range)
            delimiters.append(NSRange(location: range.location, length: width))
            delimiters.append(NSRange(location: NSMaxRange(range) - width, length: width))
        }

        // Hide literal code from bold matching without changing any UTF-16 offsets.
        let mask = NSMutableString(string: source)
        var ticks = source.matches(of: /`+/)[...]
        while let start = ticks.popFirst() {
            guard let end = ticks.firstIndex(where: { $0.output == start.output }) else { continue }
            let range = NSRange(start.range.lowerBound..<ticks[end].range.upperBound, in: source)
            mark(code, range, width: start.output.count)
            mask.replaceCharacters(in: range, with: String(repeating: ".", count: range.length))
            ticks = ticks[(end + 1)...]
        }
        // Only protect simple powers outside code. Words like read-only can be bold labels.
        let power = Regex {
            /(?:\b[0-9]+|\b[\p{Latin}\p{Greek}]|\([\p{Latin}\p{Greek}]\))/
            "**"
            /[+-]?(?:[0-9]+|\([\p{Latin}\p{Greek}]\))/
        }
        let powers = Regex {
            power
            OneOrMore {
                /\s*[-+*\/]\s*/
                power
            }
        }
        let prose = (mask as String).replacing(powers) { $0.output.replacing("*", with: ".") }
        for match in prose.matches(of: /\*\*[^\s*](?:[^*]*[^\s*])?\*\*/) {
            mark(bold, NSRange(match.range, in: prose), width: 2)
        }
        for range in delimiters.sorted(by: { $0.location > $1.location }) {
            content.deleteCharacters(in: range)
        }
        return content
    }

    private mutating func appendLine(_ line: Substring, _ spelling: Spelling) {
        guard line.contains("`") || line.contains("**") else {
            let text = spelling.apply(to: String(line))
            plain += text
            html += Self.escape(text)
            return
        }
        let content = Self.inline(String(line))
        let original = content.string
        for edit in spelling.edits(in: original) {
            let range = NSRange(edit.range, in: original)
            var attributes: [NSAttributedString.Key: Any] = [:]
            for style in [Self.bold, Self.code] {
                var shared = NSRange()
                if let value = content.attribute(style, at: range.location, longestEffectiveRange: &shared, in: range),
                   shared == range { attributes[style] = value }
            }
            content.replaceCharacters(in: range, with: NSAttributedString(string: edit.word, attributes: attributes))
        }
        plain += content.string
        content.enumerateAttribute(Self.bold, in: NSRange(location: 0, length: content.length)) { bold, range, _ in
            if bold != nil { html += "<strong>" }
            content.enumerateAttribute(Self.code, in: range) { code, span, _ in
                let text = Self.escape(content.attributedSubstring(from: span).string)
                html += code == nil ? text : "<code style=\"white-space: pre-wrap\">" + text + "</code>"
            }
            if bold != nil { html += "</strong>" }
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }
}
