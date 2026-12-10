import AppKit

/// Chat bubble controller (wireframes §10): 💬 badge near the pet's head →
/// input bubble → streaming response. All provider traffic goes through
/// ProviderRegistry.send(); this class never knows which provider answered.
///
/// UI rules:
///  - badge only when chat is enabled AND the active provider is not known
///    unavailable (unknown = optimistic, shown);
///  - badge hides while the pet is hidden / in a meeting (anchor nil);
///  - Enter sends, Esc closes or cancels the in-flight stream;
///  - click-away closes (global + local monitors while open);
///  - .thinking → pet plays the thinking pose (onThinkingChange) + "…" cursor.
final class ChatBubbleController {

    // MARK: pure gating (unit-tested)

    /// Badge visibility gate: enabled + not known-unavailable.
    static func shouldShowBadge(enabled: Bool, activeAvailable: Bool?) -> Bool {
        enabled && activeAvailable != false
    }

    // MARK: state

    private let registry: ProviderRegistry
    private var anchorProvider: () -> NSRect?

    private(set) var badgeVisible = false
    private(set) var inputOpen = false
    private(set) var streaming = false

    private var badgePanel: NSPanel?
    private var chatPanel: NSPanel?
    private var inputField: NSTextField?
    private var responseTextView: NSTextView?
    private var responseLabel: String = ""

    private var streamTask: Task<Void, Never>?
    private var positionTimer: Timer?
    private var clickAwayGlobal: Any?
    private var clickAwayLocal: Any?
    private var escMonitor: Any?

    /// Fired when the pet should switch to / out of the thinking pose.
    var onThinkingChange: ((Bool) -> Void)?
    /// Fired when a turn completes or fails (bubble stays until dismissed).
    var onTurnEnded: ((Bool /*success*/) -> Void)?

    private var currentSettings: ChatSettings

    init(registry: ProviderRegistry,
         anchorProvider: @escaping () -> NSRect?,
         settings: ChatSettings) {
        self.registry = registry
        self.anchorProvider = anchorProvider
        self.currentSettings = settings
    }

    deinit {
        removeMonitors()
        badgePanel?.orderOut(nil)
        chatPanel?.orderOut(nil)
    }

    // MARK: settings / availability updates

    /// Push new chat settings (settings ▸ Chat save). Re-evaluates the badge.
    func updateSettings(_ settings: ChatSettings) {
        currentSettings = settings
        refreshBadge()
        if !settings.enabled {
            closeChatUI(cancelStream: true)
        }
    }

    /// Re-evaluate badge visibility (availability snapshot changed, pet
    /// visibility changed, settings changed). Cheap; safe to call on a timer.
    func refreshBadge() {
        let available = registry.availability(for: currentSettings.activeProviderId)
        let show = ChatBubbleController.shouldShowBadge(
            enabled: currentSettings.enabled, activeAvailable: available)
        let anchored = anchorProvider() != nil
        if show && anchored {
            showBadge()
        } else {
            hideBadge()
            if inputOpen || streaming {
                closeChatUI(cancelStream: true)
            }
        }
    }

    /// Start the low-frequency badge reposition/revalidation timer (2 Hz).
    func start() {
        positionTimer?.invalidate()
        positionTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.badgeVisible { self.positionBadge() }
            self.refreshBadgeAnchor()
        }
        refreshBadge()
    }

    func stop() {
        positionTimer?.invalidate()
        positionTimer = nil
        closeChatUI(cancelStream: true)
        hideBadge()
    }

    private func refreshBadgeAnchor() {
        // Badge follows the pet; hide when the pet is hidden or gone.
        if badgeVisible && anchorProvider() == nil {
            hideBadge()
        } else if badgeVisible {
            positionBadge()
        }
    }

    // MARK: badge

    private func showBadge() {
        guard badgePanel == nil else { positionBadge(); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 30, height: 30),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isOpaque = false
        panel.ignoresMouseEvents = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.85).cgColor
        content.layer?.cornerRadius = 15
        content.layer?.masksToBounds = true

        let label = NSTextField(labelWithString: "💬")
        label.font = NSFont.systemFont(ofSize: 15)
        label.frame = NSRect(x: 0, y: 4, width: 30, height: 22)
        label.alignment = .center
        content.addSubview(label)

        // Click → open input.
        let click = NSClickGestureRecognizer(target: self, action: #selector(badgeClicked))
        content.addGestureRecognizer(click)

        panel.contentView = content
        badgePanel = panel
        badgeVisible = true
        positionBadge()
        panel.orderFrontRegardless()
        panel.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.4
            panel.animator().alphaValue = 1
        }
    }

    private func hideBadge() {
        badgePanel?.orderOut(nil)
        badgePanel = nil
        badgeVisible = false
    }

    @objc private func badgeClicked() {
        openInput()
    }

    private func positionBadge() {
        guard let panel = badgePanel, let anchor = anchorProvider() else { return }
        // Near the pet's head: top-right of the pet panel.
        var origin = NSPoint(x: anchor.maxX - 14, y: anchor.maxY - 6)
        if let screen = screenContaining(anchor) {
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 4),
                           screen.visibleFrame.maxX - 34)
            origin.y = min(origin.y, screen.visibleFrame.maxY - 34)
        }
        panel.setFrameOrigin(origin)
    }

    // MARK: input bubble

    private func openInput() {
        guard !inputOpen else { return }
        let panel = makeChatPanel(width: 320, height: 46)
        chatPanel = panel
        hideBadge()
        inputOpen = true

        let content = panel.contentView!

        let field = NSTextField(frame: NSRect(x: 14, y: 9, width: 264, height: 28))
        field.placeholderString = "ask shiibby…"
        field.font = NSFont.systemFont(ofSize: 13)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = .white
        content.addSubview(field)
        inputField = field

        let send = NSButton(frame: NSRect(x: 284, y: 8, width: 30, height: 30))
        send.title = "➤"
        send.bezelStyle = .texturedRounded
        send.target = self
        send.action = #selector(sendClicked)
        content.addSubview(send)

        chatPanel = panel
        positionChatPanel(panel)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(field)
        installMonitors()
    }

    // MARK: streaming response

    @objc private func sendClicked() {
        submit()
    }

    private func submit() {
        guard let field = inputField else { return }
        let message = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !streaming else { return }

        // Swap input → response view.
        inputOpen = false
        streaming = true
        responseLabel = ""
        chatPanel?.setContentSize(NSSize(width: 340, height: 60))
        rebuildChatContent(forResponse: true)
        if let panel = chatPanel {
            positionChatPanel(panel)
        }
        onThinkingChange?(true)

        let request = ChatRequest(message: message)
        streamTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.registry.send(request)
            for await event in stream {
                guard !Task.isCancelled else { break }
                await MainActor.run { self.handle(event) }
            }
        }
    }

    private func handle(_ event: ChatEvent) {
        switch event {
        case .thinking:
            setResponseText(responseLabel.isEmpty ? "…" : responseLabel, cursor: true)
        case .chunk(let text):
            responseLabel += text
            setResponseText(responseLabel, cursor: true)
        case .done:
            streaming = false
            setResponseText(responseLabel.isEmpty ? "(empty reply)" : responseLabel, cursor: false)
            onThinkingChange?(false)
            onTurnEnded?(true)
            scheduleAutoClose(after: 6)
        case .error(let message):
            streaming = false
            setResponseText("⚠️ \(message)", cursor: false)
            onThinkingChange?(false)
            onTurnEnded?(false)
            scheduleAutoClose(after: 4)
        }
    }

    private func scheduleAutoClose(after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.streaming == false else { return }
            self.closeChatUI(cancelStream: false)
        }
    }

    private func rebuildChatContent(forResponse: Bool) {
        guard let panel = chatPanel, let old = panel.contentView else { return }
        let size = panel.frame.size
        old.removeFromSuperview()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.94).cgColor
        content.layer?.cornerRadius = 12
        content.layer?.masksToBounds = true

        if forResponse {
            let scroll = NSScrollView(frame: NSRect(x: 10, y: 8, width: size.width - 20,
                                                    height: size.height - 16))
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            let tv = NSTextView(frame: scroll.bounds)
            tv.isEditable = false
            tv.drawsBackground = false
            tv.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            tv.textColor = .white
            tv.textContainerInset = NSSize(width: 4, height: 4)
            tv.isVerticallyResizable = true
            tv.autoresizingMask = [.width]
            scroll.documentView = tv
            content.addSubview(scroll)
            responseTextView = tv
            panel.contentView = content
            setResponseText(responseLabel.isEmpty ? "…" : responseLabel, cursor: true)
        } else {
            panel.contentView = content
        }
    }

    private func setResponseText(_ text: String, cursor: Bool) {
        responseTextView?.string = cursor ? text + " ▍" : text
        // Grow the panel with content (cap ~200 pt).
        if let panel = chatPanel, let tv = responseTextView,
           let container = tv.textContainer {
            let h = min(200, max(60, tv.layoutManager?.usedRect(for: container).height ?? 60) + 24)
            if abs(panel.frame.height - h) > 4 {
                var frame = panel.frame
                frame.size.height = h
                frame.origin.y -= (h - panel.frame.height)
                panel.setFrame(frame, display: true, animate: false)
                positionChatPanel(panel)
            }
        }
    }

    // MARK: close / cancel

    /// Close the chat UI. cancelStream=true also cancels an in-flight turn
    /// (Esc / click-away / chat disabled).
    func closeChatUI(cancelStream: Bool) {
        if cancelStream {
            streamTask?.cancel()
            streamTask = nil
            registry.cancel()
            if streaming {
                onThinkingChange?(false)
            }
        }
        streaming = false
        inputOpen = false
        responseTextView = nil
        inputField = nil
        chatPanel?.orderOut(nil)
        chatPanel = nil
        removeMonitors()
        refreshBadge()
    }

    // MARK: monitors (Enter / Esc / click-away)

    private func installMonitors() {
        removeMonitors()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.inputOpen || self.streaming else { return event }
            switch event.keyCode {
            case 53: // Esc
                if self.streaming {
                    self.closeChatUI(cancelStream: true)
                } else {
                    self.closeChatUI(cancelStream: false)
                }
                return nil
            case 36, 76: // Return / Enter
                if self.inputOpen {
                    self.submit()
                    return nil
                }
                return event
            default:
                return event
            }
        }
        clickAwayGlobal = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closeChatUI(cancelStream: self?.streaming ?? false)
        }
        clickAwayLocal = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            // Clicks inside the chat panel are handled by the field/button.
            if let panel = self.chatPanel, panel.frame.contains(NSEvent.mouseLocation) {
                return event
            }
            self.closeChatUI(cancelStream: self.streaming)
            return nil
        }
    }

    private func removeMonitors() {
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
        if let m = clickAwayGlobal { NSEvent.removeMonitor(m); clickAwayGlobal = nil }
        if let m = clickAwayLocal { NSEvent.removeMonitor(m); clickAwayLocal = nil }
    }

    // MARK: panel helpers

    private func makeChatPanel(width: CGFloat, height: CGFloat) -> NSPanel {
        let panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                 styleMask: [.borderless],
                                 backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = PanelLevels.overlay
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isOpaque = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.94).cgColor
        content.layer?.cornerRadius = 12
        content.layer?.masksToBounds = true
        panel.contentView = content
        return panel
    }

    private func positionChatPanel(_ panel: NSPanel) {
        guard let anchor = anchorProvider() else {
            // No pet anchor (hidden mid-chat): park center-screen.
            if let screen = NSScreen.main {
                panel.setFrameOrigin(NSPoint(x: screen.frame.midX - panel.frame.width / 2,
                                             y: screen.frame.midY))
            }
            return
        }
        var origin = NSPoint(x: anchor.midX - panel.frame.width / 2, y: anchor.maxY + 10)
        if let screen = screenContaining(anchor) {
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 8),
                           screen.visibleFrame.maxX - panel.frame.width - 8)
            if origin.y + panel.frame.height > screen.visibleFrame.maxY - 8 {
                origin.y = anchor.minY - panel.frame.height - 10
            }
        }
        panel.setFrameOrigin(origin)
    }

    private func screenContaining(_ rect: NSRect) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) }
            ?? NSScreen.main
    }
}

/// Borderless panel that can still become key (for the text field).
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
