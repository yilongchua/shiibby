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
    /// bottom-left, y = 0 at the TRUE screen floor — REQ-BEH-08 revised). Fed
    /// by a position source — Accessibility reader, .DS_Store parse, or manual
    /// placement — chosen separately; empty (default) = floor-only. Polled
    /// every tick, so the provider must stay cheap (cache internally).
    var platformProvider: () -> [Platform] = { [] }
    /// REQ-BEH-09 position source (opt-in Accessibility): desktop-icon frames in
    /// GLOBAL Cocoa coords (bottom-left origin, y-up). `tick()` converts these to
    /// screen-local `Platform`s for the pet's current screen each frame, so the
    /// coordinate math stays here (which owns `screen` + `dockFloorOffset`).
    /// Empty (default) when Accessibility is not granted → floor-only.
    var desktopIconProvider: () -> [CGRect] = { [] }
    /// REQ-BEH-08 (revised): the Dock's visible panel frame in GLOBAL Cocoa
    /// coords, or nil when unknown (Accessibility not granted / Dock hidden /
    /// side-docked / unreadable). Fed by DockPanelCache. The Dock is a
    /// mountable PLATFORM on the true screen floor — outside its x-span the
    /// pet walks the desktop floor, so it never floats at Dock height.
    var dockPanelProvider: () -> CGRect? = { nil }
    /// Wellness nudger reference (activity notes + suppression).
    weak var wellness: WellnessNudger?
    /// Meeting state feeds suppression + choreography triggers.
    weak var meetingState: MeetingState?

    /// Right-click menu on the pet (REQ-BEH-07).
    var contextMenuProvider: (() -> NSMenu?)? {
        get { view.contextMenuProvider }
        set { view.contextMenuProvider = newValue }
    }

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
        // True floor (REQ-BEH-08 revised): y = 0 is the screen bottom; the
        // first tick's auto-mount hops the pet onto the Dock when startX
        // falls inside the Dock's x-span.
        positionPanel(feetGlobalX: startX, feetGlobalY: screen.frame.minY)
        applySettings(settings)
        wireInteraction()
        bubbles.setAnchorProvider { [weak self] in
            guard let self, self.panel.isVisible else { return nil }
            // The pet's drawn outline, not the 200-pt window with its empty margin.
            let bounds = NSRect(origin: .zero, size: self.panel.frame.size)
            guard let local = PetSprite.visibleBounds(pose: self.view.pose, in: bounds) else {
                return self.panel.frame
            }
            return local.offsetBy(dx: self.panel.frame.minX, dy: self.panel.frame.minY)
        }
    }

    func applySettings(_ s: Settings) {
        settings = s
        fsm.mix = s.behavior.actionMix
        focusGuard.configure(
            fullscreenRatio: CGFloat(s.behavior.fullscreenRatio),
            typingWindow: s.behavior.typingGuardSeconds,
            mediaBundleIds: s.behavior.mediaAppBundleIds,
            typingEnabled: s.behavior.hideWhileTyping)
        let skin = PetSkin.skin(id: s.behavior.skinId)
        view.pose.skin = skin
        fsm.oneShotDuration = { shot in
            let name: PetAnimationName
            switch shot {
            case .cute: name = .cute
            case .wave: name = .wave
            case .jump: name = .jump
            case .review: name = .review
            case .expectant: name = .expectant
            }
            return skin.artwork?.motions[name.rawValue]?.seconds ?? shot.duration
        }
        // REQ-BEH-13: length, end point and room needed come from the pictures.
        let size = CGFloat(s.behavior.petScale)
        fsm.activityDuration = { activity in
            guard let m = skin.artwork?.motions[activity.rawValue] else { return activity.duration }
            // Repeating movements end on a whole turn, so they never stop mid-bite.
            return m.repeats ? max(1, (activity.duration / m.seconds).rounded()) * m.seconds : m.seconds
        }
        fsm.activityExit = { activity in
            guard let out = skin.artwork?.motions[activity.rawValue]?.exit else { return .zero }
            return CGVector(dx: CGFloat(out[0]) * size, dy: CGFloat(out[1]) * size)
        }
        fsm.activityReach = { activity in
            if let r = skin.artwork?.motions[activity.rawValue]?.reach {
                return (max(0, CGFloat(r[0])) * size, max(0, CGFloat(r[1])) * size)
            }
            guard let art = skin.artwork, let name = PetAnimationName(rawValue: activity.rawValue),
                  let drawn = art.opaqueBounds(for: PetPose(animation: name, skin: skin)) else { return (0, 0) }
            let mid = PetSprite.canvasSize.width / 2
            return (max(0, mid - drawn.minX) * size, max(0, drawn.maxX - mid) * size)
        }
        view.pose.sizeScale = size
    }

    // MARK: - activities (REQ-BEH-13)

    var availableActivities: [Activity] { PetSkin.skin(id: settings.behavior.skinId).artwork?.activities ?? [] }

    func startActivity(_ activity: Activity) {
        guard availableActivities.contains(activity) else { return }
        fsm.beginActivity(activity, ctx: context())
    }

    func start() {
        animator.onTick = { [weak self] dt in self?.tick(dt: dt) }
        animator.start()
        panel.orderFrontRegardless()
    }

    func stop() {
        animator.stop()
        if fadeStart != nil { leftover.panel.orderOut(nil); fadeStart = nil }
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

    /// "Interacting with the pet": hovering it, or clicked / dragged / petted it
    /// (or used the arrows) within the last 10 s and not clicked elsewhere since.
    /// Arrow keys are only taken from other apps while this is true.
    private var engagedUntil: CFTimeInterval = 0
    func noteEngaged() { engagedUntil = CACurrentMediaTime() + 10 }
    func disengage() { engagedUntil = 0 }
    var isEngaged: Bool {
        guard panel.isVisible, !isHidden else { return false }
        return CACurrentMediaTime() < engagedUntil || panel.frame.contains(NSEvent.mouseLocation)
    }

    /// Arrow-key down: ← / → walk, ↑ jump. Called by AppDelegate's global key
    /// monitor (fires only with Accessibility granted). No-op if the pet isn't
    /// in a controllable state.
    func handleArrowDown(_ keyCode: UInt16) {
        noteEngaged()
        switch keyCode {
        case 126:
            // ↑ jump; pressed again mid-air → double jump (REQ-BEH-11).
            if !fsm.beginDockJump(direction: fsm.facingRight ? 1 : -1) {
                _ = fsm.tryDoubleJump()
            }
        case 123: fsm.arrowWalk(dir: -1, bounds: screenLocalBounds(), halfWidth: bodyHalfWidth())          // ← left
        case 124: fsm.arrowWalk(dir: 1, bounds: screenLocalBounds(), halfWidth: bodyHalfWidth())           // → right
        default: break
        }
    }

    /// Arrow-key up: stop a ← / → walk promptly.
    func handleArrowUp(_ keyCode: UInt16) {
        if keyCode == 123 || keyCode == 124 { fsm.arrowStop() }
    }

    // MARK: - tick

    private func tick(dt: CGFloat) {
        let events = fsm.tick(dt: dt, ctx: context())
        handle(events: events)
        render()
    }

    private func context() -> BehaviorFSMContext {
        // Manual/test platforms + live desktop-icon tops (REQ-BEH-09), both in
        // FSM screen-local space. Icon frames arrive in global Cocoa coords and
        // are mapped to this screen's local platforms here — measured from the
        // TRUE screen floor (floorOffset 0; REQ-BEH-08 revised). Gated by the
        // Behavior-tab toggle so the user can disable perching without revoking
        // the OS Accessibility permission.
        let iconPlatforms = settings.behavior.iconPerching
            ? DesktopIconReader.platforms(
                from: desktopIconProvider(),
                screen: screen.frame,
                floorOffset: 0)
            : []
        let hour = Calendar.current.component(.hour, from: Date())
        return BehaviorFSMContext(
            screenBounds: screenLocalBounds(),
            statusItemX: statusItemXProvider().map { screenToLocalX($0) },
            screenTop: screen.frame.height,
            walksEnabled: settings.behavior.walksEnabled,
            focusSuppressed: focusGuard.shouldHide,
            platforms: platformProvider() + iconPlatforms + dockPlatformList(),
            halfWidth: bodyHalfWidth(),
            activities: settings.behavior.activitiesEnabled && !chatThinking ? availableActivities : [],
            isNight: hour >= 22 || hour < 6)
    }

    /// Half the drawn width of the pet (widest of its resting and walking
    /// poses, either facing, at the current size), so walking keeps the whole
    /// body on screen rather than just the feet point.
    private func bodyHalfWidth() -> CGFloat {
        let grow = max(1, CGFloat(settings.behavior.petScale))
        let rect = NSRect(x: 0, y: 0, width: PetSprite.canvasSize.width * grow,
                          height: PetSprite.canvasSize.height * grow)
        var widest: CGFloat = 0
        for anim in [PetAnimationName.idle, .walk] {
            for facing in [true, false] {
                var pose = view.pose
                pose.animation = anim; pose.facingRight = facing
                pose.scale = 1; pose.squash = 0; pose.alpha = 1
                if let b = PetSprite.visibleBounds(pose: pose, in: rect) {
                    widest = max(widest, max(abs(b.minX - rect.midX), abs(b.maxX - rect.midX)))
                }
            }
        }
        // Small breathing room; never more than a quarter of the screen.
        return min(widest + 4, screen.frame.width / 4)
    }

    /// Screen-local coordinates: origin at the screen's bottom-left, y-up.
    private func screenLocalBounds() -> CGRect {
        CGRect(x: 0, y: 0, width: screen.frame.width, height: screen.frame.height)
    }

    /// REQ-BEH-08: height of the Dock band above the screen bottom — the top
    /// surface of the Dock platform. 0 when the Dock is hidden, docked to a
    /// side, or absent (then there is no Dock platform at all). Recomputed on
    /// every access, so Dock size/orientation changes are tracked live.
    private var dockFloorOffset: CGFloat {
        max(0, screen.visibleFrame.minY - screen.frame.minY)
    }

    /// REQ-BEH-08 (revised): the Dock as a mountable `Platform` on the TRUE
    /// screen floor, spanning only the visible panel's x-range (Dock
    /// Accessibility tree — `visibleFrame` reserves the band across the whole
    /// width and cannot localise the panel). Empty when the band is absent, the
    /// panel frame is unknown (Accessibility not granted), or the panel is not
    /// on this screen — floor-only, the correct never-floating degradation.
    private func dockPlatformList() -> [Platform] {
        let offset = dockFloorOffset
        guard offset > 0, let panel = dockPanelProvider(),
              panel.intersects(screen.frame) else { return [] }
        let minX = max(0, panel.minX - screen.frame.minX)
        let maxX = min(screen.frame.width, panel.maxX - screen.frame.minX)
        guard maxX - minX >= 40 else { return [] }
        return [Platform(minX: minX, maxX: maxX, topY: offset, mountable: true)]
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
        // REQ-BEH-08 (revised): the target screen's floor is its own bottom —
        // fsm.y is an absolute height above it. Whatever perch exists there
        // (Dock / icons) is picked up from that screen's platform list on the
        // next tick; the Dock panel only ever lives on its own screen.
        screen = target
        fsm.setDraggedPosition(x: feetX - target.frame.minX,
                               y: max(0, feetY - target.frame.minY))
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

        // Leaps already in the air: picture pets show the airborne frame, since
        // their jump movement starts with a crouch on the ground.
        let skin = PetSkin.skin(id: settings.behavior.skinId)
        if skin.artwork != nil, anim == .jump, b != .oneShot(.jump) { anim = .rising }

        // Chat thinking pose (wireframes §10): only over rest-like states —
        // menu-bar choreography, drag and physics always keep their animation.
        if chatThinking {
            switch b {
            case .idle, .walk, .oneShot, .activity, .cornerParked, .edgeHide, .edgeEmerge:
                anim = .expectant
            default:
                break
            }
        }

        if anim != currentAnimation {
            currentAnimation = anim
            animationStartTime = CACurrentMediaTime()
        }

        var pose = PetPose(
            animation: anim,
            timeInAnimation: CGFloat(CACurrentMediaTime() - animationStartTime),
            facingRight: fsm.facingRight,
            squash: squash,
            scale: scale,
            alpha: alpha,
            skin: skin,
            sizeScale: CGFloat(settings.behavior.petScale),
            thinking: chatThinking)
        crossfade(to: &pose)
        view.pose = pose

        // Position the panel from the feet: the dog's feet sit at
        // y = feetBaseline inside the 200-pt canvas, so the panel origin is
        // (feetX - width/2, feetY - feetBaseline). REQ-BEH-08 (revised): the
        // floor is the TRUE screen bottom — fsm.y is already an absolute height
        // above it (0 = desktop floor; the Dock is a platform, not an offset).
        let feetGlobalX = screen.frame.minX + fsm.x
        let feetGlobalY = screen.frame.minY + fsm.y
        positionPanel(feetGlobalX: feetGlobalX, feetGlobalY: feetGlobalY,
                      scale: scale, alpha: alpha)

        bubbles.followAnchor()   // keep an open bubble on the pet as it moves

        // Catch-all visibility: any drawn state must have the panel on screen
        // (covers menu-bar re-entry and focus restore after orderOut).
        if pose.animation != .hidden, !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    // MARK: - fading props in and out (REQ-BEH-13)

    private static let fadeSeconds: CFTimeInterval = 0.3
    /// Shows the scene being left where it was, while the pet moves on: the
    /// hill stays put as the pet jumps off it, the bowl as it is picked up.
    private lazy var leftover: (panel: PetPanel, view: PetView) = {
        let p = PetPanel.makePetPanel(), v = PetView(frame: .zero)
        p.ignoresMouseEvents = true
        p.contentView = v
        return (p, v)
    }()
    private var fadeStart: CFTimeInterval?

    /// The new scene appears over the old one, which then goes, so the pet
    /// never turns see-through.
    private func crossfade(to pose: inout PetPose) {
        let old = view.pose
        if old.animation != pose.animation, old.animation.isActivity || pose.animation.isActivity,
           old.animation != .hidden, pose.animation != .hidden, panel.isVisible {
            leftover.view.pose = old
            leftover.view.pose.alpha = 1
            leftover.panel.setFrame(panel.frame, display: true)
            leftover.panel.order(.below, relativeTo: panel.windowNumber)
            fadeStart = CACurrentMediaTime()
        }
        guard let start = fadeStart else { return }
        let t = CGFloat((CACurrentMediaTime() - start) / Self.fadeSeconds)
        guard t < 1, pose.animation != .hidden else {
            leftover.panel.orderOut(nil)
            fadeStart = nil
            return
        }
        pose.alpha *= max(0.05, min(1, 2 * t))
        leftover.panel.alphaValue = min(1, 2 - 2 * t)
    }

    private var feetOffset: CGFloat {
        // Panel is 200 tall; the dog's feet sit at y=24 inside it.
        PetSprite.feetBaseline
    }

    private func positionPanel(feetGlobalX: CGFloat, feetGlobalY: CGFloat,
                               scale: CGFloat = 1, alpha: CGFloat = 1) {
        // Larger sizes get a larger panel, so ears and tails are not cut off.
        // Activities with a prop need more room.
        let art = view.pose.skin.artwork
        let canvas = (art?.canvasRect(for: view.pose).width ?? PetSprite.canvasSize.width) / PetSprite.canvasSize.width
        let grow = max(1, CGFloat(settings.behavior.petScale)) * canvas
        let size = NSSize(width: PetSprite.canvasSize.width * grow, height: PetSprite.canvasSize.height * grow)
        if panel.frame.size != size { panel.setContentSize(size) }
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
            self.noteEngaged()
            _ = self.fsm.handleClick()
        }
        interaction.onDoubleClick = { [weak self] in
            guard let self else { return }
            // REQ-BEH-08: double-click = leap off the perch.
            _ = self.fsm.beginDockJump()
            guard self.settings.behavior.jokesEnabled else { return }
            self.bubbles.showReplacing(BubbleText.nextJoke(), duration: 8)
        }
        interaction.onPetted = { [weak self] in
            guard let self else { return }
            self.wellness?.noteActivity()
            self.noteEngaged()
            if self.fsm.handlePet() { /* expectant reaction started */ }
        }
        interaction.onHover = { [weak self] in
            self?.noteEngaged()
            // Hover anywhere over the panel while edge-hidden = peek hover
            // → hop-back emergence (REQ-BEH-04). No-op in other states.
            _ = self?.fsm.handleEdgePeekHover()
        }
        interaction.onDragBegan = { [weak self] in
            self?.noteEngaged()
            self?.fsm.beginDrag()
            self?.bubbles.suppressDragging = true
            self?.bubbles.dismiss()
        }
        interaction.onDragMoved = { [weak self] windowOrigin, _ in
            guard let self else { return }
            // Panel origin (global) → FSM screen-local feet position, absolute
            // above the TRUE screen bottom (REQ-BEH-08 revised): feet global Y
            // = origin.y + feetBaseline; local = global - screen.minY.
            let localX = windowOrigin.x + self.panel.frame.width / 2 - self.screen.frame.minX
            let localY = windowOrigin.y + PetSprite.feetBaseline
                - self.screen.frame.minY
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
        // Already back on screen (the user chose Show during the meeting):
        // no second entrance.
        switch fsm.behavior {
        case .hidden, .menuBarRun, .menuBarRise: manualShow()
        default: break
        }
        bubbles.suppressMeeting = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self else { return }
            self.bubbles.show(BubbleText.random(BubbleText.meetingEnd), duration: 4)
            self.bubbles.pumpIfCleared()
        }
    }
}
