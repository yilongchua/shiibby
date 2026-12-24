import AppKit

/// Skin definitions (REQ-PET-03): pets are picture frames in
/// Resources/sprites/<id>/ (see PetArtwork). `shiibby` is drawn in code and only
/// stands in when a copy of the app has no artwork at all.
struct PetSkin: Equatable {
    let id: String
    let name: String
    let fur: NSColor
    let furDark: NSColor
    let belly: NSColor
    let earInner: NSColor
    let nose: NSColor
    let blush: NSColor
    /// Picture frames; nil for pets drawn in code.
    var artwork: PetArtwork?

    static let shiibby = PetSkin(
        id: "shiibby", name: "Shiibby",
        fur: NSColor(srgbRed: 0.85, green: 0.66, blue: 0.42, alpha: 1),
        furDark: NSColor(srgbRed: 0.66, green: 0.47, blue: 0.27, alpha: 1),
        belly: NSColor(srgbRed: 0.95, green: 0.88, blue: 0.76, alpha: 1),
        earInner: NSColor(srgbRed: 0.80, green: 0.55, blue: 0.45, alpha: 1),
        nose: NSColor(srgbRed: 0.25, green: 0.18, blue: 0.14, alpha: 1),
        blush: NSColor(srgbRed: 0.95, green: 0.55, blue: 0.50, alpha: 0.55))

    static let all = roster(in: Bundle.main.resourceURL?.appendingPathComponent("sprites"))

    /// Never empty, so there is always a pet to show.
    static func roster(in folder: URL?) -> [PetSkin] {
        let pets = illustrated(in: folder)
        return pets.isEmpty ? [.shiibby] : pets
    }

    /// Pets removed from the choices; anyone who had one gets the first pet.
    static let retiredIds: Set<String> = [
        "shiibby", "midnight", "rabbit-plush-3", "capybara-3", "penguin-2", "sleepy-giant", "sleepy-giant-2",
        "capybara-2", "seal-2", "seal-3", "penguin", "rabbit-simple-3", "rabbit-plush",
        "rabbit-simple",
    ]

    private static let illustratedNames = [
        ("shibby", "Shibby"), ("bernese", "Bernese"), ("border-collie", "Border Collie"),
        ("carrot", "Carrot"), ("bunny", "Bunny"),
        ("capybara", "Capybara"), ("penguin-3", "Penguin 3"), ("seal", "Seal"),
    ]

    /// Folder/app IDs now use the names shown in Settings ▸ Pet. Keep these
    /// aliases so settings.json from earlier builds still selects the same pet.
    private static let legacyIDs: [String: String] = [
        "shiba": "shibby",
        "rabbit-plush-2": "carrot",
        "rabbit-simple-2": "bunny",
    ]

    static func canonicalID(_ id: String) -> String { legacyIDs[id] ?? id }

    /// The picture pets whose artwork is complete in `folder`.
    static func illustrated(in folder: URL?) -> [PetSkin] {
        guard let folder else { return [] }
        return illustratedNames.compactMap { id, name in
            guard let artwork = PetArtwork(folder: folder.appendingPathComponent(id)) else { return nil }
            let base = PetSkin.shiibby
            return PetSkin(id: id, name: name, fur: base.fur, furDark: base.furDark, belly: base.belly,
                           earInner: base.earInner, nose: base.nose, blush: base.blush, artwork: artwork)
        }
    }

    /// Falls back to the first pet when the saved one is not in this copy of the app.
    static func skin(id: String) -> PetSkin {
        let canonical = canonicalID(id)
        return all.first { $0.id == canonical } ?? all[0]
    }

    static func == (lhs: PetSkin, rhs: PetSkin) -> Bool { lhs.id == rhs.id }
}

enum PetAnimationName: String {
    case idle, walk, run, cute, wave, jump, review, expectant
    case dragged, falling, landed, rising, hidden
    // Activities (REQ-BEH-13): optional artwork, drawn together with its prop.
    case eat, drink, sleep, swing, hill, tail

    var isActivity: Bool { Activity(rawValue: rawValue) != nil }
}

/// Everything the view needs to draw one frame. Produced by PetController
/// from BehaviorFSM state each tick.
struct PetPose: Equatable {
    var animation: PetAnimationName = .idle
    var timeInAnimation: CGFloat = 0
    var facingRight = true
    /// 0...1 landing squash (scaleY down, scaleX up, feet-anchored).
    var squash: CGFloat = 0
    /// Overall scale (menu-bar rise shrinks 1.0 → 0.2).
    var scale: CGFloat = 1
    var alpha: CGFloat = 1
    var skin: PetSkin = .shiibby
    /// User size setting (settings.behavior.petScale).
    var sizeScale: CGFloat = 1
    /// Chat is thinking: repeat the excited part until it stops.
    var thinking = false

    static func == (lhs: PetPose, rhs: PetPose) -> Bool {
        lhs.animation == rhs.animation
            && abs(lhs.timeInAnimation - rhs.timeInAnimation) < 1.0 / 120
            && lhs.facingRight == rhs.facingRight
            && abs(lhs.squash - rhs.squash) < 0.01
            && abs(lhs.scale - rhs.scale) < 0.01
            && abs(lhs.alpha - rhs.alpha) < 0.01
            && lhs.skin == rhs.skin
            && lhs.thinking == rhs.thinking
            && abs(lhs.sizeScale - rhs.sizeScale) < 0.01
    }

    /// True when drawing `other` would give the same picture. The app ticks at
    /// 60 fps but artwork changes 12-24 times a second, and a redraw can cost a
    /// picture decode, so the ticks in between are skipped.
    func looksSame(as other: PetPose) -> Bool {
        guard let artwork = skin.artwork, skin == other.skin else { return self == other }
        guard animation == other.animation, jumpArc == other.jumpArc else { return false }
        let a = artwork.frame(for: self), b = artwork.frame(for: other)
        var sameTime = other
        sameTime.timeInAnimation = timeInAnimation
        sameTime.thinking = thinking         // only matters through the frame it picks
        return a?.motion == b?.motion && a?.index == b?.index && self == sameTime
    }
}

/// Procedural dog renderer — one source of truth for how shiibby looks.
/// Geometry lives in a 200×200 canvas coordinate space with the feet
/// baseline at y = feetBaseline; draw() re-anchors so squash/scale/flip
/// happen around the feet and the dog stays glued to the ground.
/// Drawing uses NSBezierPath fill/stroke (macOS 13-compatible; the
/// CGContext path bridge requires 14+).
enum PetSprite {
    static let canvasSize = NSSize(width: 200, height: 200)
    static let feetBaseline: CGFloat = 24
    /// Approximate horizontal center of the drawn dog (body mass), used to
    /// re-anchor canvas coordinates onto the panel's bottom-center.
    static let dogCenterX: CGFloat = 95

    private struct DogParams {
        var bodyCX: CGFloat = 92
        var bodyCY: CGFloat = 54
        var bodyRX: CGFloat = 36
        var bodyRY: CGFloat = 24
        var bodyAngle: CGFloat = 0        // radians, − = chest up
        var headDX: CGFloat = 42          // head offset from body center
        var headDY: CGFloat = 34
        var headR: CGFloat = 21
        var headTilt: CGFloat = 0
        var earPerk: CGFloat = 0          // <0 extra floppy, 0 floppy, 1 perked
        var tailRate: CGFloat = 1.6       // Hz
        var tailAmp: CGFloat = 10
        var legMode: LegMode = .stand
        var legRate: CGFloat = 2.2
        var legSwingAmp: CGFloat = 7
        var eyeMode: EyeMode = .open
        var blush = false
        var bodyBob: CGFloat = 0
        var stretchY: CGFloat = 1
    }

    private enum LegMode { case stand, walk, dangling, splayed, tucked, frontRaised }
    private enum EyeMode { case open, closed, half, big }

    /// The pet's visible outline inside `rect` (view coordinates), after the
    /// same scale / flip / squash / jump that `draw` applies. Used to put the
    /// speech bubble right on the pet.
    static func visibleBounds(pose: PetPose, in rect: NSRect) -> NSRect? {
        guard pose.animation != .hidden, pose.alpha > 0.01 else { return nil }
        var canvas: CGRect                       // canvas points, y up
        var centerX = canvasSize.width / 2
        if let artwork = pose.skin.artwork {
            guard let r = artwork.opaqueBounds(for: pose) else { return nil }
            canvas = r
        } else {
            centerX = dogCenterX
            canvas = CGRect(x: 52, y: feetBaseline, width: 112, height: 96)   // body + head + ears
        }
        let userScale = max(0.3, min(2.5, pose.sizeScale))
        let total = userScale * max(0.05, pose.scale)
        let sq = max(0, min(1, pose.squash))
        let sx = total * (1 + 0.25 * sq), sy = total * (1 - 0.32 * sq)
        let flip: CGFloat = pose.facingRight ? 1 : -1
        let ax = rect.midX, ay = rect.minY + feetBaseline + pose.jumpArc
        // Bounds below are measured in 200-pt canvas points, also for wide artwork.
        let x0 = ax + (canvas.minX - centerX) * sx * flip
        let x1 = ax + (canvas.maxX - centerX) * sx * flip
        let y0 = ay + (canvas.minY - feetBaseline) * sy
        let y1 = ay + (canvas.maxY - feetBaseline) * sy
        return NSRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
    }

    static func draw(pose: PetPose, in rect: NSRect) {
        guard pose.animation != .hidden, pose.alpha > 0.01 else { return }
        guard let ctx = NSGraphicsContext.current else { return }

        let p = parameters(for: pose)

        ctx.saveGraphicsState()

        // Anchor: bottom-center of the panel + feet baseline (+ jump arc).
        let anchorX = rect.minX + rect.width / 2
        let anchorY = rect.minY + feetBaseline + pose.jumpArc
        ctx.cgContext.translateBy(x: anchorX, y: anchorY)

        let userScale = max(0.3, min(2.5, pose.sizeScale))
        let totalScale = userScale * max(0.05, pose.scale)
        ctx.cgContext.scaleBy(x: totalScale * (pose.facingRight ? 1 : -1), y: totalScale)

        // Squash: feet-anchored (scaleY down / scaleX up around the anchor).
        let sq = max(0, min(1, pose.squash))
        ctx.cgContext.scaleBy(x: 1 + 0.25 * sq, y: 1 - 0.32 * sq)

        ctx.cgContext.setAlpha(max(0, min(1, pose.alpha)))

        // Canvas coords → anchored coords (dog center-x and feet baseline land
        // exactly on the anchor point).
        if let artwork = pose.skin.artwork {
            if let image = artwork.image(for: pose) {
                ctx.cgContext.interpolationQuality = .high
                ctx.cgContext.draw(image, in: artwork.canvasRect(for: pose)
                    .offsetBy(dx: -canvasSize.width / 2, dy: -feetBaseline))
            }
            ctx.restoreGraphicsState()
            return
        }
        ctx.cgContext.translateBy(x: -dogCenterX, y: -feetBaseline)

        drawDog(p: p, t: pose.timeInAnimation, skin: pose.skin)

        ctx.restoreGraphicsState()
    }

    // MARK: parameter selection per animation

    private static func parameters(for pose: PetPose) -> DogParams {
        var p = DogParams()
        let t = pose.timeInAnimation
        switch pose.animation {
        case .idle:
            p.bodyRY = 24 * (1 + 0.025 * sin(t * 1.8))       // breathing
            p.tailRate = 1.4
            p.eyeMode = blinkMode(t: t)
        case .walk:
            p.legMode = .walk
            p.legRate = 2.2
            p.bodyBob = abs(sin(t * 2.2 * .pi)) * 2
            p.tailRate = 2.0
        case .run:
            p.legMode = .walk
            p.legRate = 4.2
            p.legSwingAmp = 10
            p.bodyAngle = -0.14                              // lean forward
            p.bodyBob = abs(sin(t * 4.2 * .pi)) * 3
            p.tailRate = 3.2
            p.tailAmp = 14
            p.earPerk = 0.6
        case .cute:
            sitting(&p)
            p.headTilt = 0.18 * sin(t * 2.4)
            p.eyeMode = .big
            p.blush = true
            p.tailRate = 3.0
            p.tailAmp = 12
        case .wave:
            sitting(&p)
            p.legMode = .frontRaised
            p.tailRate = 2.6
        case .jump:
            p.stretchY = 1.12
            p.legMode = .tucked
            p.bodyAngle = -0.08
            p.earPerk = 0.8
            p.tailRate = 3.4
        case .review:
            sitting(&p)
            p.eyeMode = .half
            p.headTilt = -0.10                               // looking down at the screen
            p.tailRate = 0.8
        case .expectant:
            sitting(&p)
            p.headTilt = 0.22                                // head up
            p.earPerk = 1.0
            p.eyeMode = .big
            p.tailRate = 3.6
            p.tailAmp = 13
        case .dragged:
            p.legMode = .dangling
            p.earPerk = -0.4                                 // extra floppy
            p.tailAmp = 4
            p.tailRate = 0.7
            p.eyeMode = .big
        case .falling:
            p.legMode = .splayed
            p.earPerk = 0.9
            p.tailRate = 3.0
            p.eyeMode = .big
        case .landed:
            p.earPerk = -0.2
        case .rising:
            p.legMode = .tucked
            p.earPerk = 0.5
        case .hidden, .eat, .drink, .sleep, .swing, .hill, .tail:   // activities are picture-only
            break
        }
        return p
    }

    private static func sitting(_ p: inout DogParams) {
        p.bodyAngle = -0.42                                  // rear down, chest up
        p.bodyRX = 30
        p.bodyRY = 28
        p.bodyCY = 52
        p.headDX = 30
        p.headDY = 46
        p.legMode = .stand
        p.legSwingAmp = 0
    }

    private static func blinkMode(t: CGFloat) -> EyeMode {
        (t.truncatingRemainder(dividingBy: 3.7) < 0.12) ? .closed : .open
    }

    // MARK: drawing (NSBezierPath only — macOS 13 safe)

    private static func fill(_ path: NSBezierPath, with color: NSColor) {
        color.setFill()
        path.fill()
    }

    private static func stroke(_ path: NSBezierPath, with color: NSColor, width: CGFloat) {
        path.lineWidth = width
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }

    private static func drawDog(p: DogParams, t: CGFloat, skin: PetSkin) {
        let wag = sin(t * p.tailRate * 2 * .pi) * p.tailAmp
        guard let ctx = NSGraphicsContext.current else { return }

        // Body rotation around the hip point.
        ctx.saveGraphicsState()
        let save = NSAffineTransform()
        save.translateX(by: p.bodyCX - 20, yBy: p.bodyCY)
        save.rotate(byDegrees: p.bodyAngle * 180 / .pi)
        save.translateX(by: -(p.bodyCX - 20), yBy: -p.bodyCY)
        save.translateX(by: 0, yBy: p.bodyBob)
        save.concat()

        // Tail (behind body).
        let tailBase = NSPoint(x: p.bodyCX - p.bodyRX + 4, y: p.bodyCY + 8)
        let tail = NSBezierPath()
        tail.move(to: tailBase)
        tail.curve(to: NSPoint(x: tailBase.x - 16, y: tailBase.y + 18 + wag),
                   controlPoint1: NSPoint(x: tailBase.x - 14, y: tailBase.y - 2),
                   controlPoint2: NSPoint(x: tailBase.x - 20, y: tailBase.y + 8 + wag))
        stroke(tail, with: skin.furDark, width: 7)

        // Back legs (behind body).
        drawLegs(p: p, t: t, color: skin.furDark, back: true)

        // Body.
        let body = NSBezierPath(ovalIn: NSRect(x: p.bodyCX - p.bodyRX, y: p.bodyCY - p.bodyRY,
                                               width: p.bodyRX * 2, height: p.bodyRY * 2 * p.stretchY))
        fill(body, with: skin.fur)

        // Belly patch.
        let belly = NSBezierPath(ovalIn: NSRect(x: p.bodyCX - p.bodyRX * 0.55, y: p.bodyCY - p.bodyRY * 0.85,
                                                width: p.bodyRX * 1.1, height: p.bodyRY * 1.1))
        fill(belly, with: skin.belly)

        // Front legs.
        drawLegs(p: p, t: t, color: skin.fur, back: false)

        // Head.
        let headC = NSPoint(x: p.bodyCX + p.headDX, y: p.bodyCY + p.headDY)
        ctx.saveGraphicsState()
        let headSave = NSAffineTransform()
        headSave.translateX(by: headC.x, yBy: headC.y)
        headSave.rotate(byDegrees: p.headTilt * 180 / .pi)
        headSave.concat()

        // Ear (behind head circle).
        let earPerk = max(-0.5, min(1, p.earPerk))
        let earAngle: CGFloat = -0.5 + 0.9 * earPerk         // floppy → perked
        ctx.saveGraphicsState()
        let earSave = NSAffineTransform()
        earSave.translateX(by: -8, yBy: 14)
        earSave.rotate(byDegrees: earAngle * 180 / .pi)
        earSave.concat()
        let ear = NSBezierPath(ovalIn: NSRect(x: -6, y: -4, width: 12, height: 24))
        fill(ear, with: skin.furDark)
        let earInner = NSBezierPath(ovalIn: NSRect(x: -3.5, y: 0, width: 7, height: 16))
        fill(earInner, with: skin.earInner)
        ctx.restoreGraphicsState() // pop the ear transform

        // Head circle.
        let head = NSBezierPath(ovalIn: NSRect(x: -p.headR, y: -p.headR,
                                               width: p.headR * 2, height: p.headR * 2))
        fill(head, with: skin.fur)

        // Muzzle + nose.
        let muzzle = NSBezierPath(ovalIn: NSRect(x: 8, y: -8, width: 20, height: 14))
        fill(muzzle, with: skin.belly)
        let nose = NSBezierPath(ovalIn: NSRect(x: 22, y: 1, width: 7, height: 5.5))
        fill(nose, with: skin.nose)

        // Eye.
        let eyeRect = NSRect(x: 8, y: 6, width: 5.5, height: 6)
        switch p.eyeMode {
        case .open:
            fill(NSBezierPath(ovalIn: eyeRect), with: skin.nose)
        case .big:
            fill(NSBezierPath(ovalIn: NSRect(x: eyeRect.minX - 1, y: eyeRect.minY - 1,
                                             width: 7.5, height: 8)), with: skin.nose)
            fill(NSBezierPath(ovalIn: NSRect(x: eyeRect.minX + 1, y: eyeRect.minY + 3.4,
                                             width: 2.4, height: 2.4)), with: .white)
        case .half:
            fill(NSBezierPath(ovalIn: NSRect(x: eyeRect.minX, y: eyeRect.minY,
                                             width: 5.5, height: 3)), with: skin.nose)
        case .closed:
            let lid = NSBezierPath()
            lid.move(to: NSPoint(x: eyeRect.minX, y: eyeRect.minY + 2))
            lid.curve(to: NSPoint(x: eyeRect.minX + 5.5, y: eyeRect.minY + 2),
                      controlPoint1: NSPoint(x: eyeRect.minX + 1.5, y: eyeRect.minY + 4),
                      controlPoint2: NSPoint(x: eyeRect.minX + 4, y: eyeRect.minY + 4))
            stroke(lid, with: skin.nose, width: 1.6)
        }

        // Blush.
        if p.blush {
            fill(NSBezierPath(ovalIn: NSRect(x: 2, y: -4, width: 9, height: 5)), with: skin.blush)
        }

        ctx.restoreGraphicsState() // pop the head transform
        ctx.restoreGraphicsState() // pop the body transform
    }

    private static func drawLegs(p: DogParams, t: CGFloat, color: NSColor, back: Bool) {
        let hips: [CGFloat] = back
            ? [p.bodyCX - p.bodyRX * 0.55, p.bodyCX - p.bodyRX * 0.15]
            : [p.bodyCX + p.bodyRX * 0.35, p.bodyCX + p.bodyRX * 0.75]

        let isTucked: Bool = {
            if case .tucked = p.legMode { return true }
            return false
        }()

        for (i, hipX) in hips.enumerated() {
            let phase = p.legRate * 2 * .pi * t + CGFloat(i) * .pi + (back ? 0 : .pi / 2)
            var swing: CGFloat = 0
            switch p.legMode {
            case .stand:
                swing = 0
            case .walk:
                swing = sin(phase) * p.legSwingAmp
            case .dangling:
                swing = sin(t * 1.2 + CGFloat(i)) * 2.5
            case .splayed:
                swing = back ? -6 : 6
            case .tucked:
                swing = back ? -3 : 3
            case .frontRaised:
                if !back && i == 1 {
                    // Raised front paw waving.
                    let paw = NSBezierPath()
                    let wavePhase = t * 5.5
                    paw.move(to: NSPoint(x: hipX, y: p.bodyCY - p.bodyRY * 0.4))
                    paw.curve(to: NSPoint(x: hipX + 16, y: p.bodyCY + 16 + sin(wavePhase) * 6),
                              controlPoint1: NSPoint(x: hipX + 14, y: p.bodyCY - p.bodyRY * 0.2),
                              controlPoint2: NSPoint(x: hipX + 18, y: p.bodyCY + 6))
                    stroke(paw, with: color, width: 7)
                    continue
                }
                swing = 0
            }
            let hipY = p.bodyCY - p.bodyRY * 0.55
            let footY = feetBaseline + 2 + (isTucked ? 6 : 0)
            let leg = NSBezierPath()
            leg.move(to: NSPoint(x: hipX, y: hipY))
            leg.line(to: NSPoint(x: hipX + swing, y: footY))
            stroke(leg, with: color, width: 7)
        }
    }
}

private extension PetPose {
    /// Jump arc: self-contained bounce for the one-shot jump animation.
    var jumpArc: CGFloat {
        guard animation == .jump else { return 0 }
        if let artwork = skin.artwork { return artwork.jumpArc(at: timeInAnimation) }
        let prog = min(1, max(0, timeInAnimation / 1.0))
        return sin(.pi * prog) * 34
    }
}
