import AppKit
import CoreGraphics

/// Active key tap for pet arrow control (REQ-BEH-10). A passive NSEvent
/// monitor cannot swallow keys, so ← → ↑ also moved the caret / scrolled the
/// app underneath. This tap consumes plain arrow keys while `isEngaged()`
/// (the user is interacting with the pet) and passes everything else through.
/// Needs Accessibility; `start()` returns false without it and the caller
/// falls back to the passive monitor.
final class ArrowKeyTap {
    var isEngaged: () -> Bool = { false }
    var onArrow: (_ keyCode: UInt16, _ down: Bool) -> Void = { _, _ in }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<ArrowKeyTap>.fromOpaque(refcon).takeUnretainedValue()
            return me.handle(type: type, event: event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        source = nil; tap = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard type == .keyDown || type == .keyUp else { return pass }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        guard (123...126).contains(Int(code)) else { return pass }
        let blocked: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        guard event.flags.intersection(blocked).isEmpty else { return pass }
        guard isEngaged() else { return pass }
        onArrow(code, type == .keyDown)
        return nil   // consumed: the app underneath never sees it
    }
}
