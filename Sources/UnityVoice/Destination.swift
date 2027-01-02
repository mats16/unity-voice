import AppKit
import Carbon.HIToolbox

@MainActor
struct Destination {
    let field: AXUIElement
    struct Selection: Equatable {
        let location: Int
        let units: [UInt16]

        init?(range: CFRange, text: String?) {
            guard range.location >= 0, let value = range.length == 0 ? "" : text,
                  value.utf16.count == range.length else { return nil }
            location = range.location
            units = Array(value.utf16)
        }
    }

    let selection: Selection
    let pid: pid_t

    static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    static func capture() -> Self? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != getpid(),
              let focused = attribute(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let field = focused as! AXUIElement
        guard let role = attribute(field, kAXRoleAttribute) as? String,
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              attribute(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              let range = attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(range) == AXValueGetTypeID() else { return nil }
        var offsets = CFRange()
        guard AXValueGetValue(range as! AXValue, .cfRange, &offsets),
              let selection = Selection(range: offsets, text: offsets.length == 0 ? nil :
                attribute(field, kAXSelectedTextAttribute) as? String) else { return nil }
        return Self(field: field, selection: selection, pid: pid)
    }

    enum Insertion { case inserted, unavailable, unconfirmed }

    var isCurrent: Bool {
        guard let now = Self.capture() else { return false }
        return now.pid == pid && CFEqual(now.field, field) && now.selection == selection
    }

    var isWebField: Bool {
        // Chromium also exposes DOM attributes on its native address bar.
        var element = field
        var visited = Set<AXUIElement>()
        while visited.insert(element).inserted,
              let parent = Self.attribute(element, kAXParentAttribute),
              CFGetTypeID(parent) == AXUIElementGetTypeID() {
            element = parent as! AXUIElement
            let role = Self.attribute(element, kAXRoleAttribute) as? String
            if role == "AXWebArea" { return true }
            if role == kAXWindowRole { break }
        }
        return false
    }

    func insert(_ text: String) async -> Insertion {
        var writable = DarwinBoolean(false)
        let key = kAXSelectedTextAttribute as CFString
        guard AXUIElementIsAttributeSettable(field, key, &writable) == .success, writable.boolValue else { return .unavailable }
        // WebKit and Chromium can accept AXSelectedText writes without changing the editor.
        var events: (down: CGEvent, up: CGEvent)?
        if isWebField {
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0xff, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0xff, keyDown: false) else { return .unavailable }
            down.flags = []
            up.flags = []
            let units = Array(text.utf16)
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            events = (down, up)
        }
        guard isCurrent else { return .unavailable }
        if let events {
            events.down.postToPid(pid)
            events.up.postToPid(pid)
        } else if AXUIElementSetAttributeValue(field, key, text as CFString) != .success {
            return .unconfirmed
        }

        let end = selection.location + text.utf16.count
        for _ in 0..<(events == nil ? 1 : 8) {
            if events != nil { try? await Task.sleep(for: .milliseconds(25)) }
            guard !Task.isCancelled, let after = Self.capture(), after.pid == pid,
                  CFEqual(after.field, field) else { return .unconfirmed }
            if after.selection.location == end && after.selection.units.isEmpty { return .inserted }
        }
        return .unconfirmed
    }
}

@MainActor
struct PracticeDestination {
    private let field: NSTextView
    private let selection: Destination.Selection

    init?(_ window: NSWindow) {
        guard window.isKeyWindow, let field = window.firstResponder as? NSTextView,
              field.isEditable, !field.isFieldEditor, !field.hasMarkedText(),
              field.selectedRanges.count == 1 else { return nil }
        let range = field.selectedRange()
        guard let selection = Destination.Selection(range: CFRange(location: range.location, length: range.length),
                                                     text: (field.string as NSString).substring(with: range)) else { return nil }
        self.field = field
        self.selection = selection
    }

    func insert(_ text: String) -> Bool {
        guard let window = field.window, let now = Self(window),
              now.field === field, now.selection == selection else { return false }
        field.insertText(text, replacementRange: field.selectedRange())
        return true
    }
}
