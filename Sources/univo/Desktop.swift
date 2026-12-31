import AppKit
import Carbon.HIToolbox

@MainActor
struct Destination {
    private let field: AXUIElement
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

    private let selection: Selection
    private let pid: pid_t

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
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

    func insert(_ text: String) -> Insertion {
        var writable = DarwinBoolean(false)
        let key = kAXSelectedTextAttribute as CFString
        guard AXUIElementIsAttributeSettable(field, key, &writable) == .success, writable.boolValue else { return .unavailable }
        guard let now = Self.capture(), now.pid == pid, CFEqual(now.field, field),
              now.selection == selection else { return .unavailable }
        guard AXUIElementSetAttributeValue(field, key, text as CFString) == .success,
              let after = Self.capture(), after.pid == pid, CFEqual(after.field, field),
              after.selection.location == selection.location + text.utf16.count,
              after.selection.units.isEmpty else { return .unconfirmed }
        return .inserted
    }
}

enum Mode: CaseIterable {
    case dictate, translate

    var title: String { self == .dictate ? "音声入力" : "翻訳" }
}
