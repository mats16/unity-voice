import AppKit
import ScreenCaptureKit
import Testing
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
        print("SLACK field=\(destination.writingField.rawValue) crop=none")
        #expect(destination.writingField == .channel || destination.writingField == .dm)
        return
    }
    let windows = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows
    guard frame.contains(area), let i = Destination.window(in: windows.map { ($0.owningApplication?.processID, $0.frame) },
        pid: destination.pid, frame: frame), destination.screenArea == .conversation(list, area) else { throw VoiceError("Window changed") }
    let filter = SCContentFilter(desktopIndependentWindow: windows[i])
    let config = SCStreamConfiguration()
    config.ignoreShadowsSingleWindow = true
    config.showsCursor = false
    config.width = Int(frame.width * CGFloat(filter.pointPixelScale))
    config.height = Int(frame.height * CGFloat(filter.pointPixelScale))
    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    let local = area.offsetBy(dx: -frame.minX, dy: -frame.minY)
    let pixels = local.applying(CGAffineTransform(scaleX: CGFloat(image.width) / frame.width, y: CGFloat(image.height) / frame.height))
    guard destination.screenArea == .conversation(list, area), let crop = image.cropping(to: pixels) else { throw VoiceError("Pane changed") }
    let lines = await Destination.lines(in: crop)
    let actual = await destination.visibleLines(in: .conversation(list, area))
    #expect(!actual.isEmpty)
    let scoped = Set(ScreenContext.terms(in: lines))
    let whole = Set(ScreenContext.terms(in: await Destination.lines(in: image)))
    guard destination.screenArea == .conversation(list, area) else { throw VoiceError("Focus changed") }
    print("SLACK field=thread window=\(image.width)x\(image.height) crop=\(crop.width)x\(crop.height) lines=\(lines.count) production=\(actual.count) hints=\(scoped.count) whole=\(whole.count) common=\(scoped.intersection(whole).count)")
    #expect(!lines.isEmpty)
}
