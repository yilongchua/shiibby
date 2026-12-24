import CoreGraphics
import Foundation

/// REQ-BEH-13: eating, drinking, napping, the swing, the hill and tail chasing.
func runActivityTests() -> [String] {
    var f: [String] = []
    func expect(_ ok: Bool, _ msg: String) { if !ok { f.append(msg) } }
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
    func context(_ activities: [Activity] = [], night: Bool = false, suppressed: Bool = false,
                 platforms: [Platform] = []) -> BehaviorFSMContext {
        BehaviorFSMContext(screenBounds: bounds, statusItemX: nil, walksEnabled: false, focusSuppressed: suppressed,
                           platforms: platforms, activities: activities, isNight: night)
    }
    func pet(at x: CGFloat = 500, y: CGFloat = 0) -> BehaviorFSM { BehaviorFSM(x: x, y: y, rng: { 0.1 }) }
    func run(_ p: inout BehaviorFSM, _ seconds: Int, _ c: BehaviorFSMContext, until: (BehaviorFSM) -> Bool = { _ in false }) {
        for _ in 0..<(seconds * 20) where !until(p) { _ = p.tick(dt: 0.05, ctx: c) }
    }

    // 1. Starts, plays its picture, and ends by itself.
    for a in Activity.allCases {
        var p = pet()
        expect(p.beginActivity(a, ctx: context()), "\(a) starts from rest")
        expect(p.animationHint == a.rawValue, "\(a) shows its own picture")
        expect(PetAnimationName(rawValue: a.rawValue)?.isActivity == true, "\(a) has a picture name")
        for _ in 0..<(Int(a.duration * 20) - 2) { _ = p.tick(dt: 0.05, ctx: context()) }
        expect(p.behavior == .activity(a), "\(a) keeps going until its time is up")
        for _ in 0..<4 { _ = p.tick(dt: 0.05, ctx: context()) }
        expect(p.behavior == .idle, "\(a) ends at rest")
    }

    // 2. By itself, only when allowed, following the odds set in Settings.
    var off = pet(); run(&off, 25, context())
    expect(off.lastActivity == nil, "nothing happens when switched off")
    var on = pet(); on.activityDuration = { _ in 1 }
    run(&on, 400, context([.eat, .drink])) { $0.lastActivity != nil }
    let first = on.lastActivity
    expect(first != nil, "an activity starts by itself")
    var only = pet(); only.activityDuration = { _ in 1 }
    only.mix.setShare(of: .tail, to: 100)
    run(&only, 400, context(Activity.allCases)) { $0.lastActivity != nil }
    expect(only.lastActivity == .tail, "an activity at 100% is the one that starts")

    // 2b. The odds in Settings ▸ Actions (REQ-BEH-14).
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
    var mix = ActionMix()
    expect(near(mix.share(of: .sleep, isNight: true), 60), "naps six times in ten at night by default")
    mix.setShare(of: .eat, to: 40)
    expect(near(mix.share(of: .eat), 40) && near(mix.share(of: .swing), 12), "the others share the rest")
    mix.setShare(of: .sleep, to: 0)
    expect(mix.share(of: .sleep, isNight: true) == 0, "no naps at 0%, not even at night")
    expect(near(Activity.allCases.reduce(0) { $0 + mix.share(of: $1) }, 100), "always 100% together")
    var seen: [Activity: Int] = [:]
    for i in 0..<1000 { seen[mix.pickActivity(from: Activity.allCases, isNight: false, roll: (CGFloat(i) + 0.5) / 1000)!, default: 0] += 1 }
    for a in Activity.allCases { expect(abs(Double(seen[a] ?? 0) - mix.share(of: a) * 10) <= 2, "\(a) is picked as often as shown") }
    expect(ActionMix().pickActivity(from: [], isNight: true, roll: 0) == nil, "nothing to pick")
    mix.setShare(of: .hill, to: 100); mix.setShare(of: .hill, to: 50)
    expect(near(mix.share(of: .eat), 10), "back from 100% the others start equal")
    mix.setChance(of: .wave, to: 99)
    expect(mix.chance(of: .wave) == 30 && near(mix.restChance, 62), "moments are capped, resting is what is left")
    expect(mix.restRoll(0.61) == .idle && mix.restRoll(0.63) == .oneShot(.cute) && mix.restRoll(0.98) == .oneShot(.wave), "moments follow their odds")

    // 2c. Saved with the settings; old or damaged files fall back.
    var saved = BehaviorSettings(); saved.actionMix = mix
    let again = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(BehaviorSettings.self, from: $0) }
    expect(again?.actionMix == mix, "odds survive saving")
    func load(_ json: String) -> ActionMix? { try? JSONDecoder().decode(BehaviorSettings.self, from: Data(json.utf8)).actionMix }
    expect(load("{}") == ActionMix(), "older settings get the defaults")
    expect(load(#"{"actionMix":{"activities":{"eat":-5}}}"#) == ActionMix(), "all zero falls back")
    expect(load(#"{"actionMix":{"moments":{"cute":500,"dance":3}}}"#)?.moments == ["cute": 30, "wave": 4, "review": 1], "values are kept in range")

    // 3. The user always wins.
    func busy() -> BehaviorFSM { var p = pet(); _ = p.beginActivity(.sleep, ctx: context()); return p }
    var p = busy(); expect(p.handleClick() && p.behavior == .oneShot(.wave), "a click wakes it")
    p = busy(); expect(p.handlePet() && p.behavior == .oneShot(.expectant), "petting wakes it")
    p = busy(); p.beginDrag(); expect(p.behavior == .dragging, "it can be picked up")
    p = busy(); p.arrowWalk(dir: 1, bounds: bounds); expect(p.behavior == .walk, "arrow keys take over")
    p = busy(); p.beginMenuBarExit(); expect(p.behavior == .menuBarRun, "a meeting sends it away")
    p = busy(); _ = p.tick(dt: 0.05, ctx: context(suppressed: true)); expect(p.behavior == .focusHidden, "typing hides it")
    p = pet(); p.beginDrag(); expect(!p.beginActivity(.eat, ctx: context()), "never while being dragged")

    // 4. Whole prop on screen: turn round if that is enough, otherwise step in.
    p = pet(at: 950); p.activityReach = { _ in (40, 150) }
    let faced = p.facingRight
    _ = p.beginActivity(.eat, ctx: context())
    let front = p.facingRight ? p.x + 150 : p.x + 40, back = p.facingRight ? p.x - 40 : p.x - 150
    expect(front <= 1000 && back >= 0, "prop fits at the right edge")
    expect(p.x == 950 && !p.facingRight, "turned round instead of moving (was facing right: \(faced))")
    p = pet(at: 10); p.activityReach = { _ in (100, 100) }
    _ = p.beginActivity(.swing, ctx: context()); expect(p.x == 100, "stepped in from the left edge")

    // 5. The top of the hill is a real height: it lands back on the floor.
    p = pet(); p.activityExit = { _ in CGVector(dx: 80, dy: 50) }; p.activityDuration = { _ in 1 }
    _ = p.beginActivity(.hill, ctx: context())
    run(&p, 2, context()) { $0.behavior == .airborne }
    expect(p.behavior == .airborne && p.y > 40 && abs(p.x - 500) > 70, "hops off from the summit")
    run(&p, 6, context()) { $0.behavior == .idle }
    expect(p.behavior == .idle && p.y == 0, "and lands on the floor")

    // 6. Fine on the Dock, not on a desktop icon.
    let dock = Platform(minX: 300, maxX: 700, topY: 70, mountable: true)
    let icon = Platform(minX: 460, maxX: 540, topY: 300)
    p = pet(y: 70); expect(p.beginActivity(.eat, ctx: context(platforms: [dock])), "allowed on the Dock")
    p = pet(y: 300); expect(!p.beginActivity(.eat, ctx: context(platforms: [icon])), "not on an icon")
    return f
}
