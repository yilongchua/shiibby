import AppKit

/// Window levels (REQ-BEH-08): the pet must draw above the Dock's own window
/// (level 20) so a perched pet's feet stay visible on the Dock top; transient
/// overlays (bubbles, chat, undo bar) draw one level higher. All stay below
/// the menu bar (24) and status items (25).
enum PanelLevels {
    /// The Dock's window level — queried, not hardcoded.
    static let dock = Int(CGWindowLevelForKey(.dockWindow))
    /// Pet panel: Dock + 1.
    static let pet = NSWindow.Level(rawValue: dock + 1)
    /// Bubbles / chat panel / undo bar: Dock + 2.
    static let overlay = NSWindow.Level(rawValue: dock + 2)
}

/// Borderless, non-activating overlay panel for the pet (wireframes §1):
/// clicks never change the frontmost app; visible on every Space, next to
/// fullscreen apps; Dock+1 level; transparent; mouse events ON.
final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func makePetPanel() -> PetPanel {
        let panel = PetPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.level = PanelLevels.pet
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.worksWhenModal = true
        return panel
    }
}

/// Bubble panel: same window properties but Dock+2 level (above the pet),
/// ignoresMouseEvents = true and a shadow (wireframes §1). Managed by
/// BubbleManager.
final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func makeBubblePanel() -> BubblePanel {
        let panel = BubblePanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.level = PanelLevels.overlay
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.worksWhenModal = true
        return panel
    }
}
