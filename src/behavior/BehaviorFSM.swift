import CoreGraphics

/// Pure behavior state machine (wireframes §2–§3). No AppKit: the controller
/// feeds context flags + input events and consumes events/positions each tick.
/// Constants are the ones mined from desktop-pet-dog / clawd-on-desk analysis.

struct BehaviorFSMContext {
    var screenBounds: CGRect        // walkable area, y-up (feet rest on bounds.minY)
    var statusItemX: CGFloat?       // live menu-bar x for the exit animation
    var screenTop: CGFloat = 0
    var walksEnabled: Bool = true
    var focusSuppressed: Bool = false   // typing / fullscreen / media frontmost
    /// REQ-BEH-09 / REQ-BEH-08: platform surfaces above the floor (desktop
    /// icon tops; the Dock), same y-up screen-local space with y = 0 at the
    /// TRUE screen bottom. Empty = floor-only (v0 behaviour). A `mountable`
    /// platform (the Dock) is auto-hopped onto by a grounded pet entering its
    /// span.
    var platforms: [Platform] = []
    /// Half the pet's drawn width (px). Walk targets, corner parking and
    /// thrown-body wall hits keep the pet's whole body on screen instead of
    /// only its feet point. 0 = legacy margins.
    var halfWidth: CGFloat = 0
    /// REQ-BEH-13: what this pet may start by itself; empty = switched off.
    var activities: [Activity] = []
    /// Late evening and night: naps become the most likely activity.
    var isNight = false
}

/// REQ-BEH-13: things a pet does with a prop. Raw values are motion names.
enum Activity: String, CaseIterable {
    case eat, drink, sleep, swing, hill, tail

    var title: String {
        switch self {
        case .eat: return "Eat"
        case .drink: return "Drink water"
        case .sleep: return "Take a nap"
        case .swing: return "Ride the swing"
        case .hill: return "Run up a hill"
        case .tail: return "Chase tail"
        }
    }

    /// Seconds to keep a repeating movement going.
    var duration: CGFloat {
        switch self {
        case .eat: return 9
        case .drink: return 7
        case .sleep: return 60
        case .swing: return 14
        case .hill: return 5
        case .tail: return 5
        }
    }
}

enum OneShotBehavior: Equatable {
    case cute, wave, jump, review, expectant

    var duration: CGFloat {
        switch self {
        case .cute: return 2.0
        case .wave: return 1.5
        case .jump: return 1.0
        case .review: return 3.0
        case .expectant: return 1.2
        }
    }
}

/// Why a body is airborne — the controller picks the animation from this.
enum AirLaunchKind: Equatable { case dropped, thrown, dockJump }

enum Behavior: Equatable {
    case idle
    case walk
    case oneShot(OneShotBehavior)
    case activity(Activity)
    case dragging
    case airborne
    case settle
    case menuBarRun
    case menuBarRise(progress: CGFloat)
    case menuBarFall
    case hidden
    case focusHidden
    case cornerParked
    /// Edge-hide (REQ-BEH-04): retreated to a screen edge leaving a 24 px peek.
    case edgeHide(side: EdgeSide)
    /// ~0.8 s hop-back emergence from an edge peek back to idle.
    case edgeEmerge(progress: CGFloat)

    enum EdgeSide: Equatable { case left, right }
}

enum FSMEvent: Equatable {
    case walkStarted(targetX: CGFloat)
    case behaviorEnded
    case petted
    case clicked
    case landed(impactSpeed: CGFloat, squash: CGFloat)
    case reachedMenuBar
    case hideCompleted
    case fallStarted
    case showCompleted
    case focusSuppressed
    case focusRestored
    case cornerParked
    case edgeHideStarted(side: Behavior.EdgeSide)
    case edgeEmergeStarted
}

struct BehaviorFSM {
    // Documented constants (wireframes §2–§3, §9).
    static let walkSpeed: CGFloat = 42          // px/s
    static let runSpeed: CGFloat = 63           // 1.5 × walk — menu-bar exit run
    // REQ-BEH-11: arrow-movement combo — each chained ←/→ press triples the step
    // and the arrow-walk speed. Base step, chain window, and multiplier cap.
    static let arrowBaseStep: CGFloat = 70
    static let arrowComboWindow: CGFloat = 0.7
    static let arrowComboMaxMultiplier: CGFloat = 9
    static let petCooldown: CGFloat = 12        // s between hover-pet reactions
    static let cornerHideAfter: CGFloat = 300   // s of idle before corner parking
    static let riseDuration: CGFloat = 0.4      // menu-bar shrink-and-rise
    static let settleDuration: CGFloat = 0.3    // post-landing squash recovery
    static let walkTargetRange: ClosedRange<CGFloat> = 140...360
    static let idleBeforeWalkRange: ClosedRange<CGFloat> = 8...25
    // REQ-BEH-04 edge-hide chain.
    static let edgeWaitAfter: CGFloat = 300     // s ignored at corner → edge hide
    static let edgePeekWidth: CGFloat = 24      // px of dog left visible at edge
    static let emergeDuration: CGFloat = 0.8    // s hop-back emergence
    static let emergeHopIn: CGFloat = 150       // px inward on emergence
    // REQ-BEH-08 dock perch & jump-off.
    static let dockJumpChance: CGFloat = 0.10   // autonomous leap-off chance per walk end
    static let dockJumpLift: CGFloat = 380      // px/s upward launch velocity
    static let dockJumpHopRange: ClosedRange<CGFloat> = 70...160  // px/s horizontal drift
    // REQ-BEH-08 idle fidget: cumulative seconds perched + idle (on the Dock
    // platform or the floor) before the pet leaps off on its own (re-rolled
    // after every leap). Icon tops never accrue.
    static let dockJumpIdleRange: ClosedRange<CGFloat> = 30...90

    // MARK: state

    private(set) var behavior: Behavior = .idle
    private(set) var x: CGFloat = 0
    private(set) var y: CGFloat = 0             // feet height above floor (0 = grounded)
    private(set) var facingRight = true
    /// Visual squash 0...1 (1 = fully squashed) — controller maps to scaleY.
    private(set) var squash: CGFloat = 0
    /// 0...1 shrink for the menu-bar rise (scale = 1 - 0.8 * riseProgress).
    private(set) var riseProgress: CGFloat = 0

    /// How long each one-shot lasts; picture pets use the length of their artwork.
    var oneShotDuration: (OneShotBehavior) -> CGFloat = { $0.duration }

    /// How long an activity lasts, and how far from its start (right, up) the
    /// pet is when it ends. Picture pets use their artwork.
    var activityDuration: (Activity) -> CGFloat = { $0.duration }
    var activityExit: (Activity) -> CGVector = { _ in .zero }
    /// Room an activity needs on the left and right of the feet, facing right.
    var activityReach: (Activity) -> (back: CGFloat, front: CGFloat) = { _ in (0, 0) }
    static let activityWaitRange: ClosedRange<CGFloat> = 60...180   // s of rest between activities
    private var activityWait: CGFloat
    private(set) var lastActivity: Activity?

    private var behaviorTime: CGFloat = 0
    private var idleWait: CGFloat = 0
    private var nextWalkIn: CGFloat
    /// REQ-BEH-08 idle fidget: seconds of cumulative perch-idle left before the
    /// pet leaps off on its own. Accrues while grounded + idle on the floor or
    /// a mountable platform (the Dock) — never on icon tops; re-rolled after
    /// every leap; reset by user interaction.
    private var dockJumpWait: CGFloat
    private var petReadyIn: CGFloat = 0
    private var cornerWait: CGFloat = BehaviorFSM.cornerHideAfter
    private var edgeWait: CGFloat = BehaviorFSM.edgeWaitAfter
    private var walkTarget: CGFloat = 0
    private var cornerReached = false
    private var arrowWalking = false   // REQ-BEH-10: user is driving the walk with arrow keys
    // REQ-BEH-11: double jump + arrow-movement combo state.
    private var jumpCount = 0            // jumps used this airtime (max 2)
    private var arrowCombo = 0           // consecutive same-direction ←/→ presses
    private var arrowComboDir: CGFloat = 0
    private var arrowComboTimer: CGFloat = 0
    private var arrowSpeedMult: CGFloat = 1
    private var airBody: ThrowPhysics.Body?
    /// Why the current airborne body launched (animation hint for the controller).
    private(set) var airLaunchKind: AirLaunchKind = .dropped
    private var edgeEmergeFired = false
    private var edgeEmergeFrom: CGFloat = 0
    private var edgeEmergeTo: CGFloat = 0
    private var rng: () -> CGFloat

    init(x: CGFloat, y: CGFloat = 0, rng: @escaping () -> CGFloat = { CGFloat.random(in: 0..<1) }) {
        self.x = x
        self.y = y
        self.rng = rng
        self.nextWalkIn = Self.rollIdleBeforeWalk(rng)
        self.dockJumpWait = Self.rollDockJumpWait(rng)
        self.activityWait = Self.rollActivityWait(rng)
    }

    // MARK: pure helpers (testable without ticking)

    /// REQ-BEH-11: movement multiplier for the Nth consecutive arrow press.
    /// Each chained press triples the step (and arrow-walk speed); capped at 9×
    /// so the pet never teleports. combo 1 → 1×, 2 → 3×, 3+ → 9×.
    static func arrowStepMultiplier(combo: Int) -> CGFloat {
        var m: CGFloat = 1
        let exp = min(max(0, combo - 1), 2)   // 3^0, 3^1, 3^2 → capped at 9×
        for _ in 0..<exp { m *= 3 }
        return min(m, arrowComboMaxMultiplier)
    }

    /// Wireframes §3 rest roll after each behavior ends:
    /// 88% idle, 7% cute, 4% wave, 1% review.
    static func restRoll(_ r: CGFloat) -> Behavior {
        if r < 0.88 { return .idle }
        if r < 0.95 { return .oneShot(.cute) }
        if r < 0.99 { return .oneShot(.wave) }
        return .oneShot(.review)
    }

    static func rollIdleBeforeWalk(_ rng: () -> CGFloat) -> CGFloat {
        idleBeforeWalkRange.lowerBound + rng() * (idleBeforeWalkRange.upperBound - idleBeforeWalkRange.lowerBound)
    }

    static func rollActivityWait(_ rng: () -> CGFloat) -> CGFloat {
        activityWaitRange.lowerBound + rng() * (activityWaitRange.upperBound - activityWaitRange.lowerBound)
    }

    /// Any activity except the last one; at night a nap six times in ten.
    static func pickActivity(from all: [Activity], last: Activity?, isNight: Bool, rng: () -> CGFloat) -> Activity? {
        let fresh = all.filter { $0 != last }
        let choices = fresh.isEmpty ? all : fresh
        guard !choices.isEmpty else { return nil }
        if isNight, choices.contains(.sleep), rng() < 0.6 { return .sleep }
        return choices[min(choices.count - 1, Int(rng() * CGFloat(choices.count)))]
    }

    static func rollDockJumpWait(_ rng: () -> CGFloat) -> CGFloat {
        dockJumpIdleRange.lowerBound + rng() * (dockJumpIdleRange.upperBound - dockJumpIdleRange.lowerBound)
    }

    /// `halfWidth` is half the drawn pet width: the feet point never gets closer
    /// to a screen edge than that, so the body stays fully visible. A roll that
    /// would run past an edge turns around and walks the other way.
    static func rollWalkTarget(from x: CGFloat, bounds: CGRect, halfWidth: CGFloat = 0,
                               rng: () -> CGFloat) -> CGFloat {
        let dist = walkTargetRange.lowerBound + rng() * (walkTargetRange.upperBound - walkTargetRange.lowerBound)
        let dir: CGFloat = rng() < 0.5 ? -1 : 1
        let lo = bounds.minX + max(20, halfWidth)
        let hi = bounds.maxX - max(20, halfWidth)
        var target = x + dir * dist
        // Change direction instead of walking into (or along) an edge.
        if target < lo || target > hi { target = x - dir * dist }
        return min(max(target, lo), hi)
    }

    /// Animation the controller should render for the current behavior.
    var animationHint: String {
        switch behavior {
        case .idle, .cornerParked, .edgeHide: return "idle"
        case .walk: return "walk"
        case .oneShot(let o):
            switch o {
            case .cute: return "cute"
            case .wave: return "wave"
            case .jump: return "jump"
            case .review: return "review"
            case .expectant: return "expectant"
            }
        case .activity(let a): return a.rawValue
        case .dragging: return "dragged"
        case .airborne, .menuBarFall: return "falling"
        case .settle: return "landed"
        case .menuBarRun: return "run"
        case .menuBarRise: return "rising"
        case .edgeEmerge: return "jump"
        case .hidden, .focusHidden: return "hidden"
        }
    }

    // MARK: input events

    /// Hover-pet reaction (≥84 px sweeps feed PettingDetector; this applies the
    /// 12 s cooldown + expectant one-shot). Returns true when the reaction fired.
    @discardableResult
    mutating func handlePet() -> Bool {
        guard petReadyIn <= 0 else { return false }
        switch behavior {
        case .idle, .cornerParked, .walk, .edgeHide, .activity:
            break
        default:
            return false
        }
        if case .activity = behavior { leaveActivity() }
        petReadyIn = BehaviorFSM.petCooldown
        cornerWait = BehaviorFSM.cornerHideAfter
        edgeWait = BehaviorFSM.edgeWaitAfter
        dockJumpWait = Self.rollDockJumpWait(rng)
        if case .edgeHide = behavior {
            // Petting the 24 px peek also triggers the hop-back emergence.
            beginEdgeEmerge()
            return true
        }
        behavior = .oneShot(.expectant)
        behaviorTime = 0
        return true
    }

    /// Hover over the edge peek → ~0.8 s hop-back emergence (REQ-BEH-04).
    /// Returns true when the emergence started.
    @discardableResult
    mutating func handleEdgePeekHover() -> Bool {
        guard case .edgeHide = behavior else { return false }
        beginEdgeEmerge()
        return true
    }

    private mutating func beginEdgeEmerge() {
        edgeEmergeFired = false
        // Hop inward from the peek by emergeHopIn px (direction: away from
        // whichever edge we're tucked against).
        edgeEmergeFrom = x
        if case .edgeHide(let side) = behavior {
            edgeEmergeTo = side == .left
                ? x + BehaviorFSM.emergeHopIn
                : x - BehaviorFSM.emergeHopIn
        } else {
            edgeEmergeTo = x
        }
        behavior = .edgeEmerge(progress: 0)
        behaviorTime = 0
        cornerWait = BehaviorFSM.cornerHideAfter
        edgeWait = BehaviorFSM.edgeWaitAfter
        dockJumpWait = Self.rollDockJumpWait(rng)
    }

    /// Click reaction: quick wave.
    @discardableResult
    mutating func handleClick() -> Bool {
        switch behavior {
        case .idle, .cornerParked, .walk, .edgeHide, .activity:
            break
        default:
            return false
        }
        cornerWait = BehaviorFSM.cornerHideAfter
        edgeWait = BehaviorFSM.edgeWaitAfter
        dockJumpWait = Self.rollDockJumpWait(rng)
        if case .edgeHide = behavior {
            beginEdgeEmerge()
            return true
        }
        behavior = .oneShot(.wave)
        behaviorTime = 0
        return true
    }

    /// REQ-BEH-13: start an activity from rest. Steps in from a screen edge or
    /// turns round when the prop would not fit. Only on the floor or the Dock.
    @discardableResult
    mutating func beginActivity(_ a: Activity, ctx: BehaviorFSMContext) -> Bool {
        switch behavior {
        case .idle, .walk, .oneShot, .cornerParked, .activity: break
        default: return false
        }
        guard y <= 0.5 || standingPlatform(ctx)?.mountable == true else { return false }
        let reach = activityReach(a), b = ctx.screenBounds
        func fits(right: Bool) -> Bool {
            x - (right ? reach.back : reach.front) >= b.minX && x + (right ? reach.front : reach.back) <= b.maxX
        }
        if !fits(right: facingRight), fits(right: !facingRight) { facingRight.toggle() }
        if !fits(right: facingRight) {
            let left = facingRight ? reach.back : reach.front, right = facingRight ? reach.front : reach.back
            x = max(b.minX + left, min(b.maxX - right, x))
        }
        behavior = .activity(a)
        behaviorTime = 0
        lastActivity = a
        arrowWalking = false
        activityWait = Self.rollActivityWait(rng)
        return true
    }

    /// Stop where the pet is drawn: part-way up the hill or on the swing it
    /// hops down from there instead of jumping back to where it started.
    /// Returns true when it is now in the air.
    @discardableResult
    private mutating func leaveActivity(finished: Bool = false) -> Bool {
        guard case .activity(let a) = behavior else { return false }
        idleWait = 0
        nextWalkIn = Self.rollIdleBeforeWalk(rng)
        behaviorTime = 0
        behavior = .idle
        let out = activityExit(a)
        guard finished, out.dy > 1 else { return false }
        let dir: CGFloat = facingRight ? 1 : -1
        x += out.dx * dir
        airBody = ThrowPhysics.launch(x: x, y: max(0, y) + out.dy, vx: dir * 45, vy: 90)
        y = max(0, y) + out.dy
        airLaunchKind = .dockJump
        jumpCount = 1
        behavior = .airborne
        return true
    }

    mutating func beginDrag() {
        behavior = .dragging
        behaviorTime = 0
        cornerWait = BehaviorFSM.cornerHideAfter
        edgeWait = BehaviorFSM.edgeWaitAfter
        dockJumpWait = Self.rollDockJumpWait(rng)
        airBody = nil
    }

    mutating func setDraggedPosition(x: CGFloat, y: CGFloat) {
        guard behavior == .dragging else { return }
        self.x = x
        self.y = y
    }

    /// Release in air → gravity drop (wireframes §3). Any release is airborne.
    mutating func releaseDrag(vx: CGFloat, vy: CGFloat, bounds: CGRect) {
        guard behavior == .dragging else { return }
        airBody = ThrowPhysics.launch(x: x, y: y, vx: vx, vy: vy)
        airLaunchKind = .thrown
        behavior = .airborne
        behaviorTime = 0
    }

    /// REQ-BEH-08 "jump off the dock": a physical leap from the current perch.
    /// Launches the body upward + sideways; the existing airborne physics
    /// carries it back down onto whatever surface is beneath (Dock platform or
    /// the true floor) with a landing squash. Only fires from grounded states.
    /// Returns true when it fired.
    @discardableResult
    mutating func beginDockJump(direction: CGFloat? = nil, resetsIgnoredTimers: Bool = true) -> Bool {
        switch behavior {
        case .idle, .walk, .oneShot, .activity, .cornerParked, .edgeHide:
            break
        default:
            return false
        }
        let dir: CGFloat = direction ?? (rng() < 0.5 ? -1 : 1)
        let hop = Self.dockJumpHopRange.lowerBound
            + rng() * (Self.dockJumpHopRange.upperBound - Self.dockJumpHopRange.lowerBound)
        airLaunchKind = .dockJump
        airBody = ThrowPhysics.launch(x: x, y: max(y, 0), vx: dir * hop, vy: Self.dockJumpLift)
        behavior = .airborne
        behaviorTime = 0
        squash = 0
        arrowWalking = false
        jumpCount = 1   // REQ-BEH-11: first jump of this airtime
        // Re-roll the idle-fidget timer so the next autonomous leap is a fresh
        // 30–90 s away, whichever trigger fired this one.
        dockJumpWait = Self.rollDockJumpWait(rng)
        // The boredom fidget passes resetsIgnoredTimers: false — a leap fired by
        // idling must not starve the corner-park / edge-hide ignore chain. Only
        // a deliberate leap (double-click) or real interaction resets those.
        if resetsIgnoredTimers {
            cornerWait = BehaviorFSM.cornerHideAfter
            edgeWait = BehaviorFSM.edgeWaitAfter
        }
        return true
    }

    /// REQ-BEH-11: double jump — ↑ pressed again while airborne adds one extra
    /// upward impulse per airtime (max two jumps total). Horizontal velocity is
    /// preserved; only the vertical launch is reset. Returns true when it fired.
    @discardableResult
    mutating func tryDoubleJump() -> Bool {
        guard behavior == .airborne, jumpCount < 2, var body = airBody else { return false }
        body.vy = BehaviorFSM.dockJumpLift
        airBody = body
        airLaunchKind = .dockJump   // play the jump pose on the second rise too
        jumpCount += 1
        return true
    }

    /// REQ-BEH-10: arrow-key control — nudge the pet horizontally. Each press
    /// (or OS key-repeat) extends a short walk toward `dir` (+1 right, -1 left);
    /// key-up stops it (`arrowStop`). Only from grounded, controllable states.
    /// Active control, so it resets the idle / corner-park / edge-hide / fidget
    /// timers just like a click or pet.
    mutating func arrowWalk(dir: CGFloat, bounds: CGRect, halfWidth: CGFloat = 0) {
        switch behavior {
        case .idle, .walk, .oneShot, .activity, .cornerParked:
            break
        default:
            return
        }
        // REQ-BEH-11: chaining presses in the same direction within the combo
        // window triples this press's movement (step AND arrow-walk speed); a
        // pause, a direction change, or landing resets the chain.
        if arrowComboTimer > 0, dir == arrowComboDir {
            arrowCombo += 1
        } else {
            arrowCombo = 1
        }
        arrowComboDir = dir
        arrowComboTimer = BehaviorFSM.arrowComboWindow
        let mult = BehaviorFSM.arrowStepMultiplier(combo: arrowCombo)
        arrowSpeedMult = mult
        let step = BehaviorFSM.arrowBaseStep * mult
        let lo = bounds.minX + max(20, halfWidth)
        let hi = bounds.maxX - max(20, halfWidth)
        walkTarget = min(hi, max(lo, x + dir * step))
        facingRight = dir > 0
        behavior = .walk
        behaviorTime = 0
        arrowWalking = true
        idleWait = 0
        cornerWait = BehaviorFSM.cornerHideAfter
        edgeWait = BehaviorFSM.edgeWaitAfter
        dockJumpWait = Self.rollDockJumpWait(rng)
    }

    /// REQ-BEH-10: arrow key released → stop an arrow-driven walk promptly so the
    /// pet doesn't glide on. No-op unless the current walk was arrow-driven.
    mutating func arrowStop() {
        arrowCombo = 0
        arrowComboTimer = 0
        guard arrowWalking, case .walk = behavior else { arrowWalking = false; return }
        walkTarget = x
        behavior = .idle
        behaviorTime = 0
        idleWait = 0
        nextWalkIn = Self.rollIdleBeforeWalk(rng)
        arrowWalking = false
    }

    /// Meeting start / manual hide → run into the menu bar (§9).
    mutating func beginMenuBarExit() {
        if case .hidden = behavior { return }
        if case .menuBarRun = behavior { return }
        if case .menuBarRise = behavior { return }
        behavior = .menuBarRun
        behaviorTime = 0
        riseProgress = 0
        squash = 0
        airBody = nil
    }

    /// Meeting end / Show → re-enter: appear at top, drop with gravity (§9).
    mutating func beginMenuBarEnter(screenTop: CGFloat) {
        behavior = .menuBarFall
        behaviorTime = 0
        y = max(screenTop, 0)
        airBody = ThrowPhysics.launch(x: x, y: y, vx: 0, vy: 0)
        airLaunchKind = .dropped
        riseProgress = 0
        squash = 0
    }

    // MARK: tick

    mutating func tick(dt: CGFloat, ctx: BehaviorFSMContext) -> [FSMEvent] {
        var events: [FSMEvent] = []
        let d = min(dt, 0.1)
        behaviorTime += d
        if petReadyIn > 0 { petReadyIn -= d }
        // REQ-BEH-11: expire the arrow-combo chain when presses pause.
        if arrowComboTimer > 0 {
            arrowComboTimer = max(0, arrowComboTimer - d)
            if arrowComboTimer == 0 { arrowCombo = 0 }
        }

        // Focus suppression is authoritative, except during hidden/menu-bar
        // choreography (REQ-BEH-05: focus-guard hiding is instant).
        switch behavior {
        case .hidden, .menuBarRun, .menuBarRise, .menuBarFall:
            break
        default:
            if ctx.focusSuppressed && behavior != .focusHidden {
                behavior = .focusHidden
                behaviorTime = 0
                events.append(.focusSuppressed)
            } else if !ctx.focusSuppressed && behavior == .focusHidden {
                behavior = .idle
                behaviorTime = 0
                idleWait = 0
                nextWalkIn = Self.rollIdleBeforeWalk(rng)
                events.append(.focusRestored)
            }
        }
        if behavior == .focusHidden || behavior == .hidden { return events }

        // REQ-BEH-09: platform support. A grounded pet above the floor that is
        // no longer over a platform (walked off, or the platform moved away)
        // drops. REQ-BEH-08 (revised): a grounded pet on the floor that enters
        // a mountable platform's span (the Dock) hops up onto it. Both are
        // no-ops on the plain floor, so v0 is unchanged.
        switch behavior {
        case .idle, .walk, .cornerParked, .edgeHide, .oneShot, .activity:
            applyPlatformSupport(ctx: ctx)
            applyAutoMount(ctx: ctx)
        default:
            break
        }

        switch behavior {
        case .idle, .cornerParked:
            cornerWait = max(0, cornerWait - d)
            if behavior == .idle {
                idleWait += d
                // REQ-BEH-08 boredom fidget: after 30–90 s of cumulative idle
                // perched — on the Dock platform or the desktop floor — leap
                // off on our own. The same launch → arc → land-with-squash
                // machinery as the other triggers. Accrues only while grounded
                // + idle on the floor (y ≈ 0) or a mountable platform; icon
                // tops never accrue; pauses during walks / hidden states. The
                // leap passes resetsIgnoredTimers: false so it can never
                // starve the corner-park / edge-hide ignore chain.
                let perched = y <= 0.5 || (standingPlatform(ctx)?.mountable ?? false)
                if perched, !ctx.activities.isEmpty {
                    activityWait -= d
                    if activityWait <= 0,
                       let next = Self.pickActivity(from: ctx.activities, last: lastActivity,
                                                    isNight: ctx.isNight, rng: rng),
                       beginActivity(next, ctx: ctx) {
                        return events
                    }
                }
                if perched {
                    dockJumpWait -= d
                    if dockJumpWait <= 0 {
                        _ = beginDockJump(resetsIgnoredTimers: false)
                        return events
                    }
                }
                if cornerWait <= 0 && ctx.walksEnabled && standingPlatform(ctx) == nil {
                    // Ignored for 5 min (REQ-BEH-04): park at the nearest
                    // bottom corner. Takes priority over ordinary walking.
                    // Skipped while perched on a platform (REQ-BEH-09) — the
                    // corner target is off-perch and would drop the pet.
                    cornerReached = false
                    edgeWait = BehaviorFSM.edgeWaitAfter
                    let cornerInset = max(30, ctx.halfWidth)
                    walkTarget = (x < ctx.screenBounds.midX) ? ctx.screenBounds.minX + cornerInset : ctx.screenBounds.maxX - cornerInset
                    facingRight = walkTarget > x
                    behavior = .cornerParked
                    behaviorTime = 0
                    events.append(.cornerParked)
                    events.append(.walkStarted(targetX: walkTarget))
                } else if ctx.walksEnabled && idleWait >= nextWalkIn {
                    startWalk(ctx: ctx)
                    events.append(.walkStarted(targetX: walkTarget))
                }
            } else {
                // cornerParked: walk to the corner, then stay put.
                if !cornerReached {
                    stepTowardWalk(ctx: ctx, d: d)
                    if abs(x - walkTarget) < 2 {
                        cornerReached = true
                        behaviorTime = 0
                    }
                } else {
                    // REQ-BEH-04: ignored 5 min at the corner → retreat to the
                    // screen edge leaving a 24 px peek.
                    edgeWait = max(0, edgeWait - d)
                    if edgeWait <= 0 {
                        let side: Behavior.EdgeSide =
                            walkTarget < ctx.screenBounds.midX ? .left : .right
                        walkTarget = side == .left
                            ? ctx.screenBounds.minX + BehaviorFSM.edgePeekWidth / 2
                            : ctx.screenBounds.maxX - BehaviorFSM.edgePeekWidth / 2
                        behavior = .edgeHide(side: side)
                        behaviorTime = 0
                        events.append(.edgeHideStarted(side: side))
                    }
                }
            }

        case .walk:
            stepTowardWalk(ctx: ctx, d: d)
            if abs(x - walkTarget) < 2 {
                x = walkTarget
                // REQ-BEH-08: sometimes leap off the dock perch instead of
                // resting. Gated as rng() > 1 - chance so deterministic test
                // rng (0.0 / 0.5) never trips it.
                if rng() > 1.0 - BehaviorFSM.dockJumpChance {
                    _ = beginDockJump()
                } else {
                    behavior = BehaviorFSM.restRoll(rng())
                }
                arrowWalking = false
                behaviorTime = 0
                idleWait = 0
                nextWalkIn = Self.rollIdleBeforeWalk(rng)
                events.append(.behaviorEnded)
            }

        case .oneShot(let o):
            if behaviorTime >= oneShotDuration(o) {
                behavior = BehaviorFSM.restRoll(rng())
                behaviorTime = 0
                idleWait = 0
                nextWalkIn = Self.rollIdleBeforeWalk(rng)
                events.append(.behaviorEnded)
            }

        case .activity(let a):
            if behaviorTime >= activityDuration(a) {
                leaveActivity(finished: true)
                events.append(.behaviorEnded)
            }

        case .dragging:
            break // position driven by the controller

        case .airborne:
            guard var body = airBody else { break }
            let out = ThrowPhysics.step(&body, dt: d, bounds: ctx.screenBounds,
                                        platforms: ctx.platforms, halfWidth: ctx.halfWidth)
            airBody = body   // persist the stepped body — otherwise every tick
                             // re-simulates from the original launch state
            x = body.x
            y = max(0, body.y)   // controller passes screen-local bounds (floor = 0)
            facingRight = body.vx >= 0
            if out.landed {
                squash = ThrowPhysics.squashFactor(forImpactSpeed: out.impactSpeed)
                events.append(.landed(impactSpeed: out.impactSpeed, squash: squash))
            }
            if out.settled {
                airBody = nil
                behavior = .settle
                behaviorTime = 0
            }

        case .settle:
            jumpCount = 0   // REQ-BEH-11: airtime over — double jump available again
            squash = max(0, squash * (1 - d / BehaviorFSM.settleDuration))
            if behaviorTime >= BehaviorFSM.settleDuration {
                squash = 0
                behavior = BehaviorFSM.restRoll(rng())
                behaviorTime = 0
                idleWait = 0
                nextWalkIn = Self.rollIdleBeforeWalk(rng)
                events.append(.behaviorEnded)
            }

        case .menuBarRun:
            // Ground-follow (REQ-BEH-08 revised): the run crosses whatever
            // surfaces exist — stepping off a perch (Dock / icon span) drops
            // the feet to the true floor instead of floating at perch height
            // across open desktop.
            if y > 0.5 && standingPlatform(ctx) == nil { y = 0 }
            guard let targetX = ctx.statusItemX else {
                // No status item located yet — hold position.
                break
            }
            let dx = targetX - x
            let stepDist = BehaviorFSM.runSpeed * d
            if abs(dx) <= stepDist {
                x = targetX
                behavior = .menuBarRise(progress: 0)
                events.append(.reachedMenuBar)
            } else {
                x += dx > 0 ? stepDist : -stepDist
                facingRight = dx > 0
            }

        case .menuBarRise(var progress):
            progress += d / BehaviorFSM.riseDuration
            if progress >= 1 {
                riseProgress = 1
                behavior = .hidden
                behaviorTime = 0
                events.append(.hideCompleted)
            } else {
                riseProgress = progress
                behavior = .menuBarRise(progress: progress)
                // y climbs to the screen top while shrinking (controller reads riseProgress).
                y = ctx.screenTop * min(1, progress)
            }

        case .menuBarFall:
            guard var body = airBody else {
                behavior = .idle
                break
            }
            let out = ThrowPhysics.step(&body, dt: d, bounds: ctx.screenBounds,
                                        platforms: ctx.platforms, halfWidth: ctx.halfWidth)
            airBody = body   // persist the stepped body (see .airborne)
            x = body.x
            y = max(0, body.y)   // screen-local bounds (floor = 0)
            if out.landed {
                squash = ThrowPhysics.squashFactor(forImpactSpeed: out.impactSpeed)
                events.append(.landed(impactSpeed: out.impactSpeed, squash: squash))
            }
            if out.settled {
                airBody = nil
                behavior = .settle
                behaviorTime = 0
                events.append(.showCompleted)
            }

        case .edgeHide:
            // Walk to the edge x set on entry, then hold with the 24 px peek.
            // Hover over the peek (handleEdgePeekHover) triggers emergence.
            if abs(x - walkTarget) > 1 {
                stepTowardWalk(ctx: ctx, d: d)
                facingRight = walkTarget > x
            }

        case .edgeEmerge(var progress):
            progress += d / BehaviorFSM.emergeDuration
            if progress >= 1 {
                x = edgeEmergeTo
                behavior = .idle
                behaviorTime = 0
                idleWait = 0
                nextWalkIn = Self.rollIdleBeforeWalk(rng)
                cornerWait = BehaviorFSM.cornerHideAfter
                edgeWait = BehaviorFSM.edgeWaitAfter
                events.append(.behaviorEnded)
            } else {
                behavior = .edgeEmerge(progress: progress)
                // Ease-out hop inward + a small rise (rendered as the jump
                // animation via animationHint).
                let eased = 1 - (1 - progress) * (1 - progress)
                x = edgeEmergeFrom + (edgeEmergeTo - edgeEmergeFrom) * eased
                if !edgeEmergeFired {
                    edgeEmergeFired = true
                    events.append(.edgeEmergeStarted)
                }
            }

        case .hidden, .focusHidden:
            break
        }

        return events
    }

    // MARK: internals

    private mutating func startWalk(ctx: BehaviorFSMContext) {
        if let p = standingPlatform(ctx) {
            // REQ-BEH-09: constrained stroll — stay on the perch instead of
            // wandering off its edge. A perch narrower than the stroll band
            // leaves the pet parked (target = current x).
            let lo = p.minX + 6, hi = p.maxX - 6
            walkTarget = hi > lo ? lo + rng() * (hi - lo) : x
        } else {
            walkTarget = Self.rollWalkTarget(from: x, bounds: ctx.screenBounds, halfWidth: ctx.halfWidth, rng: rng)
        }
        facingRight = walkTarget > x
        behavior = .walk
        behaviorTime = 0
        idleWait = 0
        nextWalkIn = Self.rollIdleBeforeWalk(rng)
    }

    private mutating func stepTowardWalk(ctx: BehaviorFSMContext, d: CGFloat) {
        let dx = walkTarget - x
        // REQ-BEH-11: arrow-driven walks use the combo-scaled speed so a bigger
        // step is covered in the same time (each press moves 3× farther).
        let speed = arrowWalking ? BehaviorFSM.walkSpeed * arrowSpeedMult : BehaviorFSM.walkSpeed
        let stepDist = speed * d
        if abs(dx) <= stepDist {
            x = walkTarget
        } else {
            x += dx > 0 ? stepDist : -stepDist
        }
        facingRight = dx > 0
    }

    // MARK: REQ-BEH-09 platform perching

    /// The platform the pet is currently standing on (feet at its top surface,
    /// x within its span), or nil when on the floor / not over any platform.
    /// `y ≈ 0` always means the floor, which is never a "platform".
    private func standingPlatform(_ ctx: BehaviorFSMContext) -> Platform? {
        guard y > 0.5 else { return nil }
        return ctx.platforms.first { p in
            abs(p.topY - y) < 0.5 && x >= p.minX && x <= p.maxX
        }
    }

    /// A grounded pet resting above the floor that is no longer over a platform
    /// (walked off the edge, or the platform moved / vanished) drops. No-op on
    /// the floor and when there are no platforms, so v0 behaviour is unchanged.
    private mutating func applyPlatformSupport(ctx: BehaviorFSMContext) {
        guard y > 0.5 else { return }
        guard standingPlatform(ctx) == nil else { return }
        airBody = ThrowPhysics.launch(x: x, y: y, vx: 0, vy: 0)
        airLaunchKind = .dropped
        behavior = .airborne
        behaviorTime = 0
    }

    /// REQ-BEH-08 (revised true-floor model): a grounded pet that enters a
    /// MOUNTABLE platform's span (the Dock) hops up onto it instead of walking
    /// through it at floor level. Straight-up launch with enough lift to clear
    /// the top (+24 px clearance); the existing landing physics carry it down
    /// onto the surface with the usual squash. Icon tops are not mountable —
    /// the pet reaches those by jumping or being thrown. No-op when already
    /// above the floor or when no mountable platform is beneath the feet, so
    /// plain-floor behaviour is unchanged.
    private mutating func applyAutoMount(ctx: BehaviorFSMContext) {
        guard y <= 0.5 else { return }
        guard let p = ctx.platforms.first(where: { $0.mountable && $0.topY > y + 0.5
                                                    && x >= $0.minX && x <= $0.maxX }) else { return }
        let rise = p.topY - y
        let lift = sqrt(2 * ThrowPhysics.gravity * (rise + 24))
        airBody = ThrowPhysics.launch(x: x, y: y, vx: 0, vy: lift)
        airLaunchKind = .dockJump
        behavior = .airborne
        behaviorTime = 0
        arrowWalking = false
    }
}
