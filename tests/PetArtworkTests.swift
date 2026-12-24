import AppKit
import SwiftUI

/// REQ-PET-03: picture pets, and the Settings tab that chooses between pets.
func runPetArtworkTests() -> [String] {
    var f: [String] = []
    func expect(_ ok: Bool, _ msg: String) { if !ok { f.append(msg) } }

    // 1. Which frame shows when.
    func motion(_ json: String) -> PetArtwork.Motion {
        try! JSONDecoder().decode(PetArtwork.Motion.self, from: Data(json.utf8))
    }
    let walk = motion(#"{"frames":4,"fps":12,"repeats":true,"loop_frames":[1,4]}"#)
    expect((0..<6).map { walk.index(at: CGFloat($0) / 12) } == [0, 1, 2, 3, 0, 1], "walk repeats")
    let excited = motion(#"{"frames":6,"fps":24,"repeats":false,"loop_frames":[3,4]}"#)
    expect((0..<8).map { excited.index(at: CGFloat($0) / 24) } == [0, 1, 2, 3, 4, 5, 5, 5], "one-shot stops on its last frame")
    expect((0..<8).map { excited.index(at: CGFloat($0) / 24, thinking: true) } == [0, 1, 2, 3, 2, 3, 2, 3], "thinking repeats the middle")
    expect(abs(excited.seconds - 0.25) < 0.001, "length follows fps")

    // 2. Complete artwork is offered; anything missing or damaged is not.
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("shiibby-pettests-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    if let pixels = rep.bitmapData {
        for i in 0..<(rep.bytesPerRow * rep.pixelsHigh) { pixels[i] = 255 }
    }
    let png = rep.representation(using: .png, properties: [:])!
    func write(_ id: String) {
        var table: [String: Any] = [:]
        for name in PetArtwork.required.map(\.rawValue) {
            let dir = root.appendingPathComponent("\(id)/\(name)")
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for k in ["01", "02", "03"] { try? png.write(to: dir.appendingPathComponent("\(k).png")) }
            table[name] = ["frames": 3, "fps": 12, "repeats": name == "idle", "loop_frames": [1, 3]] as [String: Any]
        }
        try? JSONSerialization.data(withJSONObject: table).write(to: root.appendingPathComponent("\(id)/motions.json"))
    }
    write("shibby"); write("bernese"); write("border-collie"); write("carrot"); write("bunny"); write("sleepy-giant")   // a removed pet
    try? fm.removeItem(at: root.appendingPathComponent("bernese/wave/02.png"))
    try? Data("{".utf8).write(to: root.appendingPathComponent("border-collie/motions.json"))
    let found = PetSkin.illustrated(in: root)
    expect(found.map(\.id) == ["shibby", "carrot", "bunny"], "only complete current pets are offered, got \(found.map(\.id))")
    expect(PetSkin.illustrated(in: nil).isEmpty, "no artwork folder")
    if let art = found.first?.artwork {
        for name in PetArtwork.required + [.landed, .rising] {
            expect(art.image(for: PetPose(animation: name)) != nil, "\(name) has a picture")
        }
        expect(art.frame(for: PetPose(animation: .hidden)) == nil, "hidden draws nothing")
        expect(art.jumpArc(at: 0) == 0 && art.jumpArc(at: 0.125) > 30 && art.jumpArc(at: 0.24) == 0, "lifted only mid-jump")
        for name in PetArtwork.required {
            guard let motion = art.motions[name.rawValue] else { continue }
            for index in 0..<motion.frames {
                var pose = PetPose(animation: name)
                pose.timeInAnimation = CGFloat(index) / CGFloat(motion.fps)
                let bounds = art.opaqueBounds(for: pose)
                expect(bounds != nil, "\(name) frame \(index + 1) has visible bounds")
                expect(art.opaqueBounds(for: pose) == bounds, "\(name) frame \(index + 1) bounds are cached")
            }
        }
    }

    // 2b. Activities are extra: offered when complete, skipped when damaged.
    do {
        write("seal")
        let dir = root.appendingPathComponent("seal"), table = dir.appendingPathComponent("motions.json")
        var all = (try? JSONSerialization.jsonObject(with: Data(contentsOf: table))) as? [String: Any] ?? [:]
        for (name, extra) in [("eat", ["canvas": 1.5]), ("hill", ["canvas": 2.0, "exit": [80.0, 50.0], "reach": [30.0, 150.0]]),
                              ("sleep", ["canvas": 9.0]), ("swing", [:])] as [(String, [String: Any])] {
            try? fm.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true)
            for k in ["01", "02"] where !(name == "swing" && k == "02") {
                try? png.write(to: dir.appendingPathComponent("\(name)/\(k).png"))
            }
            all[name] = (["frames": 2, "fps": 12, "repeats": true] as [String: Any]).merging(extra) { $1 }
        }
        try? JSONSerialization.data(withJSONObject: all).write(to: table)
        let art = PetArtwork(folder: dir)
        expect(art?.activities == [.eat, .hill], "only complete activities, got \(String(describing: art?.activities))")
        expect(art?.canvasRect(for: PetPose(animation: .idle)) == CGRect(x: 0, y: 0, width: 200, height: 200), "plain motions fill the canvas")
        let wide = art?.canvasRect(for: PetPose(animation: .eat)) ?? .zero
        expect(wide.midX == 100 && wide.width == 300, "wide pictures stay centred on the pet")
        expect(abs(wide.minY + wide.height * PetSprite.feetBaseline / 200 - PetSprite.feetBaseline) < 0.001, "ground line stays put")
        expect(art?.opaqueBounds(for: PetPose(animation: .eat)).map { abs($0.width - 300) < 0.1 } == true, "bounds use the wide canvas")
        expect(art?.motions["hill"]?.reach == [30, 150] && art?.motions["eat"]?.reach == nil, "reach is read when given")
        if let art {
            var skin = PetSkin.shiibby; skin.artwork = art
            func eat(_ t: CGFloat, right: Bool = true) -> PetPose {
                PetPose(animation: .eat, timeInAnimation: t, facingRight: right, skin: skin)
            }
            expect(eat(0.01).looksSame(as: eat(0.06)), "no redraw while the same frame shows")
            expect(!eat(0.01).looksSame(as: eat(0.09)), "redraw when the frame changes")
            expect(!eat(0.01).looksSame(as: eat(0.01, right: false)), "redraw when it turns round")
            expect(!eat(0.01).looksSame(as: PetPose(animation: .hill, timeInAnimation: 0.01, skin: skin)), "redraw for another movement")
        } else { expect(false, "seal artwork loads") }
        try? fm.removeItem(at: dir)
    }

    // 3. Unknown pets, and copies without artwork, still show a pet.
    expect(PetSkin.skin(id: "gone") == PetSkin.all[0], "unknown pet → first pet")
    expect(PetSkin.roster(in: root).map(\.name) == ["Shibby", "Carrot", "Bunny"], "current displayed names follow the renamed folders")
    expect(PetSkin.roster(in: nil).map(\.id) == ["shiibby"], "no artwork → the drawn stand-in")

    for (old, current) in [("shiba", "shibby"), ("rabbit-plush-2", "carrot"), ("rabbit-simple-2", "bunny")] {
        let json = Data("{\"skinId\":\"\(old)\"}".utf8)
        do {
            let migrated = try JSONDecoder().decode(BehaviorSettings.self, from: json)
            expect(migrated.skinId == current, "saved skin ID \(old) migrates to \(current)")
            expect(PetSkin.canonicalID(old) == current, "runtime alias \(old) resolves to \(current)")
        } catch { f.append("skin ID migration \(old) threw: \(error)") }
    }

    // 4. One-shots last as long as the pet's own movement.
    // Fixed dice: the next move is random, and 4 % of the time it is another wave.
    var fsm = BehaviorFSM(x: 400, rng: { 0.1 })
    fsm.oneShotDuration = { _ in 4 }
    _ = fsm.handleClick()
    let context = BehaviorFSMContext(screenBounds: CGRect(x: 0, y: 0, width: 1000, height: 800), statusItemX: nil)
    for _ in 0..<(60 * 3) { _ = fsm.tick(dt: 1.0 / 60, ctx: context) }
    expect(fsm.behavior == .oneShot(.wave), "still waving after 3 of 4 s")
    for _ in 0..<70 { _ = fsm.tick(dt: 1.0 / 60, ctx: context) }
    expect(fsm.behavior != .oneShot(.wave), "finished after 4 s")
    return f
}
