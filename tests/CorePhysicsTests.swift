import CoreGraphics

// Pure-logic unit tests: ThrowPhysics, PettingDetector, ExitAnimation geometry.

private func expect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

private func expectNear(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat, _ msg: String, _ failures: inout [String]) {
    if abs(a - b) > tol { failures.append("\(msg): \(a) != \(b) (±\(tol))") }
}

func runThrowPhysicsTests() -> [String] {
    var f: [String] = []
    let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

    // 1. Free-fall time matches sqrt(2h/g) at g=560.
    expectNear(ThrowPhysics.fallTime(fromHeight: 500), sqrt(2 * 500 / 560), 0.001,
               "fallTime(500)", &f)
    expectNear(ThrowPhysics.fallTime(fromHeight: 0), 0, 0.0001, "fallTime(0)", &f)

    // 2. Impact speed after a 500 px drop = sqrt(2*560*500) ≈ 748.3 px/s.
    expectNear(ThrowPhysics.impactSpeed(fallHeight: 500), sqrt(2 * 560 * 500), 0.5,
               "impactSpeed(500)", &f)

    // 3. Terminal velocity cap.
    expectNear(ThrowPhysics.impactSpeed(fallHeight: 100000), ThrowPhysics.maxFallSpeed, 0.001,
               "terminal cap", &f)

    // 4. Squash: none below 40 px, full at 500 px, linear between.
    expect(ThrowPhysics.squashFactor(forDropHeight: 20) == 0, "squash(20) == 0", &f)
    expect(ThrowPhysics.squashFactor(forDropHeight: 40) == 0, "squash(40) == 0", &f)
    expect(ThrowPhysics.squashFactor(forDropHeight: 500) == 1, "squash(500) == 1", &f)
    expect(ThrowPhysics.squashFactor(forDropHeight: 600) == 1, "squash(600) clamps to 1", &f)
    expectNear(ThrowPhysics.squashFactor(forDropHeight: 270), 0.5, 0.01, "squash(270) ≈ 0.5", &f)
    // Impact-speed variant agrees with the height variant.
    expectNear(ThrowPhysics.squashFactor(forImpactSpeed: ThrowPhysics.impactSpeed(fallHeight: 500)),
               1, 0.01, "squash(impact 500) == 1", &f)

    // 5. A dropped body lands: simulate from 600 px, floor at y=0.
    var body = ThrowPhysics.launch(x: 700, y: 600, vx: 0, vy: 0)
    var landed = false
    var settled = false
    var steps = 0
    while steps < 600 {  // 10 s at 60 fps is plenty
        let out = ThrowPhysics.step(&body, dt: 1.0 / 60.0, bounds: bounds)
        if out.landed { landed = true }
        if out.settled { settled = true; break }
        steps += 1
    }
    expect(landed, "dropped body landed", &f)
    expect(settled, "dropped body settled", &f)
    expect(body.y <= 0.001, "settled at floor (y=\(body.y))", &f)
    expect(!body.airborne, "not airborne after settle", &f)

    // 6. Wall bounce: thrown right at high speed reflects with restitution 0.2.
    var thrown = ThrowPhysics.launch(x: 1400, y: 400, vx: 1200, vy: 0)
    var wallHit = false
    for _ in 0..<120 {
        let out = ThrowPhysics.step(&thrown, dt: 1.0 / 60.0, bounds: bounds)
        if out.wallHits > 0 { wallHit = true; break }
    }
    expect(wallHit, "wall hit registered", &f)
    expect(thrown.vx < 0, "velocity reflected (vx=\(thrown.vx))", &f)
    expectNear(abs(thrown.vx), 1200 * ThrowPhysics.restitution, 60,
               "reflected speed ≈ restitution × incoming", &f)

    // 7. dt clamp: a huge dt must not tunnel through the floor.
    var tunnel = ThrowPhysics.launch(x: 100, y: 500, vx: 0, vy: 0)
    for _ in 0..<50 {
        let out = ThrowPhysics.step(&tunnel, dt: 5.0, bounds: bounds)  // absurd dt
        if out.settled { break }
    }
    expect(tunnel.y >= 0, "no tunneling with clamped dt (y=\(tunnel.y))", &f)

    return f
}

func runPettingDetectorTests() -> [String] {
    var f: [String] = []

    // 1. Slow drift never fires.
    var d = PettingDetector()
    var fired = false
    for i in 0...60 {  // 3 s of slow movement
        fired = d.note(time: CGFloat(i) * 0.05, x: 100 + CGFloat(i) * 1.0) || fired
    }
    expect(!fired, "slow drift does not fire", &f)

    // 2. ≥84 px back-and-forth within 1.25 s fires.
    d = PettingDetector()
    fired = false
    // Sweep 120 px right then 120 px left over ~0.6 s, sampled every 30 ms.
    var t: CGFloat = 0
    var x: CGFloat = 200
    let dir1: CGFloat = 1
    for _ in 0..<10 { t += 0.03; x += dir1 * 12; fired = d.note(time: t, x: x) || fired }
    let dir2: CGFloat = -1
    for _ in 0..<10 { t += 0.03; x += dir2 * 12; fired = d.note(time: t, x: x) || fired }
    expect(fired, "84+ px sweep within window fires", &f)

    // 3. Cooldown: immediate re-sweep must NOT fire again within 12 s.
    var fired2 = false
    t += 0.03; x += 12; fired2 = d.note(time: t, x: x)
    for _ in 0..<10 { t += 0.03; x -= 12; fired2 = d.note(time: t, x: x) || fired2 }
    expect(!fired2, "cooldown blocks immediate re-fire", &f)

    // 4. After the 12 s cooldown expires, sweeping fires again.
    fired2 = false
    t += 12.1
    x += 12
    for _ in 0..<10 { t += 0.03; x += 12; fired2 = d.note(time: t, x: x) || fired2 }
    for _ in 0..<10 { t += 0.03; x -= 12; fired2 = d.note(time: t, x: x) || fired2 }
    expect(fired2, "fires again after cooldown", &f)

    // 5. Stale samples outside the 1.25 s window don't count.
    d = PettingDetector()
    fired = false
    // Big travel, but spread over > window: each sample ≥1.3 s apart.
    fired = d.note(time: 0, x: 0) || fired
    fired = d.note(time: 1.3, x: 200) || fired   // 200 px jump but only 2 samples, window keeps both? No: first sample evicted.
    expect(!fired, "samples older than window are evicted", &f)

    // 6. reset() clears samples.
    d = PettingDetector()
    _ = d.note(time: 0, x: 0)
    d.reset()
    fired = d.note(time: 0.01, x: 500)  // lone sample after reset
    expect(!fired, "reset clears samples", &f)

    return f
}

func runExitAnimationTests() -> [String] {
    var f: [String] = []

    // Run speed = 1.5 × walk (63 px/s); 630 px → 10 s... use smaller distance.
    expectNear(ExitAnimation.runTime(distance: 126), 2.0, 0.001, "runTime(126) == 2 s", &f)

    // Rise scale: 1.0 → 0.2 linearly over progress.
    expectNear(ExitAnimation.riseScale(progress: 0), 1.0, 0.001, "riseScale(0)", &f)
    expectNear(ExitAnimation.riseScale(progress: 0.5), 0.6, 0.001, "riseScale(0.5)", &f)
    expectNear(ExitAnimation.riseScale(progress: 1), 0.2, 0.001, "riseScale(1)", &f)
    expectNear(ExitAnimation.riseScale(progress: 5), 0.2, 0.001, "riseScale clamps high", &f)

    // Rise alpha: 1 until fadeStart (0.5), then → 0.
    expectNear(ExitAnimation.riseAlpha(progress: 0.4), 1.0, 0.001, "alpha solid early", &f)
    expectNear(ExitAnimation.riseAlpha(progress: 0.75), 0.5, 0.01, "alpha half at 0.75", &f)
    expectNear(ExitAnimation.riseAlpha(progress: 1), 0.0, 0.001, "alpha gone at 1", &f)

    // Pulse curve: 1 → 1.35 → 1 over 0.25 s.
    expectNear(ExitAnimation.pulseScale(elapsed: 0), 1.0, 0.001, "pulse(0)", &f)
    expectNear(ExitAnimation.pulseScale(elapsed: 0.125), 1.35, 0.001, "pulse peak", &f)
    expectNear(ExitAnimation.pulseScale(elapsed: 0.25), 1.0, 0.001, "pulse end", &f)
    expectNear(ExitAnimation.pulseScale(elapsed: 1.0), 1.0, 0.001, "pulse outside → 1", &f)

    // Fall geometry reuses ThrowPhysics (g = 560).
    // h = 280 px → t = sqrt(2h/g) = 1.0 s exactly; impact = g·t = 560 px/s.
    expectNear(ExitAnimation.fallTime(fromHeight: 280), 1.0, 0.001, "fall 280 px == 1 s", &f)
    expectNear(ExitAnimation.impactSpeed(fallHeight: 280), 560, 0.5,
               "impact after 280 px == 560 px/s", &f)

    return f
}
