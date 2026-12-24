import AppKit

/// The pet's view: draws the current PetPose (PetSprite) and
/// forwards mouse/key events to the InteractionHandler (AppKit delivers
/// mouse events to views, not to tracking-area owners).
final class PetView: NSView {
    var pose = PetPose() {
        didSet {
            if !pose.looksSame(as: oldValue) { needsDisplay = true }
        }
    }

    /// Set by PetController; receives forwarded events.
    weak var interaction: InteractionHandler?

    override var isFlipped: Bool { false }   // y-up: feet baseline near the bottom

    override func draw(_ dirtyRect: NSRect) {
        PetSprite.draw(pose: pose, in: bounds)
    }

    // Only the dog's bounding area catches clicks; everything else falls
    // through to whatever is behind (wireframes §1: overlay, never in the way).
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: nil)   // window-base → view coords
        // With a prop the pet can be anywhere in the picture, so use what is drawn.
        if pose.animation.isActivity, let drawn = PetSprite.visibleBounds(pose: pose, in: bounds) {
            return drawn.contains(local) ? self : nil
        }
        let s = pose.sizeScale
        let dogRect = NSRect(x: bounds.midX - 62 * s, y: 4, width: 124 * s, height: 20 + 110 * s)
        return dogRect.contains(local) ? self : nil
    }

    /// Right-click (or control-click) menu, built fresh each time.
    var contextMenuProvider: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }

    // MARK: event forwarding

    override func mouseDown(with event: NSEvent) {
        interaction?.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        interaction?.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        interaction?.mouseUp(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        interaction?.mouseMoved(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        interaction?.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        // Petting samples stop; nothing to reset (detector window expires).
    }

    override func keyDown(with event: NSEvent) {
        interaction?.keyDown(with: event)
    }
}
