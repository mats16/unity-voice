import AppKit
import NaturalLanguage
import ScreenCaptureKit
import Vision

extension Destination {
    enum Area: Equatable {
        case window
        case conversation(AXUIElement, CGRect)
    }

    enum ScreenTarget {
        case window
        case conversation(AXUIElement, CGRect?)

        var area: Area? {
            switch self {
            case .window: .window
            case let .conversation(list, rect): rect.map { .conversation(list, $0) }
            }
        }

        func sameConversation(as other: ScreenTarget?) -> Bool {
            guard case let .conversation(list, _) = self, case let .conversation(current, _) = other else { return false }
            return CFEqual(list, current)
        }
    }

    enum CaptureScope {
        case window, conversation

        static func resolve(bundle: String?, container: Container, url: URL?) -> Self? {
            if bundle == "com.tinyspeck.slackmacgap" { return .conversation }
            switch container {
            case .unknown: return nil
            case .window: return .window
            case .web:
                guard let host = url?.host?.lowercased(), !host.isEmpty else { return nil }
                if host == "app.slack.com" { return .conversation }
                guard host != "slack.com", !host.hasSuffix(".slack.com"), !host.hasSuffix(".slack.com.") else { return nil }
                return .window
            }
        }
    }

    var screenArea: Area? { screenTarget?.area }

    var screenTarget: ScreenTarget? {
        guard selection.units.isEmpty, isCurrent else { return nil }
        let parent = container
        let url = parent.webArea.flatMap { Self.attribute($0, kAXURLAttribute) as? URL }
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        guard let scope = CaptureScope.resolve(bundle: bundle, container: parent, url: url) else { return nil }
        if scope == .window { return .window }
        let kind = writingField
        guard [.thread, .channel, .dm].contains(kind) else { return nil }
        var node = field
        var footer: CGRect?
        var list: AXUIElement?
        for _ in 0..<20 {
            guard let value = Self.attribute(node, kAXParentAttribute),
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            node = value as! AXUIElement
            let classes = Self.attribute(node, "AXDOMClassList") as? [String] ?? []
            if kind == .thread {
                if classes.contains("p-threads_footer__input") { footer = Self.frame(of: node) }
                if Self.attribute(node, kAXRoleAttribute) as? String == kAXListRole { list = node }
                guard classes.contains("p-threads_flexpane_container") else { continue }
            } else {
                if classes.contains("p-workspace__input--message_pane") { footer = Self.frame(of: node) }
                guard classes.contains("p-file_drag_drop__container"), !classes.contains("p-threads_flexpane") else { continue }
                list = node
            }
            guard let list else { return nil }
            guard let footer, let pane = Self.frame(of: node), let messages = Self.frame(of: list),
                  let input = Self.frame(of: field) else { return .conversation(list, nil) }
            return .conversation(list, Self.conversation(pane: pane, list: messages, footer: footer, input: input))
        }
        return nil
    }

    nonisolated static func conversation(pane: CGRect, list: CGRect, footer: CGRect, input: CGRect) -> CGRect? {
        guard pane.contains(list), list.contains(footer), footer.contains(input),
              input.width > 1, input.height > 2, footer.minY > list.minY else { return nil }
        return CGRect(x: list.minX, y: list.minY, width: list.width, height: footer.minY - list.minY)
    }

    func visibleLines() async -> [String] {
        guard let area = screenArea else { return [] }
        return await visibleLines(in: area)
    }

    func visibleLines(in area: Area) async -> [String] {
        guard let (source, window, frame) = await captureImage(in: area) else { return [] }
        let lines = await Self.lines(in: source)
        return !Task.isCancelled && screenArea == area && Self.frame(of: window) == frame ? lines : []
    }

    func threadPNG(in area: Area) async -> Data? {
        guard case .conversation = area, writingField == .thread,
              let (image, _, _) = await captureImage(in: area), writingField == .thread, screenArea == area,
              !Task.isCancelled else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private func captureImage(in area: Area) async -> (CGImage, AXUIElement, CGRect)? {
        guard !Task.isCancelled, selection.units.isEmpty, CGPreflightScreenCaptureAccess(), screenArea == area,
              let value = Self.attribute(field, kAXWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let window = value as! AXUIElement
        guard let frame = Self.frame(of: window),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let index = Self.window(in: content.windows.map { ($0.owningApplication?.processID, $0.frame) },
                                      pid: pid, frame: frame),
              !Task.isCancelled, screenArea == area, Self.frame(of: window) == frame else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: content.windows[index])
        let configuration = SCStreamConfiguration()
        let limit: CGFloat = area == .window ? 2560 : 4096
        let scale = min(CGFloat(filter.pointPixelScale), limit / max(frame.width, frame.height))
        configuration.width = max(1, Int(frame.width * scale))
        configuration.height = max(1, Int(frame.height * scale))
        configuration.ignoreShadowsSingleWindow = true
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
              !Task.isCancelled, screenArea == area, Self.frame(of: window) == frame else { return nil }
        switch area {
        case .window: return (image, window, frame)
        case let .conversation(_, rect):
            guard let cropped = Self.crop(image, frame: frame, rect: rect) else { return nil }
            return (cropped, window, frame)
        }
    }

    nonisolated static func crop(_ image: CGImage, frame: CGRect, rect: CGRect) -> CGImage? {
        let bounded = frame.intersection(rect)
        guard !bounded.isEmpty, bounded != frame,
              rect.width - bounded.width <= frame.width.ulp,
              rect.height - bounded.height <= frame.height.ulp else { return nil }
        let local = bounded.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let pixels = local.applying(CGAffineTransform(scaleX: CGFloat(image.width) / frame.width,
                                                     y: CGFloat(image.height) / frame.height))
        guard pixels.width > 2, pixels.height > 2 else { return nil }
        return image.cropping(to: pixels.insetBy(dx: 1, dy: 1))
    }

    static func frame(of window: AXUIElement) -> CGRect? {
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
