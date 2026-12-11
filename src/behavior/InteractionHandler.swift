import AppKit

/// Mouse/keyboard interaction on the pet view (wireframes §2):
///  - click            → wave reaction (+ focus-guard key note when typing)
///  - double-click     → joke bubble
///  - drag             → pet follows cursor; release → gravity/throw physics
///  - hover-pet        → ≥84 px sweeps in 1.25 s → expectant reaction (12 s cd)
/// Attached by PetController to the PetView; translates NSEvents into FSM calls.
final class InteractionHandler: NSObject {
    private weak var view: PetView?
    private var dragStartMouse: NSPoint = .zero
    private var dragStartWindow: NSPoint = .zero
    private var lastDragSamples: [(t: CFTimeInterval, p: NSPoint)] = []
    private var pointerDown = false
    private var didBeginDrag = false
    private static let dragThreshold: CGFloat = 4
    private var petting = PettingDetector()
    private var pettingClockStart = CACurrentMediaTime()
    private var lastClickTime: CFTimeInterval = 0

    /// Controller callbacks.
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((NSPoint /*window origin delta*/, NSPoint /*screen point*/) -> Void)?
    var onDragEnded: ((CGFloat /*vx px/s*/, CGFloat /*vy px/s*/) -> Void)?
    var onPetted: (() -> Void)?
    var onHover: (() -> Void)?
    var onKey: (() -> Void)?

    init(view: PetView) {
        self.view = view
        super.init()
    }

    func attach() {
        // Panel is already isMovable = false; no tracking area needed:
        // PetPanel sets acceptsMouseMovedEvents and PetView forwards
        // mouseMoved/mouseEntered through the responder chain, so events
        // arrive exactly once (a tracking-area owner would double-deliver).
    }

    // MARK: mouse

    func mouseDown(with event: NSEvent) {
        pointerDown = true
        didBeginDrag = false
        dragStartMouse = NSEvent.mouseLocation
        dragStartWindow = view?.window?.frame.origin ?? .zero
        lastDragSamples = [(event.timestamp, NSEvent.mouseLocation)]
        // Do NOT begin a drag yet — wait for real movement (dragThreshold) so a
        // plain click stays a click. Grabbing on mouseDown put the pet into
        // `.dragging`, which swallowed the click→wave reaction.
    }

    func mouseDragged(with event: NSEvent) {
        guard pointerDown else { return }
        let now = NSEvent.mouseLocation
        lastDragSamples.append((event.timestamp, now))
        if lastDragSamples.count > 8 { lastDragSamples.removeFirst() }
        let dx = now.x - dragStartMouse.x
        let dy = now.y - dragStartMouse.y
        if !didBeginDrag {
            guard hypot(dx, dy) >= Self.dragThreshold else { return }
            didBeginDrag = true
            onDragBegan?()
        }
        onDragMoved?(NSPoint(x: dragStartWindow.x + dx, y: dragStartWindow.y + dy), now)
    }

    func mouseUp(with event: NSEvent) {
        guard pointerDown else { return }
        pointerDown = false
        lastDragSamples.append((event.timestamp, NSEvent.mouseLocation))

        if didBeginDrag {
            // A real drag happened → release with throw velocity (last ~80 ms).
            let end = lastDragSamples.last!
            var vx: CGFloat = 0
            var vy: CGFloat = 0
            let graceStart = end.t - 0.08
            if let start = lastDragSamples.last(where: { $0.t >= graceStart }) ?? lastDragSamples.first,
               end.t > start.t {
                vx = (end.p.x - start.p.x) / CGFloat(end.t - start.t)
                vy = (end.p.y - start.p.y) / CGFloat(end.t - start.t)
            }
            onDragEnded?(vx, vy)
        } else {
            // No movement past the threshold → a click (or double-click). No drag
            // was begun, so the pet is still grounded and the reaction plays.
            let now = CACurrentMediaTime()
            if now - lastClickTime < 0.35 {
                onDoubleClick?()
            } else {
                onClick?()
            }
            lastClickTime = now
        }
        petting.reset()
    }

    func mouseMoved(with event: NSEvent) {
        onHover?()
        let t = CGFloat(event.timestamp - pettingClockStart)
        if petting.note(time: t, x: CGFloat(NSEvent.mouseLocation.x)) {
            onPetted?()
            pettingClockStart = event.timestamp
        }
    }

    func mouseEntered(with event: NSEvent) {
        pettingClockStart = event.timestamp
        petting.reset()
        onHover?()
    }

    // MARK: keyboard (focus guard typing signal while pet has events)

    func keyDown(with event: NSEvent) {
        onKey?()
    }
}
