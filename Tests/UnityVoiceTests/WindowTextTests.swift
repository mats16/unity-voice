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
