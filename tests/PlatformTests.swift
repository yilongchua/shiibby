import CoreGraphics

// REQ-BEH-09: platform perching — the pet lands on and stands on arbitrary
// platform surfaces (e.g. desktop folder-icon tops), and drops when the
// surface is no longer beneath it. Pure logic; no AppKit objects.

private func expect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}
private func expectNear(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat, _ msg: String, _ failures: inout [String]) {
    if abs(a - b) > tol { failures.append("\(msg): \(a) != \(b) (±\(tol))") }
}

private let platBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

func runPlatformPhysicsTests() -> [String] {
    var f: [String] = []
    let plat = Platform(minX: 600, maxX: 700, topY: 300)

    // 1. A body dropped over a platform lands ON it (not the floor).
    var b1 = ThrowPhysics.launch(x: 650, y: 600, vx: 0, vy: 0)
    var settled = false
    for _ in 0..<600 {
        let out = ThrowPhysics.step(&b1, dt: 1 / 60, bounds: platBounds, platforms: [plat])
        if out.settled { settled = true; break }
    }
    expect(settled, "body settled on platform", &f)
    expectNear(b1.y, 300, 0.001, "rests at platform top y=300", &f)
    expect(!b1.airborne, "not airborne after platform settle", &f)

    // 2. A body dropped BESIDE the platform falls through to the floor.
    var b2 = ThrowPhysics.launch(x: 500, y: 600, vx: 0, vy: 0)   // x outside [600,700]
    var settled2 = false
    for _ in 0..<600 {
        let out = ThrowPhysics.step(&b2, dt: 1 / 60, bounds: platBounds, platforms: [plat])
        if out.settled { settled2 = true; break }
    }
    expect(settled2, "off-platform body settled", &f)
    expectNear(b2.y, 0, 0.001, "fell through to floor y=0", &f)

    // 3. The HIGHEST platform crossed wins when spans overlap.
    let lower = Platform(minX: 600, maxX: 700, topY: 200)
    let higher = Platform(minX: 600, maxX: 700, topY: 400)
    var b3 = ThrowPhysics.launch(x: 650, y: 600, vx: 0, vy: 0)
    var settled3 = false
    for _ in 0..<600 {
        let out = ThrowPhysics.step(&b3, dt: 1 / 60, bounds: platBounds, platforms: [lower, higher])
        if out.settled { settled3 = true; break }
    }
    expect(settled3, "stacked-platform body settled", &f)
    expectNear(b3.y, 400, 0.001, "landed on the higher platform y=400", &f)

    // 4. Regression: an empty platform list is floor-only (lands at y=0).
    var b4 = ThrowPhysics.launch(x: 650, y: 600, vx: 0, vy: 0)
    var settled4 = false
    for _ in 0..<600 {
        let out = ThrowPhysics.step(&b4, dt: 1 / 60, bounds: platBounds, platforms: [])
        if out.settled { settled4 = true; break }
    }
    expect(settled4 && b4.y <= 0.001, "empty platforms → floor landing", &f)

    return f
}

func runPlatformFSMTests() -> [String] {
    var f: [String] = []
    let plat = Platform(minX: 600, maxX: 700, topY: 300)

    /// Drop an FSM pet from 200 px above the platform and tick until it settles.
    func droppedPet(rng: @escaping () -> CGFloat) -> BehaviorFSM {
        var fsm = BehaviorFSM(x: 650, rng: rng)
        fsm.beginDrag()
        fsm.setDraggedPosition(x: 650, y: 500)
        fsm.releaseDrag(vx: 0, vy: 0, bounds: platBounds)
        let ctx = BehaviorFSMContext(screenBounds: platBounds, statusItemX: nil,
                                     screenTop: 900, walksEnabled: false,
                                     focusSuppressed: false, platforms: [plat])
        for _ in 0..<600 {
            _ = fsm.tick(dt: 1 / 60, ctx: ctx)
            if fsm.behavior == .settle { break }
        }
        return fsm
    }

    // 1. The pet lands on the platform and comes to rest at its top.
    var pet = droppedPet(rng: { 0.5 })
    expect(pet.behavior == .settle, "pet settled after platform landing (got \(pet.behavior))", &f)
    expectNear(pet.y, 300, 1.0, "rests at platform height y=300", &f)

    // 2. Support holds: with the platform present the pet stays perched.
    let ctx = BehaviorFSMContext(screenBounds: platBounds, statusItemX: nil,
                                 screenTop: 900, walksEnabled: false,
                                 focusSuppressed: false, platforms: [plat])
    for _ in 0..<120 { _ = pet.tick(dt: 1 / 60, ctx: ctx) }   // 2 s
    expect(pet.y > 299 && pet.y < 301, "still perched at y≈300 after 2 s (y=\(pet.y))", &f)
    expect(pet.behavior != .airborne, "did not fall while the platform was present", &f)

    // 3. The platform vanishes → the pet drops.
    var ctxGone = ctx
    ctxGone.platforms = []
    _ = pet.tick(dt: 1 / 60, ctx: ctxGone)
    expect(pet.behavior == .airborne, "pet fell when the platform vanished (got \(pet.behavior))", &f)

    // 4. Walking on a platform stays within its span (constrained stroll).
    var walker = droppedPet(rng: { 0.25 })
    let ctxWalk = BehaviorFSMContext(screenBounds: platBounds, statusItemX: nil,
                                     screenTop: 900, walksEnabled: true,
                                     focusSuppressed: false, platforms: [plat])
    var fellOff = false
    var leftSpan = false
    for _ in 0..<3000 {   // ~50 s — several idle→stroll cycles
        _ = walker.tick(dt: 1 / 60, ctx: ctxWalk)
        if walker.behavior == .airborne { fellOff = true; break }
        if walker.y > 0.5 && (walker.x < 600 || walker.x > 700) { leftSpan = true; break }
    }
    expect(!fellOff, "walker never fell off the platform", &f)
    expect(!leftSpan, "walker stayed within the platform x-span", &f)

    return f
}