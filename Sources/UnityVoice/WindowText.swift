import AppKit
import NaturalLanguage
import ScreenCaptureKit
import Vision

extension Destination {
    func visibleLines() async -> [String] {
        guard !Task.isCancelled, selection.units.isEmpty, CGPreflightScreenCaptureAccess(), isCurrent,
              let value = Self.attribute(field, kAXWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return [] }
        let window = value as! AXUIElement
        guard let frame = Self.frame(of: window),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let index = Self.window(in: content.windows.map { ($0.owningApplication?.processID, $0.frame) },
                                      pid: pid, frame: frame),
              !Task.isCancelled, isCurrent, Self.frame(of: window) == frame else { return [] }
        let filter = SCContentFilter(desktopIndependentWindow: content.windows[index])
        let configuration = SCStreamConfiguration()
        let scale = min(CGFloat(filter.pointPixelScale), 2560 / max(frame.width, frame.height))
        configuration.width = max(1, Int(frame.width * scale))
        configuration.height = max(1, Int(frame.height * scale))
        configuration.ignoreShadowsSingleWindow = true
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
              !Task.isCancelled, isCurrent, Self.frame(of: window) == frame else { return [] }
        let lines = await Self.lines(in: image)
        return Task.isCancelled ? [] : lines
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = attribute(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(window, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    nonisolated static func window(in windows: [(pid: pid_t?, frame: CGRect)], pid: pid_t, frame: CGRect) -> Int? {
        let matches = windows.indices.filter { windows[$0].pid == pid && windows[$0].frame == frame }
        return matches.count == 1 ? matches[0] : nil
    }

    @concurrent nonisolated static func lines(in image: CGImage) async -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLanguages = [Locale.Language(identifier: "ja-JP"), Locale.Language(identifier: "en-US")]
        guard let observations = try? await request.perform(on: image) else { return [] }
        return observations.compactMap { $0.topCandidates(1).first?.string }
    }
}

@MainActor
final class ScreenContext {
    private var task: Task<Void, Never>?
    private var spellings: [String] = []

    func start(read: @escaping @MainActor () async -> [String]) {
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let lines = await read()
            guard !Task.isCancelled else { return }
            self?.spellings = Self.terms(in: lines)
        }
    }

    func finish() -> [String] {
        defer { cancel() }
        return spellings
    }

    func cancel() {
        task?.cancel()
        task = nil
        spellings = []
    }

    nonisolated static func terms(in lines: [String]) -> [String] {
        var result: [String] = []
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.japanese)
        for line in lines.prefix(150) {
            guard !line.contains("@"), !line.contains("://"),
                  !line.contains(/(?i)password|secret|bearer|token|api[ _-]?key|パスワード|認証コード/) else { continue }
            let prefix = String(line.prefix(400))
            var candidates = prefix.matches(of: /[\p{Latin}\p{Nd}_＿]+|[ァ-ヶー]{3,}/).map(\.output)
            if prefix.contains(/さん|様|先生|氏/) {
                tokenizer.string = prefix
                let tokens = tokenizer.tokens(for: prefix.startIndex..<prefix.endIndex)
                for (range, title) in zip(tokens, tokens.dropFirst()) where range.upperBound == title.lowerBound {
                    let word = prefix[range]
                    if word.wholeMatch(of: /[\p{Han}々]{2,12}/) != nil,
                       prefix[title].wholeMatch(of: /さん|様|先生|氏/) != nil {
                        candidates.append(word)
                    }
                }
            }
            for candidate in candidates.sorted(by: { $0.startIndex < $1.startIndex }) {
                if candidate.endIndex == prefix.endIndex && line.utf8.count > prefix.utf8.count { continue }
                let word = String(candidate)
                guard word.count <= 36, !result.contains(word) else { continue }
                if word.first?.isIdentifier == true {
                    guard word.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]+/) != nil else { continue }
                    guard word.contains(where: \.isUppercase) || word.contains("_"),
                          !word.contains(where: \.isNumber) || word.wholeMatch(of: /[A-Za-z_]+[vV][0-9]{1,2}/) != nil else { continue }
                }
                result.append(word)
                if result.count == 48 { return result }
            }
        }
        return result
    }
}
