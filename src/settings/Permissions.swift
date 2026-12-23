import AppKit
import ApplicationServices

/// The macOS permissions shiibby can use (REQ-SYS-07). Both are optional.
enum Permission: CaseIterable {
    case accessibility
    case screenRecording

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        }
    }

    var purpose: String {
        switch self {
        case .accessibility:
            return "Lets shiibby notice that you are typing in another app, follow the arrow keys, and stand on the Dock and desktop icons."
        case .screenRecording:
            return "Lets shiibby read window titles to notice Slack huddles and calls. It does not record your screen."
        }
    }

    var withoutIt: String {
        switch self {
        case .accessibility:
            return "Without it: the pet, schedule and chat still work, but close rules can't wait until you stop typing."
        case .screenRecording:
            return "Without it: everything else works, but rules can close apps during a meeting unless you right-click the pet and choose “\(PetContextMenu.meetingTitle)”."
        }
    }

    var settingsURL: URL {
        let pane = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
}

/// Seam so tests never reach macOS.
protocol PermissionAccess {
    /// Never prompts.
    func isGranted(_ permission: Permission) -> Bool
    /// May show the macOS prompt: call ONLY from a user's click.
    func request(_ permission: Permission)
    func openSystemSettings(_ permission: Permission)
}

extension PermissionAccess {
    func granted() -> Set<Permission> { Set(Permission.allCases.filter(isGranted)) }

    /// Setup opens by itself once: on the very first launch, if something is missing.
    func shouldOpenSetup(isFirstLaunch: Bool) -> Bool {
        isFirstLaunch && granted().count < Permission.allCases.count
    }
}

struct SystemPermissions: PermissionAccess {
    func isGranted(_ permission: Permission) -> Bool {
        switch permission {
        case .accessibility: return AXIsProcessTrusted()
        case .screenRecording: return CGPreflightScreenCaptureAccess()
        }
    }

    func request(_ permission: Permission) {
        switch permission {
        case .accessibility:
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
    }

    func openSystemSettings(_ permission: Permission) {
        NSWorkspace.shared.open(permission.settingsURL)
    }
}
