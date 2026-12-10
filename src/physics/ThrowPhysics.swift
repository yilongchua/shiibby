import CoreGraphics

/// Pure drop/throw simulation (wireframes §3, §9). Shiibby uses a softer
/// gravity (~560 px/s²) than the clawd-on-desk reference (2800).
/// All static/pure so unit tests exercise it without AppKit.
enum ThrowPhysics {
    static let gravity: CGFloat = 560            // px/s²
    static let maxFallSpeed: CGFloat = 1200      // px/s terminal cap
    static let restitution: CGFloat = 0.2        // floor + wall bounce factor
    static let settleSpeed: CGFloat = 30         // bounces slower than this become rest
    static let dropForNoSquash: CGFloat = 40     // px — no squash below this drop
    static let dropForFullSquash: CGFloat = 500  // px — full squash at this drop

    struct Body {
        var x: CGFloat = 0
        var y: CGFloat = 0            // y-up coords; y <= bounds.minY means grounded
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var angle: CGFloat = 0        // visual spin, radians
        var spin: CGFloat = 0         // rad/s
        var airborne = false
    }

    struct StepOutcome {
        var landed = false
        var impactSpeed: CGFloat = 0
        var wallHits = 0
        var settled = false
    }

    /// Launch a body from a drag release: velocity plus spin proportional to
    /// horizontal speed (wireframes: "FAST RELEASE (throw) → spin + wall bounce").
    static func launch(x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat) -> Body {
        var b = Body()
        b.x = x
        b.y = y
        b.vx = vx
        b.vy = vy
        b.spin = vx * 0.01
        b.airborne = true
        return b
    }

    /// Integrate one step; reflects off floor/walls/ceiling of `bounds` (y-up).
    /// dt is clamped so a stalled runloop can't tunnel the body through walls.
    static func step(_ b: inout Body, dt: CGFloat, bounds: CGRect) -> StepOutcome {
        var out = StepOutcome()
        guard b.airborne else { return out }
        let h = min(dt, 1.0 / 30.0)

        b.vy -= gravity * h
        if -b.vy > maxFallSpeed { b.vy = -maxFallSpeed }
        b.x += b.vx * h
        b.y += b.vy * h
        b.angle += b.spin * h

        let halfWidth: CGFloat = 24
        if b.x - halfWidth < bounds.minX {
            b.x = bounds.minX + halfWidth
            b.vx = -b.vx * restitution
            out.wallHits += 1
        } else if b.x + halfWidth > bounds.maxX {
            b.x = bounds.maxX - halfWidth
            b.vx = -b.vx * restitution
            out.wallHits += 1
        }

        if b.y > bounds.maxY - 40 {
            b.y = bounds.maxY - 40
            b.vy = -b.vy * restitution * 0.5
        }

        if b.y <= bounds.minY {
            b.y = bounds.minY
            let impact = -b.vy
            out.landed = true
            out.impactSpeed = max(impact, 0)
            let bounced = impact * restitution
            if bounced < settleSpeed {
                b.vy = 0
                b.vx = 0
                b.spin = 0
                b.angle = 0
                b.airborne = false
                out.settled = true
            } else {
                b.vy = bounced
                b.vx *= 0.7
                b.spin *= 0.5
            }
        }
        return out
    }

    /// Time to fall `h` pixels under gravity (no cap — for geometry tests).
    static func fallTime(fromHeight h: CGFloat) -> CGFloat {
        guard h > 0 else { return 0 }
        return sqrt(2 * h / gravity)
    }

    /// Impact speed after falling `h` pixels, capped at terminal velocity.
    static func impactSpeed(fallHeight h: CGFloat) -> CGFloat {
        min(sqrt(2 * gravity * max(0, h)), maxFallSpeed)
    }

    /// 0 = no squash, 1 = full squash; linear between the two documented drops.
    static func squashFactor(forImpactSpeed speed: CGFloat) -> CGFloat {
        squashFactor(forDropHeight: speed * speed / (2 * gravity))
    }

    static func squashFactor(forDropHeight h: CGFloat) -> CGFloat {
        let t = (h - dropForNoSquash) / (dropForFullSquash - dropForNoSquash)
        return min(max(t, 0), 1)
    }
}
