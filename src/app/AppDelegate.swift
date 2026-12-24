import AppKit
import SwiftUI

/// App bootstrap: single-instance guard, settings load, module wiring
/// (status bar ↔ pet ↔ focus guard ↔ bubbles ↔ wellness ↔ meeting ↔
/// schedule ↔ chat), and the settings window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: Settings!
    private var statusBar: StatusBarController!
    private var petController: PetController!
    private let focusGuard = FocusGuard()
    private let bubbles = BubbleManager()
    private var wellness: WellnessNudger!
    private let meetingState = MeetingState()
    private let meetingDetector = MeetingDetector()
    private let petMenu = PetContextMenu()
    private var settingsWindow: NSWindow?
    private var globalKeyMonitor: Any?
    private let arrowTap = ArrowKeyTap()

    // Chat (M4): registry + availability probing + bubble UI.
    private var chatRegistry: ProviderRegistry?
    private var chatAvailability: Availability?
    private var chatUI: ChatBubbleController?
    private var chatProbeTimer: Timer?

    // Schedule (M3): rule store + wall-clock engine + undo UI.
    private var ruleStore: RuleStore!
    private var scheduleEngine: ScheduleEngine?
    private let undoPanel = UndoBarPanel()
    private var undoCountdownTimer: Timer?

    // REQ-BEH-09: desktop-icon platform source (opt-in Accessibility).
    private let desktopIcons = DesktopIconCache()
    // REQ-BEH-08 (revised): Dock panel frame source (same opt-in grant). NOT
    // gated by the icon-perching toggle — standing on the Dock is floor
    // geometry; without the grant it degrades to floor-only (never floats).
    private let dockPanel = DockPanelCache()

    // REQ-BEH-12: built-in caffeinate — native IOKit equivalent of
    // `caffeinate -i -d`. Default off; toggle in Settings ▸ Behavior.
    private let keepAwake = KeepAwakeManager()

    // MARK: - lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: if another shiibby is already running, exit.
        let bundleID = Bundle.main.bundleIdentifier ?? "local.shiibby"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if let other = others.first {
            NSLog("shiibby: another instance (pid \(other.processIdentifier)) is running — exiting")
            other.activate(options: [.activateIgnoringOtherApps])
            NSApp.terminate(nil)
            return
        }

        do {
            try Settings.ensureDirs()
        } catch {
            NSLog("shiibby: could not create app-support dir: \(error)")
        }
        ruleStore = RuleStore()
        settings = ruleStore.settings

        // Home-screen pet (REQ-PET-04): Built-in Display when multiple
        // displays exist; the only screen otherwise. Never NSScreen.main —
        // it follows the key window and can land on an external display.
        guard let screen = Self.homeScreen() else {
            NSLog("shiibby: no screens — exiting")
            NSApp.terminate(nil)
            return
        }
        NSLog("shiibby: home screen = \(screen.localizedName)")

        statusBar = StatusBarController()
        petController = PetController(screen: screen, focusGuard: focusGuard,
                                       bubbles: bubbles, settings: settings)
        petController.statusItemXProvider = { [weak statusBar] in statusBar?.statusItemScreenX }
        // REQ-BEH-09: feed desktop-icon tops as perchable platforms. The cache
        // reads Finder via Accessibility off the main thread (empty until the
        // user grants the permission — shiibby never prompts without a user click).
        if settings.behavior.iconPerching { desktopIcons.start() }
        petController.desktopIconProvider = { [weak self] in
            self?.desktopIcons.framesGlobalCocoa() ?? []
        }
        // REQ-BEH-08 (revised): the Dock becomes a mountable platform on the
        // true floor. Same opt-in Accessibility grant; without it there is no
        // Dock platform and the pet walks the desktop floor (never floats).
        dockPanel.start()
        petController.dockPanelProvider = { [weak self] in
            self?.dockPanel.frameGlobalCocoa()
        }
        // REQ-BEH-12: apply the persisted keep-awake toggle at launch.
        keepAwake.setActive(settings.behavior.keepAwakeEnabled)
        petController.start()

        // Wellness nudges.
        wellness = WellnessNudger()
        wellness.onNudge = { [weak self] text in
            self?.bubbles.show(text, duration: 10)
        }
        wellness.isSuppressed = { [weak self] in
            guard let self else { return true }
            return self.meetingState.isActive
                || self.bubbles.suppressDragging
                || self.bubbles.suppressFocusHidden
        }
        petController.wellness = wellness
        wellness.setEnabled(settings.behavior.nudgesEnabled)

        // Meeting detection → MeetingState (60 s debounce) → choreography.
        meetingState.onChange = { [weak self] active in
            guard let self else { return }
            if active {
                self.petController.handleMeetingStart()
            } else {
                self.petController.handleMeetingEnd()
            }
        }
        meetingDetector.onSignal = { [weak self] in
            self?.meetingState.noteActiveSignal()
        }
        petController.meetingState = meetingState
        applyMeetingDetection(settings.behavior)

        // REQ-BEH-07: manual meeting, from the pet's right-click menu.
        petMenu.isManualMeeting = { [weak self] in self?.meetingState.isManual ?? false }
        petMenu.onSetManualMeeting = { [weak self] on in self?.meetingState.setManual(on) }
        petMenu.activities = { [weak self] in self?.petController.availableActivities ?? [] }
        petMenu.onActivity = { [weak self] in self?.petController.startActivity($0) }
        petController.contextMenuProvider = { [weak self] in self?.petMenu.makeMenu() }
        statusBar.isManualMeetingProvider = { [weak self] in self?.meetingState.isManual ?? false }
        statusBar.onEndManualMeeting = { [weak self] in self?.meetingState.setManual(false) }

        // Status-bar wiring (exactly four top-level items).
        statusBar.onSettings = { [weak self] in self?.openSettings() }
        statusBar.onHideToggle = { [weak self] in
            guard let self else { return }
            if self.petController.isHidden {
                self.petController.manualShow()
            } else {
                self.petController.manualHide()
            }
        }
        statusBar.onQuit = { NSApp.terminate(nil) }
        statusBar.onScheduleTogglePause = { [weak self] in
            guard let self, let engine = self.scheduleEngine else { return }
            engine.setPaused(!engine.isPaused)
        }
        statusBar.onScheduleOpenSettings = { [weak self] in self?.openSettings() }
        statusBar.isPetHiddenProvider = { [weak self] in self?.petController.isHidden ?? false }
        statusBar.isPausedProvider = { [weak self] in
            self?.scheduleEngine?.isPaused ?? self?.settings.schedulePaused ?? false
        }

        // Best-effort global key monitor for the typing signal. Without
        // Input-Monitoring/Accessibility permission this simply never fires —
        // degradation is documented, fullscreen/media signals still work.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return }
            // REQ-BEH-10: arrow keys drive the pet (← → walk, ↑ jump) when the
            // keyboard-control toggle is on. Handled as control and NOT fed to
            // the typing/focus-guard signal, so driving the pet never hides it.
            // Needs Accessibility (same grant as REQ-BEH-09); no-ops without it.
            // Plain arrows are not consumed, so they still reach the focused app.
            let isArrow = (123...126).contains(Int(event.keyCode))
            // With the active tap running, arrows are handled (and consumed)
            // there; this passive path is only the no-tap fallback.
            if isArrow, self.arrowTap.isRunning { return }
            if self.settings.behavior.keyboardControl, isArrow {
                if event.type == .keyDown { self.petController.handleArrowDown(event.keyCode) }
                else { self.petController.handleArrowUp(event.keyCode) }
                return
            }
            guard event.type == .keyDown else { return }
            self.focusGuard.noteLocalKey()
            self.wellness?.noteActivity()
        }
        // Active tap: consume arrows only while the user is interacting with the pet.
        arrowTap.isEngaged = { [weak self] in
            guard let self else { return false }
            return self.settings.behavior.keyboardControl && self.petController.isEngaged
        }
        arrowTap.onArrow = { [weak self] code, down in
            guard let self else { return }
            if down { self.petController.handleArrowDown(code); self.wellness?.noteActivity() }
            else { self.petController.handleArrowUp(code) }
        }
        _ = arrowTap.start()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            self?.focusGuard.noteLocalKey()
            self?.wellness?.noteActivity()
            return event
        }

        // Activity notes from mouse movement keep the wellness work-window honest.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            // A click in another app ends "interacting with the pet" (arrows go back to that app).
            if event.type != .scrollWheel { self?.petController.disengage() }
            self?.wellness?.noteActivity()
        }

        // Re-anchor on wake (schedule catch-up policy is engine-side, M3).
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification, object: nil)

        // Chat (REQ-CHAT-01..06): registry with two local providers,
        // availability probing (launch + wake + 5 min while enabled), and
        // the badge/bubble UI. Chat off by default → zero sockets until the
        // user enables it AND a provider probes available.
        setupChat()

        // Schedule (M3): wall-clock rule engine with safety rails, 60 s
        // undo, and append-only audit log.
        setupSchedule()

        // REQ-SYS-06: recovered or read-only settings are never a silent event.
        if ruleStore.loadNotice != nil { openSettings() }

        // REQ-SYS-07: show Setup once. Saving marks the first launch as done.
        if ruleStore.isFirstLaunch {
            if SystemPermissions().shouldOpenSetup(isFirstLaunch: true) { openSettings(tab: .setup) }
            try? ruleStore.save()
        }

        NSLog("shiibby: launched (pid \(ProcessInfo.processInfo.processIdentifier))")
    }

    /// REQ-MTG-01: detection follows the "Meeting auto-hide" toggle, at launch
    /// and on every save. Turning it off mid-meeting brings the pet back now
    /// instead of leaving it hidden (a manual meeting is left alone).
    private func applyMeetingDetection(_ behavior: BehaviorSettings) {
        meetingDetector.configure(targetBundleIds: ["com.tinyspeck.slackmacgap"],
                                  patterns: behavior.meetingPatterns)
        meetingDetector.setEnabled(behavior.meetingDetectionEnabled)
        if !behavior.meetingDetectionEnabled && !meetingState.isManual {
            meetingState.endMeeting()
        }
    }

    // MARK: - schedule wiring

    private func setupSchedule() {
        let store: RuleStore = ruleStore
        store.onSaveProblemChange = { [weak self] in self?.reportProblem($0) }
        let audit = AuditLog()
        audit.onWriteProblemChange = { [weak self] in self?.reportProblem($0) }
        let engine = ScheduleEngine(
            store: store,
            catalog: AppCatalog(),
            registry: ActionRegistry.makeDefault(),
            executor: AppExecutor(),
            chrome: ChromeProfiles(),
            audit: audit)
        // Live rail signals: rail 5 meeting guard + rail 4 typing deferral.
        engine.meetingActiveProvider = { [weak self] in
            self?.meetingState.isActive ?? false
        }
        engine.meetingProtectionProvider = { [weak self] in
            self?.meetingDetector.protection ?? .off
        }
        engine.typingProvider = { [weak self] in
            self?.focusGuard.isTyping ?? false
        }
        // Rail 6: any executed close pops the 60 s floating undo panel.
        engine.undo.onOffer = { [weak self] _ in self?.showUndoPanel() }
        // Rail 4: warn before closing an app the user is still typing in.
        engine.onCloseWarningsChange = { [weak self] rules in
            guard let self else { return }
            self.closeWarningShown = !rules.isEmpty
            guard !rules.isEmpty else { return self.bubbles.dismissUrgent() }
            let names = rules.map(\.displayName).joined(separator: ", ")
            let seconds = Int(ScheduleEngine.closeWarningSeconds)
            // The engine takes it down; the extra time only covers its 2 s recheck.
            self.bubbles.showUrgent("⏰ Closing \(names) in \(seconds) seconds. Save your work!",
                                    duration: ScheduleEngine.closeWarningSeconds + 5)
        }
        scheduleEngine = engine

        // Menu-bar "Focus session" submenu: upcoming fire times.
        statusBar.upcomingProvider = { [weak self] in
            guard let engine = self?.scheduleEngine else { return [] }
            let fmt = DateFormatter()
            fmt.dateFormat = "EEE HH:mm"
            return engine.upcomingFireTimes().map { entry in
                (label: "\(entry.rule.displayName) — \(entry.rule.action) · \(fmt.string(from: entry.fireDate))",
                 when: entry.fireDate)
            }
        }

        engine.start()
        let enabled = store.rules.filter { $0.enabled }.count
        NSLog("shiibby: schedule engine started (\(store.rules.count) rules, \(enabled) enabled)")
    }

    // MARK: - problems the user must know about (REQ-SYS-06)

    /// Shown at the top of the settings window for as long as they last.
    private func currentNotices() -> [StoreNotice] {
        [ruleStore.loadNotice,
         ruleStore.saveProblem.map { StoreNotice(text: $0) },
         scheduleEngine?.audit.writeProblem.map { StoreNotice(text: $0) }].compactMap { $0 }
    }

    private var closeWarningShown = false

    /// Something stopped (or resumed) being written to disk.
    private func reportProblem(_ problem: String?) {
        guard let problem else { return }
        NSLog("shiibby: \(problem)")
        // Never replace a close warning; the settings window shows this anyway.
        if !closeWarningShown { bubbles.showUrgent(problem, duration: 10) }
    }

    // MARK: - undo panel (rail 6)

    private var lastUndoEntryIDs: Set<UUID> = []

    private func showUndoPanel() {
        refreshUndoPanel()
        guard undoCountdownTimer == nil else { return }
        undoCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.refreshUndoPanel()
            if self.undoCountdownTimer == nil { t.invalidate() }
        }
    }

    private func refreshUndoPanel() {
        guard let engine = scheduleEngine else { return }
        engine.undo.pruneExpired()
        let active = engine.undo.activeEntries()
        guard !active.isEmpty else {
            undoPanel.hide()
            undoCountdownTimer?.invalidate()
            undoCountdownTimer = nil
            lastUndoEntryIDs = []
            return
        }
        let remaining = engine.undo.remainingSeconds() ?? 0
        let names = active.map { $0.displayName }.joined(separator: ", ")
        let message = "✅ Closed \(names) — ↩ undo (\(remaining / 60):\(String(format: "%02d", remaining % 60)))"
        let ids = Set(active.map { $0.id })
        if ids != lastUndoEntryIDs {
            lastUndoEntryIDs = ids
            undoPanel.show(message: message) { [weak self] in
                guard let self, let engine = self.scheduleEngine else { return }
                engine.undo.undoAll()
                self.undoPanel.hide()
                self.lastUndoEntryIDs = []
            }
        } else {
            undoPanel.updateMessage(message)
        }
    }

    // MARK: - chat wiring

    private func setupChat() {
        guard ChatSettings.isOffered else { return }   // everything below stays nil
        let registry = ProviderRegistry.makeDefault(settings: settings.chat)
        chatRegistry = registry
        let availability = Availability(registry: registry)
        chatAvailability = availability

        let ui = ChatBubbleController(
            registry: registry,
            anchorProvider: { [weak self] in self?.petController.petScreenRect },
            settings: settings.chat)
        ui.onThinkingChange = { [weak self] on in
            self?.petController.setChatThinking(on)
        }
        chatUI = ui
        ui.start()

        probeChatAvailability()
        // 5-minute re-probe while chat is enabled (REQ-CHAT-02 cadence).
        chatProbeTimer = Timer.scheduledTimer(
            withTimeInterval: Availability.suggestedRepProbeInterval, repeats: true) { [weak self] _ in
            guard let self, self.settings.chat.enabled else { return }
            self.probeChatAvailability()
            self.chatUI?.refreshBadge()
        }
    }

    private func probeChatAvailability() {
        guard let registry = chatRegistry, let availability = chatAvailability else { return }
        // Only probe when chat is enabled — privacy gate: chat off → zero
        // sockets/subprocesses beyond what the user already allowed.
        guard settings.chat.enabled else {
            registry.updateAvailability([:])
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let snapshot = await availability.refreshAll()
            await MainActor.run {
                registry.updateAvailability(snapshot)
                self.chatUI?.refreshBadge()
            }
        }
    }

    private var localKeyMonitor: Any?
    private var globalMouseMonitor: Any?

    @objc private func systemDidWake() {
        NSLog("shiibby: system woke — modules re-anchor on next tick")
        probeChatAvailability()
        // Engine-side catch-up policy (ran-late vs missed-during-sleep)
        // evaluates immediately on wake instead of waiting for the next
        // 30 s tick. Idempotent per rule per day — safe to call twice.
        scheduleEngine?.tick()
    }

    func applicationWillTerminate(_ notification: Notification) {
        scheduleEngine?.stop()
        undoCountdownTimer?.invalidate()
        chatProbeTimer?.invalidate()
        chatUI?.stop()
        wellness?.stop()
        meetingDetector.stop()
        desktopIcons.stop()
        dockPanel.stop()
        keepAwake.setActive(false)
        petController?.stop()
        arrowTap.stop()
        if let m = globalKeyMonitor { NSEvent.removeMonitor(m) }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m) }
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m) }
    }

    /// Called by PetController when the pet arrives at the menu bar (§9).
    func statusPulse() {
        statusBar.pulse()
    }

    // MARK: - home screen (REQ-PET-04)

    /// Home-screen selection: Built-in Display when multiple displays exist;
    /// the only screen otherwise. Never `NSScreen.main` — it follows the key
    /// window / menu bar and can land on an external display.
    static func homeScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        if screens.count == 1 { return screens[0] }
        // Multiple displays: prefer the built-in one (CoreGraphics ground
        // truth via the screen's CGDirectDisplayID).
        for s in screens {
            if let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               CGDisplayIsBuiltin(num.uint32Value) != 0 {
                return s
            }
        }
        // No builtin flagged (e.g. desktop Mac, all-external): name heuristic,
        // then the first screen.
        return screens.first { $0.localizedName.localizedCaseInsensitiveContains("built-in") }
            ?? screens[0]
    }

    // MARK: - settings window

    /// Settings ▸ Pet: applies and saves only the pet, so unsaved edits on the
    /// other tabs stay unsaved.
    private func pickPet(_ id: String) -> String? {
        guard let store = ruleStore else { return nil }
        var updated = store.settings
        updated.behavior.skinId = id
        var problem: String?
        do { try store.replace(updated) } catch {
            if store.isReadOnly { return error.localizedDescription }
            problem = "Changed, but not saved to disk: \(error.localizedDescription)"
        }
        settings = updated
        petController.applySettings(updated)
        return problem
    }

    func openSettings(tab: SettingsRootView.Tab = .behavior) {
        // A closed window is rebuilt so it never reopens with stale values
        // (e.g. the schedule was paused from the menu bar meanwhile).
        if let win = settingsWindow, win.isVisible || win.isMiniaturized {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        win.title = "shiibby settings"
        win.contentMinSize = NSSize(width: 560, height: 420)
        win.setFrameAutosaveName("shiibbySettings")
        win.isReleasedWhenClosed = false
        win.center()
        let snapshot: Settings = ruleStore.settings
        var pausedBaseline = snapshot.schedulePaused
        let host = NSHostingView(rootView: SettingsRootView(
            settings: snapshot,
            onSave: { [weak self] updated in
            guard let self, let store = self.ruleStore else { return nil }
            // User-owned fields (rules incl. the enable checkboxes, chat,
            // behavior, catch-up, protection list) come from the UI snapshot;
            // engine-mutated state (idempotence marks, and pause unless the
            // user flipped its toggle here) comes from the LIVE store so a
            // stale window can't clobber it. See
            // Settings.mergedForSave.
            let merged = Settings.mergedForSave(updated, engineState: store.settings,
                                                pausedBaseline: pausedBaseline)
            let wasPaused = store.settings.schedulePaused
            var problem: String?
            do { try store.replace(merged) } catch {
                // Newer-version settings: nothing changed, so apply nothing.
                if store.isReadOnly { return error.localizedDescription }
                problem = "Applied, but not saved to disk: \(error.localizedDescription)"
            }
            if merged.schedulePaused != wasPaused {
                self.scheduleEngine?.setPaused(merged.schedulePaused)   // audits the change
            }
            pausedBaseline = updated.schedulePaused
            self.settings = merged
            self.petController.applySettings(merged)
            // REQ-BEH-09: start/stop the desktop-icon AX poll with the toggle so
            // disabling perching also stops reading Finder (no idle AX traffic).
            if merged.behavior.iconPerching { self.desktopIcons.start() } else { self.desktopIcons.stop() }
            // REQ-BEH-12: keep-awake follows the toggle on every save.
            self.keepAwake.setActive(merged.behavior.keepAwakeEnabled)
            self.wellness.setEnabled(merged.behavior.nudgesEnabled)
            self.applyMeetingDetection(merged.behavior)
            self.chatRegistry?.updateSettings(merged.chat)
            self.chatUI?.updateSettings(merged.chat)
            if merged.chat.enabled {
                self.probeChatAvailability()
            } else {
                self.chatUI?.closeChatUI(cancelStream: true)
            }
            return problem
            },
            chatStatusProvider: { [weak self] in
                self?.chatRegistry?.availabilitySnapshot() ?? [:]
            },
            noticesProvider: { [weak self] in self?.currentNotices() ?? [] },
            isReadOnly: ruleStore.isReadOnly,
            meetingProtectionProvider: { [weak self] in self?.meetingDetector.protection ?? .off },
            onPickPet: { [weak self] id in self?.pickPet(id) },
            tab: tab
        ))
        win.contentView = host
        settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
