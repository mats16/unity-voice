import AppKit
import ScreenCaptureKit
import Testing
import Vision
@testable import UnityVoice
@testable import VoiceCore

// Only report counts. This local check has no file output or model client.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_LOCAL_SLACK"] == "1"))
func measureLocalSlackWindow() async throws {
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.tinyspeck.slackmacgap",
          CGPreflightScreenCaptureAccess(), let destination = Destination.capture(), destination.selection.units.isEmpty,
          let value = Destination.attribute(destination.field, kAXWindowAttribute),
          CFGetTypeID(value) == AXUIElementGetTypeID(), let frame = Destination.frame(of: value as! AXUIElement)
    else { throw VoiceError("Focus an empty Slack composer with screen capture enabled.") }
    guard destination.writingField == .thread, case let .conversation(list, area) = destination.screenArea else {
        try #require(destination.writingField == .channel || destination.writingField == .dm)
        let target = try #require(destination.screenArea)
        let omitted = await destination.threadPNG(in: target) == nil
        #expect(omitted)
        print("SLACK field=\(destination.writingField.rawValue) imageOmitted=\(omitted)")
        return
    }
    let windows = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows
    guard let i = Destination.window(in: windows.map { ($0.owningApplication?.processID, $0.frame) },
        pid: destination.pid, frame: frame), destination.screenArea == .conversation(list, area) else { throw VoiceError("Window changed") }
    let filter = SCContentFilter(desktopIndependentWindow: windows[i])
    let config = SCStreamConfiguration()
    config.ignoreShadowsSingleWindow = true
    config.showsCursor = false
    let scale = min(CGFloat(filter.pointPixelScale), 4096 / max(frame.width, frame.height))
    config.width = Int(frame.width * scale)
    config.height = Int(frame.height * scale)
    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    let local = area.offsetBy(dx: -frame.minX, dy: -frame.minY)
    let pixels = local.applying(CGAffineTransform(scaleX: CGFloat(image.width) / frame.width, y: CGFloat(image.height) / frame.height))
    guard destination.screenArea == .conversation(list, area), let crop = image.cropping(to: pixels) else { throw VoiceError("Pane changed") }
    var recognition = RecognizeTextRequest()
    recognition.recognitionLanguages = [Locale.Language(identifier: "ja-JP"), Locale.Language(identifier: "en-US")]
    let observations = try await recognition.perform(on: crop)
    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
    let size = CGSize(width: crop.width, height: crop.height)
    let margins = observations.map { observation in
        let box = observation.boundingBox.toImageCoordinates(size)
        return min(box.minX, box.minY, size.width - box.maxX, size.height - box.maxY)
    }
    let margin = try #require(margins.min())
    let target = Destination.Area.conversation(list, area)
    let png = try #require(await destination.threadPNG(in: target))
    let decoded = try #require(NSBitmapImageRep(data: png)?.cgImage)
    let expected = try #require(Destination.crop(image, frame: frame, rect: area))
    #expect(decoded.width == expected.width && decoded.height == expected.height)
    let samePNG = NSBitmapImageRep(cgImage: expected).representation(using: .png, properties: [:]) == png
    let actual = await Destination.lines(in: decoded)
    #expect(!actual.isEmpty)
    let sameText = lines.joined().filter { !$0.isWhitespace } == actual.joined().filter { !$0.isWhitespace }
    let insetLines = await Destination.lines(in: expected)
    let sameInset = insetLines == actual
    let moved = Destination.Area.conversation(list, area.offsetBy(dx: 1, dy: 0))
    let rejected = await destination.threadPNG(in: moved) == nil
    #expect(rejected)
    let scoped = Set(ScreenContext.terms(in: lines))
    let whole = Set(ScreenContext.terms(in: await Destination.lines(in: image)))
    guard destination.screenArea == .conversation(list, area) else { throw VoiceError("Focus changed") }
    print("SLACK field=thread window=\(image.width)x\(image.height) crop=\(crop.width)x\(crop.height) png=\(decoded.width)x\(decoded.height)",
          "lines=\(lines.count) production=\(actual.count) margin=\(Int(margin)) sameText=\(sameText) sameInset=\(sameInset)",
          "samePNG=\(samePNG) movedRejected=\(rejected) hints=\(scoped.count) whole=\(whole.count) common=\(scoped.intersection(whole).count)")
}
