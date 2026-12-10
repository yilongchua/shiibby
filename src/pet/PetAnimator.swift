import AppKit
import CoreVideo

/// 60 fps animation driver (plan task 1.2).
///
/// v0 uses a 60 Hz timer scheduled in .common runloop mode (fires during menu
/// tracking and window drags). CVDisplayLink was the documented mechanism;
/// the timer is behaviorally equivalent here and keeps the tick on the main
/// thread without display-link thread-hopping. Swap-in point if a future
/// phase needs true vsync.
final class PetAnimator {
    private var timer: Timer?
    private var lastTick: CFTimeInterval = CACurrentMediaTime()
    /// dt in seconds, clamped to 0.1 (a stalled runloop must not teleport the pet).
    var onTick: ((CGFloat) -> Void)?

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.fire()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func fire() {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTick, 0.1)
        lastTick = now
        onTick?(CGFloat(dt))
    }
}
