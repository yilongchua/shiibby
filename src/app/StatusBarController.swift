import AppKit

/// Menu-bar presence (REQ-SYS-01): shiba-head template icon, exactly four
/// top-level items — Focus session ▸ / Settings… / Hide / Quit.
/// Also owns the status-item pulse animation used by the menu-bar choreography.
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    /// Live x of the status button in screen coords (for the exit animation
    /// target — read live because the item moves as other items appear).
    var statusItemScreenX: CGFloat? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        let frameInWindow = button.convert(button.bounds, to: nil)
        let inScreen = window.convertToScreen(frameInWindow)
        return inScreen.midX
    }

    // Callbacks wired by AppDelegate.
    var onSettings: (() -> Void)?
    var onHideToggle: (() -> Void)?       // Hide ↔ Show depending on state
    var onQuit: (() -> Void)?
    var onScheduleTogglePause: (() -> Void)?
    var onScheduleOpenSettings: (() -> Void)?
    /// Provided by AppDelegate: upcoming fire times for the Focus submenu.
    var upcomingProvider: (() -> [(label: String, when: Date)]) = { [] }
    var isPausedProvider: (() -> Bool) = { false }
    /// A manual meeting hides the pet and its menu, so it can be ended here too
    /// (inside the submenu: the top level stays at four items).
    var isManualMeetingProvider: (() -> Bool) = { false }
    var onEndManualMeeting: (() -> Void)?
    /// Hide/Show label + action state.
    var isPetHiddenProvider: (() -> Bool) = { false }

    private var pulseTimer: Timer?
    private var pulseStart: CFTimeInterval = 0

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            // Shiba-head template glyph (assets/icons, scripts/make-icons.py);
            // falls back to the SF Symbol if the resource is missing.
            let image = Self.menuBarGlyph()
                ?? NSImage(systemSymbolName: "dog.fill", accessibilityDescription: "shiibby")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "shiibby"
        }

        menu.delegate = self
        statusItem.menu = menu
    }

    /// 18 pt template image built from MenuBarIcon.png (1x) + @2x.
    private static func menuBarGlyph() -> NSImage? {
        guard let url1 = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
              let img = NSImage(contentsOf: url1) else { return nil }
        if let url2 = Bundle.main.url(forResource: "MenuBarIcon@2x", withExtension: "png"),
           let rep2 = NSImageRep(contentsOf: url2) {
            rep2.size = NSSize(width: 18, height: 18)
            img.addRepresentation(rep2)
        }
        img.size = NSSize(width: 18, height: 18)
        img.accessibilityDescription = "shiibby"
        return img
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // 1. Focus session ▸
        let focusItem = NSMenuItem(title: "Focus session", action: nil, keyEquivalent: "")
        let focusSubmenu = NSMenu()
        let upcoming = upcomingProvider()
        if upcoming.isEmpty {
            let none = NSMenuItem(title: "No upcoming rules", action: nil, keyEquivalent: "")
            none.isEnabled = false
            focusSubmenu.addItem(none)
        } else {
            for entry in upcoming.prefix(5) {
                let item = NSMenuItem(title: entry.label, action: nil, keyEquivalent: "")
                item.isEnabled = false
                focusSubmenu.addItem(item)
            }
        }
        focusSubmenu.addItem(.separator())
        let paused = isPausedProvider()
        let pauseItem = NSMenuItem(
            title: paused ? "Resume schedule" : "Pause schedule",
            action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        focusSubmenu.addItem(pauseItem)
        if isManualMeetingProvider() {
            let endMeeting = NSMenuItem(title: "End meeting", action: #selector(endManualMeeting), keyEquivalent: "")
            endMeeting.target = self
            focusSubmenu.addItem(endMeeting)
        }
        let schedSettings = NSMenuItem(title: "Schedule settings…", action: #selector(openScheduleSettings), keyEquivalent: "")
        schedSettings.target = self
        focusSubmenu.addItem(schedSettings)
        focusItem.submenu = focusSubmenu
        menu.addItem(focusItem)

        // 2. Settings…
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        // 3. Hide / Show (toggle).
        let hidden = isPetHiddenProvider()
        let hideItem = NSMenuItem(
            title: hidden ? "Show shiibby" : "Hide shiibby",
            action: #selector(hideToggle), keyEquivalent: "h")
        hideItem.target = self
        menu.addItem(hideItem)

        // 4. Quit.
        let quitItem = NSMenuItem(title: "Quit shiibby", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func togglePause() { onScheduleTogglePause?() }
    @objc private func endManualMeeting() { onEndManualMeeting?() }
    @objc private func openScheduleSettings() { onScheduleOpenSettings?() }
    @objc private func openSettings() { onSettings?() }
    @objc private func hideToggle() { onHideToggle?() }
    @objc private func quit() { onQuit?() }

    // MARK: pulse (§9: ~0.25 s scale bounce on the status item)

    private var baseImage: NSImage?

    func pulse() {
        guard let button = statusItem.button else { return }
        if baseImage == nil { baseImage = button.image }
        pulseStart = CACurrentMediaTime()
        pulseTimer?.invalidate()
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let elapsed = CGFloat(CACurrentMediaTime() - self.pulseStart)
            if elapsed > ExitAnimation.pulseDuration {
                t.invalidate()
                self.pulseTimer = nil
                button.image = self.baseImage   // restore natural icon
                return
            }
            let scale = ExitAnimation.pulseScale(elapsed: elapsed)
            guard let base = self.baseImage else { return }
            let baseSize = base.size
            let scaled = NSSize(width: baseSize.width * scale, height: baseSize.height * scale)
            let pulsed = NSImage(size: scaled, flipped: false) { rect in
                base.draw(in: NSRect(
                    x: (rect.width - baseSize.width) / 2,
                    y: (rect.height - baseSize.height) / 2,
                    width: baseSize.width, height: baseSize.height))
                return true
            }
            pulsed.isTemplate = true
            button.image = pulsed
        }
    }
}
