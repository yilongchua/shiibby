import AppKit

// MARK: - Panel level tests (REQ-BEH-08 z-order): the pet must draw above the
// Dock's own window so a perched pet's feet stay visible on the Dock top;
// transient overlays draw above the pet; everything stays below the menu bar.
// Pure value arithmetic — NSWindow.Level is a value type, no AppKit objects
// (windows/panels) are instantiated here.

func runPanelLevelTests() -> [String] {
    var failures: [String] = []
    func expect(_ cond: Bool, _ msg: String) {
        if !cond { failures.append(msg) }
    }

    let dock = Int(CGWindowLevelForKey(.dockWindow))

    // 1. Sanity: the system reports a plausible Dock level (positive, below
    //    the menu bar). Guards against a future OS moving the Dock above us.
    expect(dock > 0 && dock < NSWindow.Level.mainMenu.rawValue,
           "unexpected Dock window level \(dock)")

    // 2. The pet sits exactly one level above the Dock.
    expect(PanelLevels.pet.rawValue == dock + 1,
           "pet level must be Dock+1 (got \(PanelLevels.pet.rawValue), dock \(dock))")

    // 3. Overlays sit exactly one level above the pet.
    expect(PanelLevels.overlay.rawValue == PanelLevels.pet.rawValue + 1,
           "overlay level must be pet+1 (got \(PanelLevels.overlay.rawValue))")

    // 4. Ordering contract: dock < pet < overlay < menu bar < status bar.
    expect(dock < PanelLevels.pet.rawValue, "pet must draw above the Dock")
    expect(PanelLevels.pet.rawValue < PanelLevels.overlay.rawValue,
           "overlays must draw above the pet")
    expect(PanelLevels.overlay.rawValue < NSWindow.Level.mainMenu.rawValue,
           "overlays must stay below the menu bar")
    expect(PanelLevels.pet.rawValue < NSWindow.Level.statusBar.rawValue,
           "pet must stay below status items")

    return failures
}