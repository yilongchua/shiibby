import CoreGraphics

/// Hover-pet detection (wireframes §2): ≥84 px of back-and-forth cursor travel
/// over the pet within a 1.25 s sliding window → "expectant" reaction, with a
/// 12 s cooldown. Pure + testable; the controller feeds it mouse-move samples.
struct PettingDetector {
    static let minTravel: CGFloat = 84
    static let windowSeconds: CGFloat = 1.25
    static let cooldownSeconds: CGFloat = 12

    private struct Sample {
        let t: CGFloat
        let x: CGFloat
    }

    private var samples: [Sample] = []
    private var lastFireT: CGFloat = -.infinity

    /// Feed a cursor sample (t = seconds since start, x = cursor x in screen pts).
    /// Returns true on the tick the petting threshold fires.
    mutating func note(time t: CGFloat, x: CGFloat) -> Bool {
        samples.append(Sample(t: t, x: x))
        // Keep only the sliding window.
        while let first = samples.first, t - first.t > Self.windowSeconds {
            samples.removeFirst()
        }
        guard t - lastFireT >= Self.cooldownSeconds else { return false }

        var travel: CGFloat = 0
        for i in 1..<samples.count {
            travel += abs(samples[i].x - samples[i - 1].x)
        }
        if travel >= Self.minTravel && samples.count >= 2 {
            lastFireT = t
            samples.removeAll()
            return true
        }
        return false
    }

    /// Reset after the pet is hidden/moved so stale samples don't fire later.
    mutating func reset() {
        samples.removeAll()
    }
}
