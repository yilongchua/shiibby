import CoreGraphics

// REQ-BEH-08 (revised true-floor model): the floor is the TRUE screen bottom;
// the Dock is a mountable platform. Covered here: auto-mount (hop up onto the
// Dock), no auto-mount for icon tops, walk-off drop, fidget accrual on Dock vs
// icon, menu-bar run stepping down off a perch, and the floor-only regression.
// Pure logic; no AppKit objects.

private func dockExpect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}
private func dockExpectNear(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat, _ msg: String, _ failures: inout [String]) {
    if abs(a - b) > tol { failures.append("\(msg): \(a) != \(b) (±\(tol))") }
}

/// Dock-like platform: 63 px above the true floor, spanning [200, 800].
private let dockPlat = Platform(minX: 200, maxX: 800, topY: 63, mountable: true)
/// Icon-like platform: same span/height but NOT mountable.
private let iconPlat = Platform(minX: 200, maxX: 800, topY: 63, mountable: false)
private let dockBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

/// Drop an FSM pet onto the given platform and tick until it comes to rest.
private func perchedOn(_ plat: Platform, rng: @escaping () -> CGFloat) -> BehaviorFSM {
    var fsm = BehaviorFSM(x: 500, rng: rng)
    fsm.beginDrag()
    fsm.setDraggedPosition(x: 500, y: plat.topY)
    fsm.releaseDrag(vx: 0, vy: 0, bounds: dockBounds)
    let ctx = BehaviorFSMContext(screenBounds: dockBounds, statusItemX: nil,
                                 screenTop: 900, walksEnabled: false,
                                 focusSuppressed: false, platforms: [plat])
    for _ in 0..<300 {
        _ = fsm.tick(dt: 1 / 60, ctx: ctx)
        if fsm.behavior == .idle { break }
    }
    return fsm
}

func runDockFloorTests() -> [String] {
    var f: [String] = []

    // 1. Auto-mount: a grounded pet inside the Dock span hops up and settles
    //    on the platform top (the Dock).
    var climber = BehaviorFSM(x: 500, rng: { 0.5 })
    let ctxDock = BehaviorFSMContext(screenBounds: dockBounds, statusItemX: nil,
                                     screenTop: 900, walksEnabled: false,
                                     focusSuppressed: false, platforms: [dockPlat])
    var wentAirborne = false
    var settledY: CGFloat = -1
    for _ in 0..<600 {
        _ = climber.tick(dt: 1 / 60, ctx: ctxDock)
        if climber.behavior == .airborne { wentAirborne = true }
        if wentAirborne && climber.behavior == .settle { settledY = climber.y; break }
    }
    dockExpect(wentAirborne, "grounded pet in the Dock span auto-mounted (went airborne)", &f)
    dockExpectNear(settledY, 63, 1.0, "settled on the Dock top y=63", &f)

    // 2. No auto-mount for non-mountable platforms (icon tops are reached by
    //    jumping / throwing, not by walking into them).
    var walker = BehaviorFSM(x: 500, rng: { 0.5 })
    let ctxIcon = BehaviorFSMContext(screenBounds: dockBounds, statusItemX: nil,
                                     screenTop: 900, walksEnabled: false,
                                     focusSuppressed: false, platforms: [iconPlat])
    for _ in 0..<120 { _ = walker.tick(dt: 1 / 60, ctx: ctxIcon) }   // 2 s
    dockExpect(walker.behavior != .airborne,
               "non-mountable platform never auto-mounts (got \(walker.behavior))", &f)
    dockExpectNear(walker.y, 0, 0.5, "stays on the true floor y=0", &f)

    // 3. Walking off the Dock edge drops the pet to the true floor.
    var perched = perchedOn(dockPlat, rng: { 0.5 })
    dockExpectNear(perched.y, 63, 1.0, "perched on the Dock at y=63 before walking off", &f)
    // Three chained left presses (combo → 9× speed) drive the target to the
    // far-left clamp, crossing the Dock's left edge (x=200) en route.
    perched.arrowWalk(dir: -1, bounds: dockBounds)
    perched.arrowWalk(dir: -1, bounds: dockBounds)
    perched.arrowWalk(dir: -1, bounds: dockBounds)
    var dropped = false
    for _ in 0..<600 {
        _ = perched.tick(dt: 1 / 60, ctx: ctxDock)
        if perched.behavior == .airborne { dropped = true }
        if dropped && perched.behavior == .settle { break }
    }
    dockExpect(dropped, "walking off the Dock edge dropped the pet", &f)
    dockExpectNear(perched.y, 0, 1.0, "landed on the true floor y=0", &f)

    // 4. Fidget accrues on the Dock (mountable): idle perched, the boredom
    //    leap fires (wait rolled to 60 s by rng 0.5).
    var fidgetDock = perchedOn(dockPlat, rng: { 0.5 })
    var fidgetFired = false
    for _ in 0..<6000 {   // 100 s
        _ = fidgetDock.tick(dt: 1 / 60, ctx: ctxDock)
        if fidgetDock.behavior == .airborne { fidgetFired = true; break }
    }
    dockExpect(fidgetFired, "boredom fidget fired while perched on the Dock", &f)

    // 4b. ...but never on icon tops (non-mountable): same setup, no leap.
    var fidgetIcon = perchedOn(iconPlat, rng: { 0.5 })
    var iconFidget = false
    for _ in 0..<6000 {   // 100 s
        _ = fidgetIcon.tick(dt: 1 / 60, ctx: ctxIcon)
        if fidgetIcon.behavior == .airborne { iconFidget = true; break }
    }
    dockExpect(!iconFidget, "fidget never fires on a non-mountable icon top", &f)
    dockExpectNear(fidgetIcon.y, 63, 1.0, "icon perch held for the whole window", &f)

    // 5. Menu-bar run steps down off a perch instead of floating at perch
    //    height: the run starts on the Dock, crosses the span edge, and the
    //    feet drop to the true floor while the run continues.
    var runner = perchedOn(dockPlat, rng: { 0.5 })
    var ctxRun = ctxDock
    ctxRun.statusItemX = 50
    runner.beginMenuBarExit()
    _ = runner.tick(dt: 1 / 60, ctx: ctxRun)
    dockExpectNear(runner.y, 63, 1.0, "menu-bar run starts on the Dock (y=63)", &f)
    for _ in 0..<359 { _ = runner.tick(dt: 1 / 60, ctx: ctxRun) }   // ~6 s total
    dockExpect(runner.behavior == .menuBarRun,
               "still running to the menu bar at ~6 s (got \(runner.behavior))", &f)
    dockExpect(runner.y <= 0.5, "feet stepped down to the true floor off the perch (y=\(runner.y))", &f)

    // 6. Regression: floor-only context (no platforms) — a grounded pet never
    //    goes airborne on its own (v0 behaviour unchanged).
    var plain = BehaviorFSM(x: 500, rng: { 0.5 })
    let ctxPlain = BehaviorFSMContext(screenBounds: dockBounds, statusItemX: nil,
                                      screenTop: 900, walksEnabled: false,
                                      focusSuppressed: false, platforms: [])
    for _ in 0..<600 { _ = plain.tick(dt: 1 / 60, ctx: ctxPlain) }   // 10 s
    dockExpect(plain.behavior != .airborne, "floor-only: pet stays grounded (no phantom mounts)", &f)
    dockExpectNear(plain.y, 0, 0.5, "floor-only: y stays 0", &f)

    return f
}