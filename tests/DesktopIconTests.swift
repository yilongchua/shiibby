import AppKit

// REQ-BEH-09 desktop-icon position source (opt-in Accessibility). The AX tree
// read can't be exercised headlessly (the test binary isn't granted
// Accessibility), but the pure global→local conversion and the untrusted
// degradation path are both testable here.

private func expect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}
private func expectNear(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat, _ msg: String, _ failures: inout [String]) {
    if abs(a - b) > tol { failures.append("\(msg): \(a) != \(b) (±\(tol))") }
}

func runDesktopIconTests() -> [String] {
    var f: [String] = []
    // Home screen 1440×900 at the origin; floor 63 px up (a bottom Dock).
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let floor: CGFloat = 63

    // 1. An icon well above the floor maps to a platform at the correct height,
    //    inset toward centre. Global Cocoa rect: x=100, y=800, 64×64 → top edge
    //    (maxY) = 864 → topY = 864 - 0 - 63 = 801. inset = min(14, 64*0.2)=12.8.
    let icon = CGRect(x: 100, y: 800, width: 64, height: 64)
    let p = DesktopIconReader.platforms(from: [icon], screen: screen, floorOffset: floor)
    expect(p.count == 1, "one icon → one platform (got \(p.count))", &f)
    if let plat = p.first {
        expectNear(plat.topY, 801, 0.001, "platform top at icon top above floor", &f)
        expectNear(plat.minX, 112.8, 0.01, "minX inset from icon left", &f)
        expectNear(plat.maxX, 151.2, 0.01, "maxX inset from icon right", &f)
        expect(plat.maxX > plat.minX, "platform has positive width", &f)
    }

    // 2. An icon off this screen (far to the right) is dropped.
    let offscreen = CGRect(x: 5000, y: 800, width: 64, height: 64)
    expect(DesktopIconReader.platforms(from: [offscreen], screen: screen, floorOffset: floor).isEmpty,
           "off-screen icon produces no platform", &f)

    // 3. An icon whose top sits within the floor/Dock band is ignored
    //    (topY < minTopAboveFloor). Rect at y=0 h=10 → maxY=10 → topY=10-63=-53.
    let inFloorBand = CGRect(x: 200, y: 0, width: 64, height: 10)
    expect(DesktopIconReader.platforms(from: [inFloorBand], screen: screen, floorOffset: floor).isEmpty,
           "icon inside the floor band is skipped", &f)

    // 4. A too-narrow span after inset is dropped (width 30, inset 6 each side → 18 < 28).
    let narrow = CGRect(x: 300, y: 800, width: 30, height: 64)
    expect(DesktopIconReader.platforms(from: [narrow], screen: screen, floorOffset: floor).isEmpty,
           "icon too narrow after inset is skipped", &f)

    // 5. Highest-top ordering is irrelevant here (physics picks the highest),
    //    but two valid icons both convert and keep their heights.
    let a = CGRect(x: 100, y: 800, width: 64, height: 64)   // topY 801
    let b = CGRect(x: 400, y: 600, width: 80, height: 80)   // maxY 680 → topY 617
    let two = DesktopIconReader.platforms(from: [a, b], screen: screen, floorOffset: floor)
    expect(two.count == 2, "two valid icons → two platforms", &f)
    expect(two.contains { abs($0.topY - 801) < 0.5 } && two.contains { abs($0.topY - 617) < 0.5 },
           "both icon heights preserved", &f)

    // 6. Live reader must not crash and must return valid rects. When the host
    //    process is AX-trusted it reads real Finder icons; ungranted it returns
    //    [] (feature inert). Both outcomes are acceptable — assert accordingly.
    let live = DesktopIconReader.iconFramesGlobalCocoa()
    if DesktopIconReader.isTrusted {
        expect(live.allSatisfy { $0.width > 0 && $0.height > 0 },
               "live icon frames are valid rects", &f)
    } else {
        expect(live.isEmpty, "untrusted process reads zero icons (feature inert)", &f)
    }

    return f
}
