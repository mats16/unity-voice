import AppKit
import Testing
@testable import UnityVoice

struct WindowTextTests {
    let frame = CGRect(x: 100, y: 50, width: 800, height: 600)

    @Test func selectsOnlyExactWindowOfSamePID() {
        #expect(Destination.window(in: [(7, frame), (8, frame), (9, frame.offsetBy(dx: 1, dy: 0))],
                                   pid: 7, frame: frame) == 0)
        #expect(Destination.window(in: [(8, frame), (nil, frame)], pid: 7, frame: frame) == nil)
        #expect(Destination.window(in: [(7, frame.insetBy(dx: 1, dy: 1))], pid: 7, frame: frame) == nil)
        #expect(Destination.window(in: [(7, frame), (7, frame)], pid: 7, frame: frame) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_UI_DIR"] != nil))
    func recognizesJapaneseAndEnglish() async throws {
        let size = NSSize(width: 1200, height: 240)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 56), .foregroundColor: NSColor.black]
        ("Deep Context review" as NSString).draw(at: NSPoint(x: 40, y: 140), withAttributes: font)
        ("来週の会議資料" as NSString).draw(at: NSPoint(x: 40, y: 40), withAttributes: font)
        NSGraphicsContext.restoreGraphicsState()
        let lines = await Destination.lines(in: try #require(bitmap.cgImage))
        #expect(lines.contains { $0.contains("Deep Context") })
        #expect(lines.contains { $0.contains("会議資料") })
    }
}

@Test func onlyBoundedSpellingHintsLeaveTheWindow() {
    let lines = ["API_KEY = ABCDEFG", "useTaskStore 佐藤さん", "useTaskStore", "Email someone@host.test", "https://Example.com",
                 "明日までにすべて消してください", "Order1234", "aaa_BBB"]
    #expect(ScreenContext.terms(in: lines) == ["useTaskStore", "佐藤", "aaa_BBB"])
    #expect(ScreenContext.terms(in: ["findEntryV2 findEntryV12 findEntryV123"]) == ["findEntryV2", "findEntryV12"])
    let many = (1...60).map { "Product" + String(repeating: "a", count: $0 / 3) + ["X", "Y", "Z"][$0 % 3] }
    #expect(ScreenContext.terms(in: many).count == 48)
}

@MainActor @Test func lateContextIsDiscarded() async {
    let context = ScreenContext()
    var resume: CheckedContinuation<[String], Never>?
    context.start { await withCheckedContinuation { resume = $0 } }
    while resume == nil { await Task.yield() }
    #expect(context.finish().isEmpty)
    resume?.resume(returning: ["useTaskStore"])
    await Task.yield()
    #expect(context.finish().isEmpty)
}

@Test func slackContextExcludesOtherConversationsAndComposer() {
    let pane = CGRect(x: 800, y: 80, width: 450, height: 720)
    let list = CGRect(x: 800, y: 80, width: 450, height: 360)
    let footer = CGRect(x: 810, y: 330, width: 430, height: 100)
    let field = CGRect(x: 820, y: 340, width: 400, height: 40)
    let area = Destination.conversation(pane: pane, list: list, footer: footer, input: field)
    #expect(area == CGRect(x: 800, y: 80, width: 450, height: 250))
    #expect(Destination.conversation(pane: pane, list: list, footer: footer, input: field.offsetBy(dx: -700, dy: 0)) == nil)
    #expect(Destination.conversation(pane: pane, list: pane.union(.zero), footer: footer, input: field) == nil)
    #expect(Destination.conversation(pane: pane, list: list, footer: footer, input: CGRect(x: 820, y: 340, width: 1, height: 2)) == nil)
}

@MainActor @Test(arguments: [1.0, 1.5, 2.0])
func slackCropKeepsOnlyMessagePixels(scale: CGFloat) throws {
    let bitmap = try Painter.render(dark: false) { painter in
        painter.fill(0, 0, 1056, 640, .black)
        painter.fill(550, 80, 506, 400, .white)
    }
    let image = try #require(bitmap.cgImage)
    let frame = CGRect(x: -900, y: 50, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    let messages = CGRect(x: frame.minX + 550 / scale, y: frame.minY + 80 / scale,
                          width: 506 / scale, height: 400 / scale)
    let crop = try #require(Destination.crop(image, frame: frame, rect: messages))
    #expect(Destination.crop(image, frame: frame, rect: messages.offsetBy(dx: 0.01, dy: 0)) == nil)
    #expect(Destination.crop(image, frame: frame, rect: frame.insetBy(dx: -1, dy: -1)) == nil)
    #expect(crop.width >= 504 && crop.height >= 398)
    let pixels = NSBitmapImageRep(cgImage: crop)
    for column in [0, crop.width - 1] {
        for row in [0, crop.height - 1] {
            let color = try #require(pixels.colorAt(x: column, y: row)?.usingColorSpace(.deviceGray))
            #expect(color.whiteComponent > 0.99)
        }
    }
}

@MainActor @Test func unknownWebOriginsNeverAuthorizeWholeWindowOCR() {
    let web = Destination.Container.web(AXUIElementCreateApplication(getpid()))
    typealias Scope = Destination.CaptureScope
    #expect(Scope.resolve(bundle: nil, container: .unknown, url: nil) == nil)
    #expect(Scope.resolve(bundle: nil, container: web, url: nil) == nil)
    #expect(Scope.resolve(bundle: nil, container: web, url: URL(string: "about:blank")) == nil)
    #expect(Scope.resolve(bundle: nil, container: web, url: URL(string: "https://team.slack.com")) == nil)
    #expect(Scope.resolve(bundle: nil, container: web, url: URL(string: "https://APP.SLACK.COM/client")) == .conversation)
    #expect(Scope.resolve(bundle: "com.tinyspeck.slackmacgap", container: web, url: nil) == .conversation)
    #expect(Scope.resolve(bundle: nil, container: web, url: URL(string: "https://docs.google.com")) == .window)
    #expect(Scope.resolve(bundle: nil, container: .window, url: nil) == .window)
}

@MainActor @Test func movingConversationKeepsIdentityButInvalidatesCapture() {
    let list = AXUIElementCreateApplication(getpid())
    let rect = CGRect(x: 4, y: 20, width: 500, height: 300)
    let original = Destination.ScreenTarget.conversation(list, rect)
    let moved = Destination.ScreenTarget.conversation(list, rect.offsetBy(dx: 20, dy: 60))
    #expect(original.area != moved.area && original.sameConversation(as: moved))
    let noCrop = Destination.ScreenTarget.conversation(list, nil)
    #expect(noCrop.area == nil && noCrop.sameConversation(as: noCrop))
    #expect(noCrop.sameConversation(as: original) && original.sameConversation(as: noCrop))
    #expect(!noCrop.sameConversation(as: .conversation(AXUIElementCreateSystemWide(), nil)))
    #expect(!original.sameConversation(as: .conversation(AXUIElementCreateSystemWide(), rect)))
    #expect(!original.sameConversation(as: .window))
    #expect(!original.sameConversation(as: nil))
}
