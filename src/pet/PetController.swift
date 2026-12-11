import AppKit

/// The pet's screen controller: owns the panel + view + FSM + animator and
/// drives everything at 60 fps. One instance per screen (v0: main screen).
///
/// Responsibilities:
///  - tick the FSM, map FSM state → PetPose → window position/visibility
///  - translate InteractionHandler callbacks into FSM calls
///  - feed FocusGuard signals into the FSM context
///  - run the menu-bar exit/entrance choreography (runs into the menu bar)
///  - wire bubbles (jokes, nudges, meeting notices)
final class PetController {
    private var screen: NSScreen
    private let panel = PetPanel.makePetPanel()
    private let view = PetView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
    private let animator = PetAnimator()
    private var fsm: BehaviorFSM
    private let focusGuard: FocusGuard
    private let bubbles: BubbleManager
    private let interaction: InteractionHandler

    private var animationStartTime = CACurrentMediaTime()
    private var currentAnimation: PetAnimationName = .idle

    /// Live status-item x (screen coords) for the menu-bar exit target;
    /// StatusBarController sets this.
    var statusItemXProvider: (() -> CGFloat?) = { nil }
    /// REQ-BEH-09: platform surfaces the pet can stand on (e.g. desktop folder
    /// icon tops), in FSM screen-local space (y-up, origin at the screen's
    /// bottom-left, y = 0 at the floor/Dock top). Fed by a position source —
    /// Accessibility reader, .DS_Store parse, or manual placement — chosen
    /// separately; empty (default) = floor-only. Polled every tick, so the
    /// provider must stay cheap (cache internally).
    var platformProvider: () -> [Platform] = { [] }
    /// REQ-BEH-09 position source (opt-in Accessibility): desktop-icon frames in
    /// GLOBAL Cocoa coords (bottom-left origin, y-up). `tick()` converts these to
    /// screen-local `Platform`s for the pet's current screen each frame, so the
    /// coordinate math stays here (which owns `screen` + `dockFloorOffset`).
    /// Empty (default) when Accessibility is not granted → floor-only.
    var desktopIconProvider: () -> [CGRect] = { [] }
    /// Wellness nudger reference (activity notes + suppression).
    weak var wellness: WellnessNudger?
    /// Meeting state feeds suppression + choreography triggers.
    weak var meetingState: MeetingState?

    /// Chat streaming → thinking pose override (wireframes §10). Only
    /// overrides rest-like states; choreography always wins.
    private var chatThinking = false

    func setChatThinking(_ on: Bool) {
        chatThinking = on
    }

    /// Pet's current screen rect for bubble/chat anchoring; nil when hidden.
    var petScreenRect: NSRect? {
        panel.isVisible ? panel.frame : nil
    }

    private var settings = Settings.defaultSettings

    init(screen: NSScreen, focusGuard: FocusGuard, bubbles: BubbleManager, settings: Settings) {
        self.screen = screen
        self.focusGuard = focusGuard
        self.bubbles = bubbles
        self.settings = settings

        let startX = screen.visibleFrame.minX + screen.visibleFrame.width * 0.4
        fsm = BehaviorFSM(x: startX)
        interaction = InteractionHandler(view: view)
        view.interaction = interaction

        panel.contentView = view
        positionPanel(feetGlobalX: startX, feetGlobalY: screen.frame.minY + dockFloorOffset)
        applySettings(settings)
        wireInteraction()
        bubbles.setAnchorProvider { [weak self] in
            guard let self, self.panel.isVisible else { return nil }
            return self.panel.frame
        }
    }

    func applySettings(_ s: Settings) {
        settings = s
        focusGuard.configure(
            fullscreenRatio: CGFloat(s.behavior.fullscreenRatio),
            typingWindow: s.behavior.typingGuardSeconds,
            mediaBundleIds: s.behavior.mediaAppBundleIds)
        view.pose.skin = PetSkin.skin(id: s.behavior.skinId)
        view.pose.sizeScale = CGFloat(s.behavior.petScale)
    }

    func start() {
        animator.onTick = { [weak self] dt in self?.tick(dt: dt) }
        animator.start()
        panel.orderFrontRegardless()
    }

    func stop() {
        animator.stop()
        panel.orderOut(nil)
    }

    // MARK: - manual controls (menu bar)

    /// "Hide shiibby" → run into the menu bar (§9 exit). No bubble: the
    /// action is user-initiated, they already know.
    func manualHide() {
        fsm.beginMenuBarExit()
    }

    /// "Show shiibby" / meeting end → drop back in (§9 entrance).
    func manualShow() {
        let top = screen.frame.height
        fsm.beginMenuBarEnter(screenTop: top)
    }

    var isHidden: Bool {
        switch fsm.behavior {
        case .hidden, .focusHidden: return true
        default: return false
        }
    }

    // MARK: - keyboard control (REQ-BEH-10)

    /// Arrow-key down: ← / → walk, ↑ jump. Called by AppDelegate's global key
    /// monitor (fires only with Accessibility granted). No-op if the pet isn't
    /// in a controllable state.
    func handleArrowDown(_ keyCode: UInt16) {
        switch keyCode {
        case 126:
            // ↑ jump; pressed again mid-air → double jump (REQ-BEH-11).
            if !fsm.beginDockJump(direction: fsm.facingRight ? 1 : -1) {
                _ = fsm.tryDoubleJump()
            }
        case 123: fsm.arrowWalk(dir: -1, bounds: screenLocalBounds())          // ← left
        case 124: fsm.arrowWalk(dir: 1, bounds: screenLocalBounds())           // → right
        default: break
        }
    }

    /// Arrow-key up: stop a ← / → walk promptly.
    func handleArrowUp(_ keyCode: UInt16) {
        if keyCode == 123 || keyCode == 124 { fsm.arrowStop() }
    }

    // MARK: - tick

    private func tick(dt: CGFloat) {
        // Manual/test platforms + live desktop-icon tops (REQ-BEH-09), both in
        // FSM screen-local space. Icon frames arrive in global Cocoa coords and
        // are mapped to this screen's local floor-relative platforms here.
        // Gated by the Behavior-tab toggle so the user can disable perching
        // without revoking the OS Accessibility permission.
        let iconPlatforms = settings.behavior.iconPerching
            ? DesktopIconReader.platforms(
                from: desktopIconProvider(),
                screen: screen.frame,
                floorOffset: dockFloorOffset)
            : []
        let ctx = BehaviorFSMContext(
            screenBounds: screenLocalBounds(),
            statusItemX: statusItemXProvider().map { screenToLocalX($0) },
            screenTop: screen.frame.height,
            walksEnabled: settings.behavior.walksEnabled,
            focusSuppressed: focusGuard.shouldHide,
            platforms: platformProvider() + iconPlatforms)

        let events = fsm.tick(dt: dt, ctx: ctx)
        handle(events: events)
        render()
    }

    /// Screen-local coordinates: origin at the screen's bottom-left, y-up.
    private func screenLocalBounds() -> CGRect {
        CGRect(x: 0, y: 0, width: screen.frame.width, height: screen.frame.height)
    }

    /// REQ-BEH-08: height of the Dock band above the screen bottom. When the
    /// Dock sits at the bottom this is the pet's floor — it stands ON TOP of
    /// the Dock; 0 when the Dock is hidden, docked to a side, or absent.
    /// Recomputed every tick, so Dock size/orientation changes are tracked
    /// live (the pet rides the Dock up as it appears).
    private var dockFloorOffset: CGFloat {
        max(0, screen.visibleFrame.minY - screen.frame.minY)
    }

    /// Wireframes §4 (v0 slice): the pet follows the user's drag across
    /// displays. On release, re-anchor the coordinate frame to the screen
    /// under the pet's feet so it STAYS where it was dropped instead of
    /// snapping back to the launch screen. (Full §4 — one window per screen
    /// with shared roaming state — stays a later milestone; this is the
    /// single-pet version.) Called before releaseDrag, so the FSM is still
    /// `.dragging` and setDraggedPosition accepts the converted position.
    private func reanchorToScreenUnderFeet() {
        let feetGlobal = NSPoint(x: panel.frame.midX,
                                 y: panel.frame.minY + feetOffset)
        guard let target = NSScreen.screens.first(where: { $0.frame.contains(feetGlobal) }),
              target.frame != screen.frame else { return }
        let feetX = screen.frame.minX + fsm.x
        let feetY = screen.frame.minY + fsm.y
        // The target screen's own Dock band is its floor there (REQ-BEH-08).
        let targetOffset = max(0, target.visibleFrame.minY - target.frame.minY)
        screen = target
        fsm.setDraggedPosition(x: feetX - target.frame.minX,
                               y: max(0, feetY - target.frame.minY - targetOffset))
    }

    private func screenToLocalX(_ globalX: CGFloat) -> CGFloat {
        globalX - screen.frame.minX
    }

    private func handle(events: [FSMEvent]) {
        for e in events {
            switch e {
            case .focusSuppressed:
                bubbles.suppressFocusHidden = true
                bubbles.dismiss()
                panel.orderOut(nil)          // REQ-BEH-05: focus-guard hide is instant
            case .focusRestored:
                bubbles.suppressFocusHidden = false
                bubbles.pumpIfCleared()
                panel.orderFrontRegardless()
            case .reachedMenuBar:
                // Arrival at the status item: pulse it (§9 step 4).
                (NSApp.delegate as? AppDelegate)?.statusPulse()
            case .hideCompleted:
                panel.orderOut(nil)
                bubbles.suppressFocusHidden = false
            case .showCompleted:
                panel.orderFrontRegardless()
            case .landed:
                break // squash already in pose
            case .petted:
                break
            case .clicked, .walkStarted, .behaviorEnded, .cornerParked, .fallStarted,
                 .edgeHideStarted, .edgeEmergeStarted:
                break
            }
        }
    }

    private func render() {
        let b = fsm.behavior
        var anim: PetAnimationName
        let squash = fsm.squash
        var scale: CGFloat = 1
        var alpha: CGFloat = 1

        switch b {
        case .menuBarRun:
            anim = .run
        case .menuBarRise(let progress):
            anim = .rising
            scale = ExitAnimation.riseScale(progress: progress)
            alpha = ExitAnimation.riseAlpha(progress: progress)
        case .menuBarFall:
            anim = .falling
        case .hidden:
            anim = .hidden
            alpha = 0
        case .focusHidden:
            anim = .hidden
            alpha = 0
        case .airborne:
            // REQ-BEH-08: a dock jump shows the jump animation on the way up;
            // drops and throws keep the falling animation.
            anim = (fsm.airLaunchKind == .dockJump) ? .jump : .falling
        case .dragging:
            anim = .dragged
        default:
            anim = PetAnimationName(rawValue: fsm.animationHint) ?? .idle
        }

        // Chat thinking pose (wireframes §10): only over rest-like states —
        // menu-bar choreography, drag and physics always keep their animation.
        if chatThinking {
            switch b {
            case .idle, .walk, .oneShot, .cornerParked, .edgeHide, .edgeEmerge:
                anim = .expectant
            default:
                break
            }
        }

        if anim != currentAnimation {
            currentAnimation = anim
            animationStartTime = CACurrentMediaTime()
        }

        let pose = PetPose(
            animation: anim,
            timeInAnimation: CGFloat(CACurrentMediaTime() - animationStartTime),
            facingRight: fsm.facingRight,
            squash: squash,
            scale: scale,
            alpha: alpha,
            skin: PetSkin.skin(id: settings.behavior.skinId),
            sizeScale: CGFloat(settings.behavior.petScale))
        view.pose = pose

        // Position the panel from the feet: the dog's feet sit at
        // y = feetBaseline inside the 200-pt canvas, so the panel origin is
        // (feetX - width/2, feetY - feetBaseline). REQ-BEH-08: the floor is
        // the Dock top when the Dock is at the bottom of the screen.
        let feetGlobalX = screen.frame.minX + fsm.x
        let feetGlobalY = screen.frame.minY + dockFloorOffset + fsm.y
        positionPanel(feetGlobalX: feetGlobalX, feetGlobalY: feetGlobalY,
                      scale: scale, alpha: alpha)

        // Catch-all visibility: any drawn state must have the panel on screen
        // (covers menu-bar re-entry and focus restore after orderOut).
        if pose.animation != .hidden, !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private var feetOffset: CGFloat {
        // Panel is 200 tall; the dog's feet sit at y=24 inside it.
        PetSprite.feetBaseline
    }

    private func positionPanel(feetGlobalX: CGFloat, feetGlobalY: CGFloat,
                               scale: CGFloat = 1, alpha: CGFloat = 1) {
        let size = PetSprite.canvasSize
        let origin = NSPoint(x: feetGlobalX - size.width / 2, y: feetGlobalY - feetOffset)
        if panel.frame.origin != origin || abs(panel.alphaValue - alpha) > 0.01 {
            panel.setFrameOrigin(origin)
            panel.alphaValue = max(0, min(1, alpha))
        }
    }

    // MARK: - interaction wiring

    private func wireInteraction() {
        interaction.attach()

        interaction.onClick = { [weak self] in
            guard let self else { return }
            // A mouse click is NOT typing — must not feed the focus-guard hide
            // signal, which made the pet vanish for ~3 s on every click.
            self.wellness?.noteActivity()
            _ = self.fsm.handleClick()
        }
        interaction.onDoubleClick = { [weak self] in
            guard let self else { return }
            // REQ-BEH-08: double-click = leap off the perch.
            _ = self.fsm.beginDockJump()
            guard self.settings.behavior.jokesEnabled else { return }
            self.bubbles.show(BubbleText.random(BubbleText.jokes), duration: 8)
        }
        interaction.onPetted = { [weak self] in
            guard let self else { return }
            self.wellness?.noteActivity()
            if self.fsm.handlePet() { /* expectant reaction started */ }
        }
        interaction.onHover = { [weak self] in
            // Hover anywhere over the panel while edge-hidden = peek hover
            // → hop-back emergence (REQ-BEH-04). No-op in other states.
            _ = self?.fsm.handleEdgePeekHover()
        }
        interaction.onDragBegan = { [weak self] in
            self?.fsm.beginDrag()
            self?.bubbles.suppressDragging = true
            self?.bubbles.dismiss()
        }
        interaction.onDragMoved = { [weak self] windowOrigin, _ in
            guard let self else { return }
            // Panel origin (global) → FSM screen-local feet position, relative
            // to the Dock-top floor (REQ-BEH-08): feet global Y = origin.y +
            // feetBaseline; local = global - screen.minY - dockOffset.
            let localX = windowOrigin.x + PetSprite.canvasSize.width / 2 - self.screen.frame.minX
            let localY = windowOrigin.y + PetSprite.feetBaseline
                - self.screen.frame.minY - self.dockFloorOffset
            self.fsm.setDraggedPosition(x: localX, y: max(0, localY))
            // Move the panel while dragging.
            self.panel.setFrameOrigin(windowOrigin)
        }
        interaction.onDragEnded = { [weak self] vx, vy in
            guard let self else { return }
            self.bubbles.suppressDragging = false
            self.bubbles.pumpIfCleared()
            self.reanchorToScreenUnderFeet()
            self.fsm.releaseDrag(vx: vx, vy: vy, bounds: self.screenLocalBounds())
        }
        interaction.onKey = { [weak self] in
            self?.focusGuard.noteLocalKey()
            self?.wellness?.noteActivity()
        }
    }

    // MARK: - meeting hooks

    /// Meeting started → announce, then run into the menu bar (§9).
    /// Order matters: show() presents synchronously while unsuppressed;
    /// suppressing first would strand the announcement in the queue.
    func handleMeetingStart() {
        fsm.beginMenuBarExit()
        bubbles.show(BubbleText.random(BubbleText.meetingStart), duration: 4)
        bubbles.suppressMeeting = true
    }

    /// Meeting ended → drop back in (§9 entrance) + unsuppress. The
    /// announcement is delayed until the pet has actually landed so the
    /// bubble anchor (the visible panel) exists.
    func handleMeetingEnd() {
        manualShow()
        bubbles.suppressMeeting = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self else { return }
            self.bubbles.show(BubbleText.random(BubbleText.meetingEnd), duration: 4)
            self.bubbles.pumpIfCleared()
        }
    }
}
