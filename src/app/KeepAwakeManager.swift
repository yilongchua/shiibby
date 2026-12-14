import Foundation
import IOKit.pwr_mgt

/// REQ-BEH-12: shiibby's built-in "caffeinate" — the native equivalent of
/// `caffeinate -i -d`, holding two IOKit power assertions while enabled so
/// the Mac neither idle-sleeps nor sleeps its display. No subprocess:
/// /usr/bin/caffeinate is itself a thin wrapper around these two.
///
/// Verified on macOS 15 (pmset -g assertions): `caffeinate -i -d` creates
/// exactly PreventUserIdleSystemSleep + PreventUserIdleDisplaySleep, and
/// both create cleanly from a user process. "PreventDisplaySleep" is
/// REJECTED (-536870206) for non-system processes and must not be used.
///
/// User-toggleable (Settings ▸ Behavior, default OFF — power behaviour is
/// never changed silently). Assertions are named "shiibby keep-awake" so
/// `pmset -g assertions` shows exactly why the Mac is awake.
final class KeepAwakeManager {
    static let assertionName = "shiibby keep-awake"

    private var systemSleepID: IOPMAssertionID = 0
    private var displaySleepID: IOPMAssertionID = 0
    private(set) var isActive = false

    deinit { setActive(false) }

    /// Turn the assertions on/off. Idempotent: activating while already
    /// active never double-asserts; deactivating while already off is a
    /// no-op. Returns the resulting state (== isActive after the call).
    @discardableResult
    func setActive(_ on: Bool) -> Bool {
        if on {
            guard !isActive else { return true }
            var sysID: IOPMAssertionID = 0
            var dispID: IOPMAssertionID = 0
            let r1 = IOPMAssertionCreateWithName(
                "PreventUserIdleSystemSleep" as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                Self.assertionName as CFString, &sysID)
            let r2 = IOPMAssertionCreateWithName(
                "PreventUserIdleDisplaySleep" as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                Self.assertionName as CFString, &dispID)
            guard r1 == 0, r2 == 0 else {
                // Partial failure: release whatever did create, stay off.
                if r1 == 0 { _ = IOPMAssertionRelease(sysID) }
                if r2 == 0 { _ = IOPMAssertionRelease(dispID) }
                return false
            }
            systemSleepID = sysID
            displaySleepID = dispID
            isActive = true
        } else {
            guard isActive else { return false }
            _ = IOPMAssertionRelease(systemSleepID)
            _ = IOPMAssertionRelease(displaySleepID)
            systemSleepID = 0
            displaySleepID = 0
            isActive = false
        }
        return isActive
    }
}