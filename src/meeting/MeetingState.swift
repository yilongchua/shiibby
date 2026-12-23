import Foundation

/// Meeting-active state with the documented 60 s debounce on the "ended"
/// signal (wireframes §9): a detector signal keeps the meeting alive; only
/// after `endDebounce` seconds without one does it count as over. A manual
/// meeting has no debounce: it lasts until the user turns it off (REQ-BEH-07).
/// Pure + testable with an injected clock.
final class MeetingState {
    static let endDebounce: TimeInterval = 60

    private(set) var isActive = false
    /// True while the user forced meeting mode on via the manual toggle.
    private(set) var isManual = false

    /// Called on the main thread whenever isActive flips.
    var onChange: ((Bool) -> Void)?

    private let now: () -> TimeInterval
    /// Last detector signal (the manual toggle doesn't count as one).
    private var lastActiveSignal: TimeInterval = -.greatestFiniteMagnitude
    private var endTimer: Timer?
    /// Injectable end-check (tests swap this for a deterministic scheduler).
    /// Default: a real timer that fires `endMeeting()` once the debounce
    /// has genuinely expired.
    var endCheckProvider: (() -> Void)?

    init(now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.now = now
    }

    /// Feed an "active" signal (detector match).
    func noteActiveSignal() {
        lastActiveSignal = now()
        activate()
        scheduleEndCheck()
    }

    private func activate() {
        guard !isActive else { return }
        isActive = true
        onChange?(true)
    }

    /// Manual toggle (contract-grade fallback when detection can't run).
    func setManual(_ on: Bool) {
        isManual = on
        if on {
            activate()
            scheduleEndCheck()   // cancels a countdown already running
        } else if now() - lastActiveSignal >= Self.endDebounce {
            endMeeting()
        } else {
            scheduleEndCheck()   // the detector still sees a meeting
        }
    }

    /// Detector says "no active window seen right now" — start/continue the
    /// debounce countdown. Called on every detector poll.
    func noteNoSignal() {
        scheduleEndCheck()
    }

    /// Force-end, manual or not.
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
        isActive && !isManual && t - lastActiveSignal >= Self.endDebounce
    }

    private func scheduleEndCheck() {
        endTimer?.invalidate()
        endTimer = nil
        guard isActive, !isManual else { return }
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
