import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import UnityVoice

@Test func shortcutsMigrateToFnUnlessCapsLockWasSelected() {
    #expect(ShortcutStyle.initial(saved: nil) == .fn)
    #expect(ShortcutStyle.initial(saved: "combination") == .fn)
    #expect(ShortcutStyle.initial(saved: "capsLock") == .capsLock)
}

@MainActor @Test func shortcutsStayVisibleWhileWaitingForAccess() {
    _ = NSApplication.shared
    let app = UnityVoice.App()
    app.shortcutStyle = .fn
    app.trusted = false
    app.modifierState = app.modifierKeys.configure(trusted: false)
    #expect(app.modifierState == .needsPermission)
    #expect(app.shortcutStyle.keys(for: .dictate) == ["Fn"])
    #expect(app.shortcutStyle.keys(for: .translate) == ["Fn", "⇧ Shift"])
    let view = NSHostingView(rootView: SettingsView(app: app))
    #expect(view.fittingSize == NSSize(width: 940, height: 640))
    app.shortcutStyle = .capsLock
    #expect(app.shortcutStyle.keys(for: .dictate) == ["Caps Lock"])
    #expect(app.shortcutStyle.keys(for: .translate) == ["⇧ Shift", "Caps Lock"])
}

@Test func fnConsumesBothEdgesAndAcceptsEitherShiftOrder() {
    var tap = ModifierTap()
    func event(_ key: Int, _ flags: CGEventFlags) -> ModifierTap.Action {
        tap.handle(.flagsChanged, key: key, flags: flags, style: .fn)
    }
    #expect(event(kVK_Function, []) == .pass)
    #expect(event(kVK_Function, .maskSecondaryFn) == .consume)
    #expect(event(kVK_Function, .maskSecondaryFn) == .consume)
    #expect(event(kVK_Function, []) == .trigger(.dictate))
    #expect(event(kVK_Function, []) == .pass)
    for shift in [kVK_Shift, kVK_RightShift] {
        #expect(event(shift, .maskShift) == .pass)
        #expect(event(kVK_Function, [.maskSecondaryFn, .maskShift]) == .consume)
        #expect(event(kVK_Function, .maskShift) == .trigger(.translate))
        #expect(event(shift, []) == .pass)
        #expect(event(kVK_Function, .maskSecondaryFn) == .consume)
        #expect(event(shift, [.maskSecondaryFn, .maskShift]) == .pass)
        #expect(event(shift, .maskSecondaryFn) == .pass)
        #expect(event(kVK_Function, []) == .trigger(.translate))
    }
}

@Test func globeWorksAloneAndDoesNotDoubleTriggerWithFn() {
    var tap = ModifierTap()
    func event(_ type: CGEventType, _ key: Int, _ flags: CGEventFlags = []) -> ModifierTap.Action {
        tap.handle(type, key: key, flags: flags, style: .fn)
    }
    #expect(event(.keyDown, 179) == .consume)
    #expect(event(.keyUp, 179) == .trigger(.dictate))
    #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
    #expect(event(.keyDown, 179) == .consume)
    #expect(event(.keyUp, 179) == .trigger(.dictate))
    #expect(event(.flagsChanged, kVK_Function) == .consume)
    #expect(event(.keyDown, 179, .maskShift) == .consume)
    #expect(event(.flagsChanged, kVK_Function, [.maskSecondaryFn, .maskShift]) == .consume)
    #expect(event(.flagsChanged, kVK_Function) == .trigger(.translate))
    #expect(event(.keyUp, 179) == .consume)
}

@Test func fnLeavesOtherShortcutsAlone() {
    var tap = ModifierTap()
    func event(_ type: CGEventType, _ key: Int, _ flags: CGEventFlags = []) -> ModifierTap.Action {
        tap.handle(type, key: key, flags: flags, style: .fn)
    }
    #expect(event(.flagsChanged, kVK_Function, [.maskControl, .maskSecondaryFn]) == .pass)
    #expect(event(.flagsChanged, kVK_Function) == .pass)
    for key in [kVK_RightArrow, kVK_F1] {
        #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
        #expect(event(.keyDown, key, .maskSecondaryFn) == .pass)
        #expect(event(.keyUp, key, .maskSecondaryFn) == .pass)
        #expect(event(.flagsChanged, kVK_Function) == .consume)
    }
    #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
    #expect(event(.flagsChanged, kVK_Command, [.maskSecondaryFn, .maskCommand]) == .pass)
    #expect(event(.flagsChanged, kVK_Command, .maskSecondaryFn) == .pass)
    #expect(event(.flagsChanged, kVK_Function) == .consume)
    #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
    tap.cancelChord()
    #expect(event(.flagsChanged, kVK_Function) == .consume)
}

@Test func capsLockHandlesStateChangesAndLeavesGlobeAlone() {
    var tap = ModifierTap()
    func event(_ flags: CGEventFlags) -> ModifierTap.Action {
        tap.handle(.flagsChanged, key: kVK_CapsLock, flags: flags, style: .capsLock)
    }
    #expect(event(.maskAlphaShift) == .trigger(.dictate))
    #expect(event(.maskAlphaShift) == .consume)
    #expect(event(.maskShift) == .trigger(.translate))
    #expect(event([]) == .consume)
    #expect(event([.maskAlphaShift, .maskCommand]) == .pass)
    #expect(event([]) == .trigger(.dictate))
    #expect(tap.handle(.keyDown, key: 179, flags: [], style: .capsLock) == .pass)
    #expect(tap.handle(.flagsChanged, key: kVK_Function, flags: .maskSecondaryFn, style: .capsLock) == .pass)
    #expect(tap.handle(.keyDown, key: kVK_CapsLock, flags: .maskShift, style: .capsLock) == .trigger(.translate))
    #expect(tap.handle(.keyUp, key: kVK_CapsLock, flags: .maskShift, style: .capsLock) == .consume)
}

@Test func fnSpaceConsumesSpaceAndStartsCompositionOnce() {
    var tap = ModifierTap()
    func event(_ type: CGEventType, _ key: Int, _ flags: CGEventFlags = []) -> ModifierTap.Action {
        tap.handle(type, key: key, flags: flags, style: .fn)
    }
    #expect(ShortcutStyle.fn.keys(for: .compose) == ["Fn", "Space"])
    #expect(ShortcutStyle.capsLock.keys(for: .compose).isEmpty)
    for fnFirst in [true, false] {
        #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
        #expect(event(.keyDown, ModifierTap.globe) == .consume)
        #expect(event(.keyDown, kVK_Space, .maskSecondaryFn) == .consume)
        #expect(event(.keyDown, kVK_Space, .maskSecondaryFn) == .consume)
        if !fnFirst { #expect(event(.keyUp, kVK_Space) == .consume) }
        #expect(event(.flagsChanged, kVK_Function) == .trigger(.compose))
        #expect(event(.keyUp, ModifierTap.globe) == .consume)
        if fnFirst {
            #expect(event(.keyDown, kVK_Space) == .consume)
            #expect(event(.keyUp, kVK_Space) == .consume)
        }
        #expect(event(.keyDown, kVK_Space) == .pass)
        #expect(event(.keyUp, kVK_Space) == .pass)
        #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
        #expect(event(.flagsChanged, kVK_Function) == .trigger(.dictate))
    }
    #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
    #expect(tap.handle(.keyDown, key: kVK_Space, flags: .maskSecondaryFn, style: .fn, repeating: true) == .pass)
    #expect(event(.flagsChanged, kVK_Function) == .consume)
    for extra: CGEventFlags in [.maskShift, .maskCommand, .maskControl, .maskAlternate] {
        #expect(event(.flagsChanged, kVK_Function, .maskSecondaryFn) == .consume)
        #expect(event(.keyDown, kVK_Space, [.maskSecondaryFn, extra]) == .pass)
        #expect(event(.keyUp, kVK_Space) == .pass)
        #expect(event(.flagsChanged, kVK_Function) == .consume)
    }
}
