import Foundation

/// Wellness nudges (REQ-BEH-06): every `interval` seconds of continuous work
/// (activity window = last input within `workWindow`), show a nudge bubble for
/// `displayDuration` seconds. Pure timer logic — testable with an injected clock.
final class WellnessNudger {
    static let defaultInterval: TimeInterval = 3600      // 1 h
    static let defaultWorkWindow: TimeInterval = 300     // 5 min of activity counts as "working"
    static let defaultDisplay: TimeInterval = 10

    private let interval: TimeInterval
    private let workWindow: TimeInterval
    private let displayDuration: TimeInterval

    private var lastNudgeTime: TimeInterval?
    private var lastActivityTime: TimeInterval = 0
    private var now: () -> TimeInterval
    /// Fired when a nudge should be shown; the controller maps it to BubbleManager.
    var onNudge: ((String) -> Void)?
    /// Suppression gate set by the controller (meeting / focus-hidden / dragging).
    var isSuppressed: () -> Bool = { false }

    private var timer: Timer?

    init(interval: TimeInterval = WellnessNudger.defaultInterval,
         workWindow: TimeInterval = WellnessNudger.defaultWorkWindow,
         displayDuration: TimeInterval = WellnessNudger.defaultDisplay,
         now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.interval = interval
        self.workWindow = workWindow
        self.displayDuration = displayDuration
        self.now = now
    }

    var isActive: Bool { timer != nil }

    func start() {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: min(60, interval / 4), repeats: true) { [weak self] _ in
            self?.check()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    /// Follow the settings toggle. Idempotent: saving unrelated settings
    /// never restarts a running timer.
    func setEnabled(_ on: Bool) {
        if on { if !isActive { start() } } else { stop() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Input activity resets the "continuous work" accumulator.
    func noteActivity() {
        lastActivityTime = now()
    }

    /// Testable core: decide + fire if a nudge is due.
    func check() {
        let t = now()
        guard t - lastActivityTime <= workWindow else { return }     // not working
        guard !isSuppressed() else { return }
        if let last = lastNudgeTime, t - last < interval { return }  // too soon
        lastNudgeTime = t
        onNudge?(BubbleText.random(BubbleText.nudges))
    }

    /// Pure decision helper used by tests: would a nudge fire at time `t`?
    func isDue(at t: TimeInterval, lastActivity: TimeInterval, lastNudge: TimeInterval?) -> Bool {
        guard t - lastActivity <= workWindow else { return false }
        if let last = lastNudge, t - last < interval { return false }
        return true
    }
}
