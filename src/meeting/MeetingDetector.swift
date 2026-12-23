import AppKit

/// Whether automatic meeting protection can work right now (REQ-MTG-04).
enum MeetingProtection: Equatable {
    case on
    case off
    /// macOS hides other apps' window titles without Screen Recording.
    case missingPermission
}

/// Meeting detection (REQ-MTG-01/02, wireframes §9): polls the window list
/// for titles matching the configured patterns (default "Huddle", "Calling")
/// belonging to target apps (default Slack), plus an optional camera/mic
/// probe. Every signal feeds MeetingState's 60 s debounce.
///
/// Degradation (REQ-MTG-02): if Slack (or any target app) is missing, the
/// detector is a no-op — it never errors, it just never fires. The manual
/// toggle (MeetingState.setManual) is the contract-grade fallback.
///
/// v0 signals: window titles (source 1) + frontmost refinement (source 3).
/// Camera/mic probing (source 4) is exploratory and OFF by default
/// (settings.behavior.cameraProbeEnabled = false); hook left for a later phase.
final class MeetingDetector {
    private var timer: Timer?
    private var targetBundleIds: Set<String> = ["com.tinyspeck.slackmacgap"]
    private var patterns: [String] = ["Huddle", "Calling"]
    private var pollInterval: CFTimeInterval = 5

    /// Called on the main thread when a meeting signal is seen (not debounced —
    /// the controller feeds MeetingState.noteActiveSignal()).
    var onSignal: (() -> Void)?

    /// True when no target app is installed/running (no-op mode, REQ-MTG-02).
    private(set) var isNoOp = false

    private var noOpLogged = false

    /// Checks Screen Recording without ever prompting. Injectable for tests.
    private let hasScreenRecording: () -> Bool

    init(hasScreenRecording: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() }) {
        self.hasScreenRecording = hasScreenRecording
    }

    var protection: MeetingProtection {
        guard isRunning, !patterns.isEmpty else { return .off }
        return hasScreenRecording() ? .on : .missingPermission
    }

    /// System Settings ▸ Privacy & Security ▸ Screen Recording.
    static let permissionSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    func configure(targetBundleIds: [String], patterns: [String], pollInterval: CFTimeInterval = 5) {
        self.targetBundleIds = Set(targetBundleIds)
        self.patterns = patterns.map { $0.lowercased() }
        self.pollInterval = max(1, pollInterval)
    }

    func start() {
        stop()
        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    var isRunning: Bool { timer != nil }

    /// Follow the settings toggle. Idempotent, like WellnessNudger.
    func setEnabled(_ on: Bool) {
        if on { if !isRunning { start() } } else { stop() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// One detection pass. Exposed for tests with an injected window list.
    func poll() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let targetsPresent = !targetBundleIds.isDisjoint(with: running)
        isNoOp = !targetsPresent
        if isNoOp {
            if !noOpLogged {
                noOpLogged = true
                NSLog("shiibby: meeting detector no-op — no target app running (REQ-MTG-02)")
            }
            return
        }
        noOpLogged = false

        if matchWindowTitle() {
            onSignal?()
        }
    }

    /// Pure matching: any on-screen window of a target app whose title
    /// contains a pattern (case-insensitive).
    func matchWindowTitle() -> Bool {
        matchWindowTitle(in: currentWindowList())
    }

    /// Testable seam: match against an injected window list.
    /// Each entry: (ownerBundleId, title).
    func matchWindowTitle(in windows: [(bundleId: String?, title: String?)]) -> Bool {
        guard !patterns.isEmpty else { return false }
        for w in windows {
            guard let bid = w.bundleId, targetBundleIds.contains(bid),
                  let title = w.title?.lowercased() else { continue }
            if patterns.contains(where: { title.contains($0) }) { return true }
        }
        return false
    }

    private func currentWindowList() -> [(bundleId: String?, title: String?)] {
        var pidToBundle: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier {
                pidToBundle[app.processIdentifier] = bid
            }
        }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [(bundleId: String?, title: String?)] = []
        for w in info {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let title = w[kCGWindowName as String] as? String else { continue }
            out.append((pidToBundle[pid], title))
        }
        return out
    }
}
