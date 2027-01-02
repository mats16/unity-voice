import AppKit
import Carbon.HIToolbox

enum ShortcutStyle: String, CaseIterable {
    case fn, capsLock

    var title: String { self == .fn ? "Fn" : "Caps Lock" }

    static func initial(saved: String?) -> Self {
        saved.flatMap(Self.init) ?? .fn
    }

    func keys(for mode: Mode) -> [String] {
        if mode == .compose { return self == .fn ? ["Fn", "Space"] : [] }
        if mode == .dictate { return [title] }
        return self == .capsLock ? ["⇧ Shift", title] : [title, "⇧ Shift"]
    }
}

struct ModifierTap {
    enum Action: Equatable { case pass, consume, trigger(Mode) }

    // Globe may send keyDown/up (179) alongside Fn flagsChanged (63).
    static let globe = 179
    private var held: Set<Int> = []
    private var pending: Mode?
    private var consumingSpace = false
    private var capsLock: Bool?

    mutating func handle(_ type: CGEventType, key: Int, flags: CGEventFlags, style: ShortcutStyle, repeating: Bool = false) -> Action {
        if key == kVK_Space, consumingSpace {
            if type == .keyUp { consumingSpace = false }
            return .consume
        }
        let shift = flags.contains(.maskShift)
        let other = !flags.intersection([.maskControl, .maskAlternate, .maskCommand]).isEmpty
        if style == .capsLock, key == kVK_CapsLock {
            let previous = capsLock
            if type == .flagsChanged { capsLock = flags.contains(.maskAlphaShift) }
            guard !other, !flags.contains(.maskSecondaryFn) else { return .pass }
            if type == .keyUp || (type == .flagsChanged && previous == capsLock) { return .consume }
            return .trigger(shift ? .translate : .dictate)
        }
        guard style == .fn else { return .pass }
        switch key {
        case kVK_Function, Self.globe:
            let down = type == .flagsChanged ? flags.contains(.maskSecondaryFn) : type == .keyDown
            if down {
                guard !other || !held.isEmpty else { return .pass }
                if held.isEmpty { pending = shift ? .translate : .dictate }
                held.insert(key)
                return .consume
            }
            guard held.remove(key) != nil else { return .pass }
            defer { pending = nil }
            guard !other, let pending else { return .consume }
            return .trigger(shift ? .translate : pending)
        case kVK_Space where type == .keyDown && !repeating && (pending == .dictate || pending == .compose) && !shift && !other:
            consumingSpace = true
            pending = .compose
            return .consume
        case kVK_Shift, kVK_RightShift:
            if shift, pending != nil { pending = pending == .compose ? nil : .translate }
        default:
            if type != .keyUp { pending = nil }
        }
        return .pass
    }

    mutating func cancelChord() { pending = nil }
}

@MainActor
final class ModifierKeys {
    enum State { case needsPermission, unavailable, ready }
    private var port: CFMachPort?
    private var tap = ModifierTap()

    func configure(trusted: Bool) -> State {
        tap = ModifierTap()
        guard trusted else {
            if let port { CFMachPortInvalidate(port) }
            port = nil
            return .needsPermission
        }
        if let port, CFMachPortIsValid(port) {
            CGEvent.tapEnable(tap: port, enable: true)
            return .ready
        }
        // Catch Globe before input-source switching. Pass unrelated events through unchanged.
        let mask = CGEventMask(1) << CGEventType.flagsChanged.rawValue
                 | CGEventMask(1) << CGEventType.keyDown.rawValue
                 | CGEventMask(1) << CGEventType.keyUp.rawValue
                 | CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        let callback: CGEventTapCallBack = { _, type, event, _ in
            let consume = MainActor.assumeIsolated {
                guard let app = NSApp.delegate as? App, app.modifierState == .ready else { return false }
                switch app.modifierKeys.handle(type, event, style: app.shortcutStyle) {
                case .pass: return false
                case .consume: return true
                case .trigger(let mode):
                    DispatchQueue.main.async { app.hotKeyPressed(mode) }
                    return true
                }
            }
            return consume ? nil : Unmanaged.passUnretained(event)
        }
        func create(_ location: CGEventTapLocation) -> CFMachPort? {
            CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap,
                              eventsOfInterest: mask, callback: callback, userInfo: nil)
        }
        guard let port = create(.cghidEventTap) ?? create(.cgSessionEventTap) else { return .unavailable }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return .unavailable
        }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return .ready
    }

    private func handle(_ type: CGEventType, _ event: CGEvent, style: ShortcutStyle) -> ModifierTap.Action {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            tap = ModifierTap()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return .pass
        }
        guard !IsSecureEventInputEnabled() else { tap = ModifierTap(); return .pass }
        if type.rawValue == NSEvent.EventType.systemDefined.rawValue {
            if NSEvent(cgEvent: event)?.subtype.rawValue == 8 { tap.cancelChord() }
            return .pass
        }
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let repeating = type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if repeating {
            if style == .fn && (key == kVK_Function || key == ModifierTap.globe) { return .consume }
            if style == .capsLock && key == kVK_CapsLock { return .consume }
        }
        return tap.handle(type, key: key, flags: event.flags, style: style, repeating: repeating)
    }
}
