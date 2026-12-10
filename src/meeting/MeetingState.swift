import Foundation

/// Meeting-active state with the documented 60 s debounce on the "ended"
/// signal (wireframes §9): any active signal (window-title match, manual
/// toggle) keeps the meeting alive; only after `endDebounce` seconds without
/// one does the meeting count as over. Pure + testable with an injected clock.
final class MeetingState {
    static let endDebounce: TimeInterval = 60

    private(set) var isActive = false
    /// True while the user forced meeting mode on via the manual toggle.
    private(set) var isManual = false

    /// Called on the main thread whenever isActive flips.
    var onChange: ((Bool) -> Void)?

    private let now: () -> TimeInterval
    private var lastActiveSignal: TimeInterval = 0
    private var endTimer: Timer?
    /// Injectable end-check (tests swap this for a deterministic scheduler).
    /// Default: a real timer that fires `endMeeting()` once the debounce
    /// has genuinely expired.
    var endCheckProvider: (() -> Void)?

    init(now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.now = now
    }

    /// Feed an "active" signal (detector match or manual toggle on).
    func noteActiveSignal() {
        lastActiveSignal = now()
        if !isActive {
            isActive = true
            onChange?(true)
        }
        scheduleEndCheck()
    }

    /// Manual toggle (contract-grade fallback when detection can't run).
    func setManual(_ on: Bool) {
        isManual = on
        if on {
            noteActiveSignal()
        } else {
            // Manual off only ends the meeting if no detector signal is fresh.
            if now() - lastActiveSignal >= Self.endDebounce {
                endMeeting()
            }
        }
    }

    /// Detector says "no active window seen right now" — start/continue the
    /// debounce countdown. Called on every detector poll.
    func noteNoSignal() {
        scheduleEndCheck()
    }

    /// Force-end (used by tests and the manual toggle path).
    func endMeeting() {
        guard isActive else { return }
        isActive = false
        isManual = false
        endTimer?.invalidate()
        endTimer = nil
        onChange?(false)
    }

    /// Exposed for tests: would the debounce have expired by `t`?
    func willEndBy(_ t: TimeInterval) -> Bool {
        isActive && t - lastActiveSignal >= Self.endDebounce
    }

    private func scheduleEndCheck() {
        endTimer?.invalidate()
        endTimer = nil
        guard isActive else { return }
        if let provider = endCheckProvider {
            provider()
            return
        }
        let delay = max(0.5, Self.endDebounce - (now() - lastActiveSignal))
        endTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.now() - self.lastActiveSignal >= Self.endDebounce {
                self.endMeeting()
            } else {
                self.scheduleEndCheck()
            }
        }
    }
}
