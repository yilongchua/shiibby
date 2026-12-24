import CoreGraphics

// BehaviorFSM unit tests: transition legality, constants, choreography events.

private func expect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

private func expectNear(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat, _ msg: String, _ failures: inout [String]) {
    if abs(a - b) > tol { failures.append("\(msg): \(a) != \(b) (±\(tol))") }
}

private let testBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

private func testCtx(statusX: CGFloat? = nil, suppressed: Bool = false,
                     walks: Bool = true) -> BehaviorFSMContext {
    BehaviorFSMContext(screenBounds: testBounds, statusItemX: statusX,
                       screenTop: 900, walksEnabled: walks, focusSuppressed: suppressed)
}

func runBehaviorFSMTests() -> [String] {
    var f: [String] = []

    // 1. Rest-roll distribution matches the documented weights (88/7/4/1).
    var counts = [CGFloat](repeating: 0, count: 4)
    var seed: UInt64 = 12345
    func nextRand() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((seed >> 11) & 0xFFFFF) / 0xFFFFF
    }
    for _ in 0..<10000 {
        switch ActionMix().restRoll(nextRand()) {
        case .idle: counts[0] += 1
        case .oneShot(.cute): counts[1] += 1
        case .oneShot(.wave): counts[2] += 1
        case .oneShot(.review): counts[3] += 1
        default: counts[0] += 1  // treat anything else as idle-ish
        }
    }
    expectNear(counts[0] / 10000, 0.88, 0.02, "rest roll idle ≈ 88%", &f)
    expectNear(counts[1] / 10000, 0.07, 0.015, "rest roll cute ≈ 7%", &f)
    expectNear(counts[2] / 10000, 0.04, 0.01, "rest roll wave ≈ 4%", &f)
    expectNear(counts[3] / 10000, 0.01, 0.005, "rest roll review ≈ 1%", &f)

    // 2. Walk targets land within 140–360 px of the start and inside bounds.
    seed = 999
    for _ in 0..<200 {
        let target = BehaviorFSM.rollWalkTarget(from: 700, bounds: testBounds, rng: nextRand)
        let dist = abs(target - 700)
        // Edge-steering may shorten the distance near bounds; from mid-screen it must be in range.
        expect(dist >= 139 && dist <= 361, "walk target distance \(dist) in 140–360", &f)
        expect(target >= 20 && target <= 1420, "walk target \(target) inside bounds", &f)
    }

    // 2b. With the pet's real half-width, targets keep the whole body on screen
    // and a roll that would hit an edge turns around instead of being clamped.
    seed = 4242
    for start in [CGFloat(60), 130, 700, 1310, 1380] {
        for _ in 0..<300 {
            let t = BehaviorFSM.rollWalkTarget(from: start, bounds: testBounds, halfWidth: 90, rng: nextRand)
            expect(t >= 90 && t <= 1350, "walk target \(t) from \(start) keeps 90px clearance", &f)
        }
    }
    // Near the right edge every roll must head left (turn around), never idle at the wall.
    var allLeft = true
    for _ in 0..<200 {
        let t = BehaviorFSM.rollWalkTarget(from: 1340, bounds: testBounds, halfWidth: 90, rng: nextRand)
        if t >= 1340 - 100 { allLeft = false }
    }
    expect(allLeft, "walk near the right edge turns around to the left", &f)

    // 3. Documented constants.
    expect(BehaviorFSM.walkSpeed == 42, "walk speed 42", &f)
    expect(BehaviorFSM.runSpeed == 63, "run speed 63 (1.5× walk)", &f)
    expect(BehaviorFSM.petCooldown == 12, "pet cooldown 12 s", &f)
    expect(BehaviorFSM.cornerHideAfter == 300, "corner hide 300 s", &f)
    expect(BehaviorFSM.riseDuration == 0.4, "rise duration 0.4 s", &f)

    // 4. Hover-pet: expectant one-shot + 12 s cooldown.
    //    Deterministic rng (0.0): rest rolls → idle, walk targets → 140 px left.
    var fsm = BehaviorFSM(x: 700, rng: { 0.0 })
    expect(fsm.handlePet(), "first pet fires", &f)
    if case .oneShot(.expectant) = fsm.behavior {} else {
        f.append("pet → expectant one-shot, got \(fsm.behavior)")
    }
    expect(!fsm.handlePet(), "second pet within cooldown blocked", &f)
    // Tick past the cooldown, then pet again.
    for _ in 0..<130 { _ = fsm.tick(dt: 0.1, ctx: testCtx()) }
    expect(fsm.handlePet(), "pet fires after cooldown", &f)

    // 5. Click → wave.
    fsm = BehaviorFSM(x: 700, rng: { 0.0 })
    // Let the expectant one-shot finish first.
    for _ in 0..<20 { _ = fsm.tick(dt: 0.1, ctx: testCtx()) }
    expect(fsm.handleClick(), "click fires", &f)
    if case .oneShot(.wave) = fsm.behavior {} else {
        f.append("click → wave one-shot, got \(fsm.behavior)")
    }

    // 6. Focus suppression is instant and reversible (REQ-BEH-05).
    fsm = BehaviorFSM(x: 700)
    var events = fsm.tick(dt: 1.0 / 60.0, ctx: testCtx(suppressed: true))
    expect(events.contains(.focusSuppressed), "focusSuppressed event emitted", &f)
    if case .focusHidden = fsm.behavior {} else {
        f.append("suppressed → focusHidden, got \(fsm.behavior)")
    }
    events = fsm.tick(dt: 1.0 / 60.0, ctx: testCtx(suppressed: false))
    expect(events.contains(.focusRestored), "focusRestored event emitted", &f)
    if case .idle = fsm.behavior {} else {
        f.append("restored → idle, got \(fsm.behavior)")
    }

    // 7. Menu-bar exit choreography: run → rise → hidden, with events in order.
    fsm = BehaviorFSM(x: 100)
    fsm.beginMenuBarExit()
    if case .menuBarRun = fsm.behavior {} else {
        f.append("beginMenuBarExit → menuBarRun, got \(fsm.behavior)")
    }
    var sawReached = false
    var sawHidden = false
    var prevX = fsm.x
    var ticks = 0
    // 1200 px at 63 px/s ≈ 19.05 s ≈ 1143 ticks, + 0.4 s rise (24 ticks).
    while ticks < 1400 {
        let evts = fsm.tick(dt: 1.0 / 60.0, ctx: testCtx(statusX: 1300))
        for e in evts {
            if e == .reachedMenuBar { sawReached = true }
            if e == .hideCompleted { sawHidden = true }
        }
        // Running rightward means x increased.
        expect(fsm.x >= prevX - 0.001, "run moves toward target monotonically", &f)
        prevX = fsm.x
        ticks += 1
        if sawHidden { break }
    }
    expect(sawReached, "reachedMenuBar fired", &f)
    expect(sawHidden, "hideCompleted fired", &f)
    if case .hidden = fsm.behavior {} else {
        f.append("exit ends hidden, got \(fsm.behavior)")
    }
    expectNear(fsm.x, 1300, 1, "pet arrived at status-item x", &f)
    // Can't be faster than the documented run speed allows (~1143 ticks).
    expect(ticks >= 1100, "run duration plausible (\(ticks) ticks ≥ 1100)", &f)

    // 8. Menu-bar entrance: fall with gravity → settle → showCompleted.
    fsm = BehaviorFSM(x: 1300)
    fsm.beginMenuBarEnter(screenTop: 900)
    if case .menuBarFall = fsm.behavior {} else {
        f.append("beginMenuBarEnter → menuBarFall, got \(fsm.behavior)")
    }
    var sawShow = false
    ticks = 0
    var fallTicks = 0
    while ticks < 600 {
        let evts = fsm.tick(dt: 1.0 / 60.0, ctx: testCtx(statusX: 1300))
        if case .menuBarFall = fsm.behavior { fallTicks += 1 }
        for e in evts where e == .showCompleted { sawShow = true }
        ticks += 1
        if sawShow { break }
    }
    expect(sawShow, "showCompleted fired on entrance", &f)
    // 900 px at g=560 → t = sqrt(2*900/560) ≈ 1.79 s ≈ 108 ticks; allow settle time too.
    expect(fallTicks >= 100 && fallTicks <= 200, "fall duration plausible (\(fallTicks) ticks)", &f)

    // 9. Drag → release → airborne physics → settle.
    fsm = BehaviorFSM(x: 700)
    fsm.beginDrag()
    if case .dragging = fsm.behavior {} else {
        f.append("beginDrag → dragging, got \(fsm.behavior)")
    }
    fsm.setDraggedPosition(x: 700, y: 500)
    expectNear(fsm.y, 500, 0.001, "dragged position tracked", &f)
    fsm.releaseDrag(vx: 0, vy: 0, bounds: testBounds)
    if case .airborne = fsm.behavior {} else {
        f.append("release → airborne, got \(fsm.behavior)")
    }
    var sawLanded = false
    ticks = 0
    while ticks < 600 {
        let evts = fsm.tick(dt: 1.0 / 60.0, ctx: testCtx())
        for e in evts {
            if case .landed = e { sawLanded = true }
        }
        ticks += 1
        if !fsm.airborneLike { break }
    }
    expect(sawLanded, "landed event fired after drop", &f)

    // 10. Corner parking after 300 s idle (walks enabled).
    fsm = BehaviorFSM(x: 700, rng: { 0.5 })  // deterministic: idle-wait rolls to midpoint
    var sawCorner = false
    // Skip the first walk opportunity by ticking with walks disabled briefly? No —
    // cornerWait only decrements in idle/cornerParked; a walk resets it. Use walks
    // disabled for the first stretch so idle accumulates, then enable.
    // 340 s at 0.1 s ticks. Budget absorbs the REQ-BEH-08 idle fidget leaps
    // (each pauses cornerWait accrual ~2 s without ever resetting it), so
    // cornerWait is guaranteed burned down before walks come back on.
    for _ in 0..<3400 {
        _ = fsm.tick(dt: 0.1, ctx: testCtx(walks: false))
    }
    for _ in 0..<100 {  // walks on: corner park should trigger from the idle budget
        let evts = fsm.tick(dt: 0.1, ctx: testCtx(walks: true))
        for e in evts where e == .cornerParked { sawCorner = true }
        if sawCorner { break }
    }
    expect(sawCorner, "corner parking after long idle", &f)

    // 11. Walks disabled → no walkStarted events over a long stretch.
    fsm = BehaviorFSM(x: 700)
    var sawWalk = false
    for _ in 0..<600 {  // 60 s
        let evts = fsm.tick(dt: 0.1, ctx: testCtx(walks: false))
        for e in evts {
            if case .walkStarted = e { sawWalk = true }
        }
    }
    expect(!sawWalk, "walks disabled → no walks", &f)

    // 12. REQ-BEH-04 full chain: corner park → 5 min ignored → edge hide
    //     (24 px peek) → hover → 0.8 s hop-back emergence → idle.
    //     Deterministic rng 0.5: rest rolls → idle; walk targets → middle.
    fsm = BehaviorFSM(x: 700, rng: { 0.5 })
    var sawCornerEvt = false
    var sawEdgeEvt = false
    var sawEmergeEvt = false
    // Burn the 300 s corner timer with walks disabled (ordinary walks would
    // pause the countdown and stretch it past the tick budget). 340 s leaves
    // margin for the REQ-BEH-08 idle fidget leaps, which pause accrual ~2 s
    // each without ever resetting cornerWait.
    for _ in 0..<3400 {
        _ = fsm.tick(dt: 0.1, ctx: testCtx(walks: false))
    }
    // Walks back on → corner park has priority → fires on the first tick.
    for _ in 0..<100 {
        let evts = fsm.tick(dt: 0.1, ctx: testCtx())
        for e in evts where e == .cornerParked { sawCornerEvt = true }
        if sawCornerEvt { break }
    }
    expect(sawCornerEvt, "corner park fires after 300 s ignored", &f)
    // Walk to the corner, then the 300 s edge timer burns down.
    var edgeSide: Behavior.EdgeSide?
    for _ in 0..<4000 {
        let evts = fsm.tick(dt: 0.1, ctx: testCtx())
        for e in evts {
            if case .edgeHideStarted(let s) = e { edgeSide = s; sawEdgeEvt = true }
        }
        if sawEdgeEvt { break }
    }
    expect(sawEdgeEvt, "edge hide fires after 5 min at corner", &f)
    if case .edgeHide = fsm.behavior {} else {
        f.append("state is edgeHide, got \(fsm.behavior)")
    }
    // Walk to the edge x; peek position ≈ edge ± 12 px.
    for _ in 0..<600 {
        _ = fsm.tick(dt: 0.1, ctx: testCtx())
        if abs(fsm.x - (edgeSide == .left ? 12 : 1428)) < 1.5 { break }
    }
    expect(abs(fsm.x - (edgeSide == .left ? 12 : 1428)) < 1.5,
           "pet parked at the 24 px peek (x=\(fsm.x))", &f)
    // Hover → emergence.
    expect(fsm.handleEdgePeekHover(), "peek hover triggers emergence", &f)
    if case .edgeEmerge = fsm.behavior {} else {
        f.append("state is edgeEmerge, got \(fsm.behavior)")
    }
    for _ in 0..<60 {
        let evts = fsm.tick(dt: 0.1, ctx: testCtx())
        for e in evts where e == .edgeEmergeStarted { sawEmergeEvt = true }
    }
    expect(sawEmergeEvt, "edgeEmergeStarted fired", &f)
    // 0.8 s at 0.1 ticks = 8 ticks; then idle.
    for _ in 0..<12 { _ = fsm.tick(dt: 0.1, ctx: testCtx()) }
    if case .idle = fsm.behavior {} else {
        f.append("emergence ends in idle, got \(fsm.behavior)")
    }
    // Pet back inside the screen.
    expect(fsm.x > 40 && fsm.x < 1400, "emergence hops inward (x=\(fsm.x))", &f)

    // 13. REQ-BEH-08 dock jump: launch → arc → land back on the floor.
    //     Deterministic rng 0.5 → direction +1, hop = midpoint of range.
    fsm = BehaviorFSM(x: 700, rng: { 0.5 })
    expect(fsm.beginDockJump(), "dock jump fires from idle", &f)
    if case .airborne = fsm.behavior {} else {
        f.append("dock jump → airborne, got \(fsm.behavior)")
    }
    expect(fsm.airLaunchKind == .dockJump, "airLaunchKind records dockJump", &f)
    // Apex ≈ lift²/(2g) = 380²/1120 ≈ 129 px above the floor.
    var sawApex = false
    var sawLandedJump = false
    var settledJump = false
    for _ in 0..<300 {
        let evts = fsm.tick(dt: 1.0 / 60.0, ctx: testCtx())
        if fsm.y > 100 { sawApex = true }
        for e in evts {
            if case .landed = e { sawLandedJump = true }
        }
        if case .settle = fsm.behavior { settledJump = true; break }
    }
    expect(sawApex, "dock jump reaches its apex (y > 100)", &f)
    expect(sawLandedJump, "dock jump landed event fired", &f)
    expect(settledJump, "dock jump settles back on the floor", &f)
    expectNear(fsm.y, 0, 0.001, "dock jump ends grounded at y=0", &f)
    // Jumped sideways: x moved from the launch point within drift bounds
    // (70–160 px/s over ~1.4 s of airtime ≈ 100–220 px).
    expect(fsm.x > 700 && fsm.x < 1000, "dock jump drifted right (x=\(fsm.x))", &f)

    // 14. REQ-BEH-08 gating: the autonomous walk-end leap never trips on
    //     deterministic test rng (0.5 must stay under the >0.90 threshold).
    //     Run a full idle → walk → walk-end cycle and prove the walk ended
    //     WITHOUT a dock jump (otherwise the test would be vacuous).
    expect(BehaviorFSM.dockJumpChance == 0.10, "dock jump chance is 10%", &f)
    fsm = BehaviorFSM(x: 700, rng: { 0.5 })
    var walkedThisCycle = false
    var sawWalkEnd = false
    var jumpedOnRest = false
    for _ in 0..<500 {  // 50 s at 0.1 ticks: idle wait ≈16.5 s + walk ≈6 s
        _ = fsm.tick(dt: 0.1, ctx: testCtx())
        if case .walk = fsm.behavior { walkedThisCycle = true }
        if walkedThisCycle, case .idle = fsm.behavior { sawWalkEnd = true }
        if fsm.airLaunchKind == .dockJump && fsm.behavior == .airborne {
            jumpedOnRest = true
            break
        }
    }
    expect(walkedThisCycle && sawWalkEnd, "a walk actually completed (test is not vacuous)", &f)
    expect(!jumpedOnRest, "rng 0.5 never triggers the autonomous dock jump", &f)

    // 15. REQ-BEH-08: beginDockJump is rejected from non-grounded states.
    fsm = BehaviorFSM(x: 700)
    fsm.beginDrag()
    expect(!fsm.beginDockJump(), "no dock jump while dragging", &f)
    fsm.releaseDrag(vx: 0, vy: 0, bounds: testBounds)
    expect(!fsm.beginDockJump(), "no dock jump while airborne", &f)

    // 16. REQ-BEH-08 boredom fidget: after 30–90 s of cumulative idle perched
    //     on the Dock, the pet leaps off on its own — reusing the dock-jump
    //     airborne/settle machinery. rng 0.0 rolls the wait to the 30 s floor,
    //     so the leap must fire at ~30 s and never before. Walks stay disabled
    //     so the pet remains idle and the timer accrues continuously.
    expect(BehaviorFSM.dockJumpIdleRange == 30...90, "idle fidget range is 30–90 s", &f)
    expectNear(BehaviorFSM.rollDockJumpWait({ 0.0 }), 30, 0.001, "fidget wait at floor", &f)
    expectNear(BehaviorFSM.rollDockJumpWait({ 0.5 }), 60, 0.001, "fidget wait at midpoint", &f)
    expectNear(BehaviorFSM.rollDockJumpWait({ 1.0 }), 90, 0.001, "fidget wait at ceiling", &f)
    fsm = BehaviorFSM(x: 700, rng: { 0.0 })
    var sawFidget = false
    var firedTick = -1
    for i in 0..<700 {  // 70 s budget at 0.1 s ticks
        _ = fsm.tick(dt: 0.1, ctx: testCtx(walks: false))
        if fsm.airLaunchKind == .dockJump && fsm.behavior == .airborne {
            sawFidget = true
            firedTick = i
            break
        }
    }
    expect(sawFidget, "idle fidget leap fires while perched on the Dock", &f)
    expect(firedTick >= 295 && firedTick <= 320,
           "fidget respects the 30 s floor (fired at tick \(firedTick))", &f)
    // The leap lands back on the Dock floor with the normal settle. ThrowPhysics
    // clamps steps to 1/30 s, so at dt=0.1 the ~1.6 s flight + 0.3 s settle takes
    // ~52 ticks; 80 leaves margin. (dockJumpWait was re-rolled to 30 at launch,
    // so the trailing idle ticks can't re-fire a fidget.)
    for _ in 0..<80 { _ = fsm.tick(dt: 0.1, ctx: testCtx(walks: false)) }
    if case .idle = fsm.behavior {} else {
        f.append("fidget settles back to idle, got \(fsm.behavior)")
    }
    expectNear(fsm.y, 0, 0.001, "fidget lands back on the Dock floor", &f)
    // User interaction re-rolls the fidget timer: pet right after the landing,
    // then prove no second leap within the next 25 s (below the 30 s floor).
    expect(fsm.handlePet(), "pet fires after fidget settle", &f)
    var secondFidget = false
    for _ in 0..<250 {  // 25 s of idle — under the 30 s floor
        _ = fsm.tick(dt: 0.1, ctx: testCtx(walks: false))
        if fsm.airLaunchKind == .dockJump && fsm.behavior == .airborne {
            secondFidget = true
            break
        }
    }
    expect(!secondFidget, "interaction resets the fidget timer (no leap within 25 s)", &f)

    // 17. REQ-BEH-10 arrow-key control: ← / → directional walk + facing, key-up
    //     stops, ↑ jumps, and arrow-walk is rejected mid-air.
    fsm = BehaviorFSM(x: 700, rng: { 0.5 })
    fsm.arrowWalk(dir: 1, bounds: testBounds)
    if case .walk = fsm.behavior {} else { f.append("arrow → walk, got \(fsm.behavior)") }
    expect(fsm.facingRight, "arrow-right faces right", &f)
    let ax0 = fsm.x
    for _ in 0..<5 { _ = fsm.tick(dt: 0.1, ctx: testCtx()) }
    expect(fsm.x > ax0, "arrow-right advances the pet (x \(ax0) → \(fsm.x))", &f)
    fsm.arrowWalk(dir: -1, bounds: testBounds)
    expect(!fsm.facingRight, "arrow-left faces left", &f)
    fsm.arrowStop()
    if case .idle = fsm.behavior {} else { f.append("arrowStop → idle, got \(fsm.behavior)") }
    fsm = BehaviorFSM(x: 700, rng: { 0.5 })
    expect(fsm.beginDockJump(direction: 1), "arrow-up jump fires from idle", &f)
    expect(fsm.airLaunchKind == .dockJump, "arrow-up uses the dock-jump leap", &f)
    fsm.arrowWalk(dir: 1, bounds: testBounds)
    if case .airborne = fsm.behavior {} else { f.append("arrowWalk ignored while airborne, got \(fsm.behavior)") }

    // 18. REQ-BEH-11 double jump: ↑ from the ground is the first leap; ↑ again
    //     mid-air adds one extra impulse; a third is refused (max 2 per airtime).
    fsm = BehaviorFSM(x: 700, rng: { 0.5 })
    expect(fsm.beginDockJump(direction: 1), "first jump fires from idle", &f)
    expect(fsm.tryDoubleJump(), "double jump fires mid-air", &f)
    if case .airborne = fsm.behavior {} else { f.append("still airborne after double jump") }
    expect(!fsm.tryDoubleJump(), "third jump refused (max 2 per airtime)", &f)

    // 19. REQ-BEH-11 arrow combo: the step multiplier triples per chained press
    //     and is capped at 9×.
    expect(BehaviorFSM.arrowStepMultiplier(combo: 1) == 1, "combo ×1", &f)
    expect(BehaviorFSM.arrowStepMultiplier(combo: 2) == 3, "combo ×3", &f)
    expect(BehaviorFSM.arrowStepMultiplier(combo: 3) == 9, "combo ×9", &f)
    expect(BehaviorFSM.arrowStepMultiplier(combo: 8) == 9, "combo capped at ×9", &f)

    return f
}

private extension BehaviorFSM {
    /// Test helper: true while the pet is in any airborne-ish state.
    var airborneLike: Bool {
        if case .airborne = behavior { return true }
        if case .settle = behavior { return true }
        return false
    }
}
