import CoreGraphics

/// Menu-bar exit/entrance choreography (wireframes §9) — pure geometry +
/// phase machine. The controller drives it with dt and applies the results
/// to the pet window + status item.
///
/// Exit:  run along the screen bottom toward the status item's live x
///        (~1.5 × walk speed) → shrink-and-rise ~0.4 s (scale 1.0→0.2,
///        fade out) → status item pulses ~0.25 s. Total ~1.5–2.5 s.
/// Enter: pulse → appear at top edge → gravity drop (~560 px/s²) with
///        squash → settle into idle. Total ~1 s.
enum ExitAnimation {
    static let runSpeed: CGFloat = 63          // 1.5 × 42 px/s walk
    static let riseDuration: CGFloat = 0.4
    static let riseScaleEnd: CGFloat = 0.2
    static let fadeStart: CGFloat = 0.5        // alpha starts fading halfway up
    static let pulseDuration: CGFloat = 0.25
    static let gravity: CGFloat = ThrowPhysics.gravity

    enum Phase: Equatable { case idle, running, rising, pulsing, falling, landing, settled }

    static func runTime(distance: CGFloat) -> CGFloat {
        abs(distance) / runSpeed
    }

    static func riseScale(progress: CGFloat) -> CGFloat {
        1 - (1 - riseScaleEnd) * min(max(progress, 0), 1)
    }

    static func riseAlpha(progress: CGFloat) -> CGFloat {
        guard progress > fadeStart else { return 1 }
        let t = (progress - fadeStart) / (1 - fadeStart)
        return max(0, 1 - t)
    }

    static func fallTime(fromHeight h: CGFloat) -> CGFloat {
        ThrowPhysics.fallTime(fromHeight: h)
    }

    static func impactSpeed(fallHeight h: CGFloat) -> CGFloat {
        ThrowPhysics.impactSpeed(fallHeight: h)
    }

    /// Status-item pulse curve: quick scale bounce 1.0 → 1.35 → 1.0 over
/// `pulseDuration`. Returns the scale for a given elapsed time.
    static func pulseScale(elapsed: CGFloat) -> CGFloat {
        guard elapsed >= 0, elapsed <= pulseDuration else { return 1 }
        let half = pulseDuration / 2
        if elapsed <= half {
            return 1 + 0.35 * (elapsed / half)
        }
        return 1.35 - 0.35 * ((elapsed - half) / half)
    }
}

// NOTE: the exit/entrance SEQUENCE lives in BehaviorFSM (menuBarRun →
// menuBarRise → hidden / menuBarFall → settle → showCompleted) so there is a
// single source of truth for pet state. This file keeps only the pure
// geometry helpers above, which the controller applies to the window and
// the status item (pulse).
