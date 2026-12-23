import AppKit

/// Speech bubbles (wireframes §7): dark rounded panels above the pet,
/// ignore-mouse, queued (one at a time), auto-dismiss after `duration`.
/// Suppression flags gate showing (drag, meeting, focus-hidden, visible-text).
final class BubbleManager {
    struct Bubble {
        let text: String
        let duration: CGFloat
        let style: Style

        enum Style { case normal, nudge, alert }
    }

    private var panel: BubblePanel?
    private var queue: [Bubble] = []
    private var dismissTimer: Timer?
    private var current: Bubble?

    /// Suppression flags — any true blocks showing (queued bubbles wait).
    var suppressDragging = false
    var suppressMeeting = false
    var suppressFocusHidden = false

    private var anchorProvider: (() -> NSRect?) = { nil }   // pet screen rect
    private var suppressed: Bool {
        suppressDragging || suppressMeeting || suppressFocusHidden
    }

    func setAnchorProvider(_ provider: @escaping () -> NSRect?) {
        anchorProvider = provider
    }

    var isShowing: Bool { current != nil }

    func show(_ text: String, duration: CGFloat = 6, style: Bubble.Style = .normal) {
        queue.append(Bubble(text: text, duration: duration, style: style))
        pump()
    }

    func clearQueue() {
        queue.removeAll()
    }

    /// Called when suppression lifts so queued bubbles can appear.
    func pumpIfCleared() {
        pump()
    }

    private func pump() {
        guard current == nil, !suppressed, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        guard present(next) else {
            queue.insert(next, at: 0)   // no anchor yet (pet hidden) — retry later
            return
        }
    }

    /// Returns false when there is no anchor (pet hidden) — the caller
    /// re-queues so the bubble isn't silently dropped.
    @discardableResult
    private func present(_ bubble: Bubble) -> Bool {
        guard let anchor = anchorProvider() else { return false }
        current = bubble
        let panel = makePanel(text: bubble.text, above: anchor)
        self.panel = panel
        panel.orderFrontRegardless()

        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: bubble.duration, repeats: false) { [weak self] _ in
            self?.dismiss()
        }
        return true
    }

    /// Build a bubble sized to its text and placed above `anchor`.
    private func makePanel(text: String, above anchor: NSRect) -> BubblePanel {
        let panel = BubblePanel.makeBubblePanel()
        let width: CGFloat = 260
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)

        // Measure for sizing.
        let attr = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor.white,
        ])
        let bounding = attr.boundingRect(with: NSSize(width: width - 28, height: 200),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading])
        let height = max(34, bounding.height + 20)

        panel.setContentSize(NSSize(width: width, height: height))

        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.92).cgColor
        content.layer?.cornerRadius = 12
        content.layer?.masksToBounds = true

        let label = NSTextField()
        label.attributedStringValue = attr
        label.frame = NSRect(x: 14, y: 10, width: width - 28, height: bounding.height + 4)
        label.isBezeled = false
        label.isBordered = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        label.maximumNumberOfLines = 0
        label.usesSingleLineMode = false
        label.cell?.wraps = true
        label.cell?.isScrollable = false
        label.lineBreakMode = .byWordWrapping
        content.addSubview(label)

        panel.contentView = content

        // Position: centered above the pet, clamped to the screen.
        var origin = NSPoint(x: anchor.midX - width / 2, y: anchor.maxY + 10)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }) {
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 8),
                           screen.visibleFrame.maxX - width - 8)
            if origin.y + height > screen.visibleFrame.maxY - 8 {
                origin.y = anchor.minY - height - 10   // flip below the pet
            }
        }
        panel.setFrameOrigin(origin)
        return panel
    }

    // MARK: urgent messages

    private var urgentPanel: BubblePanel?
    private var urgentTimer: Timer?

    /// Shown at once, whatever the suppression flags say, and separately from
    /// the queue. The pet hides while the user types, so without a visible pet
    /// this falls back to the bottom centre of the screen.
    func showUrgent(_ text: String, duration: TimeInterval) {
        dismissUrgent()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        // Kept clear of the undo bar, which sits 24 pt above the bottom.
        let fallback = NSRect(x: area.midX, y: area.minY + 84, width: 0, height: 0)
        let panel = makePanel(text: text, above: anchorProvider() ?? fallback)
        panel.orderFrontRegardless()
        urgentPanel = panel
        urgentTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            self?.dismissUrgent()
        }
    }

    func dismissUrgent() {
        urgentTimer?.invalidate()
        urgentTimer = nil
        urgentPanel?.orderOut(nil)
        urgentPanel = nil
    }

    func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        panel?.orderOut(nil)
        panel = nil
        current = nil
        pump()
    }
}

/// Offline joke/nudge pools (REQ-BEH-06: no network for jokes).
enum BubbleText {
    static let jokes: [String] = [
        "Why did the dog sit in the shade? He didn't want to be a hot dog! 🌭",
        "I chased my tail for 20 minutes. We're still not friends. 🐕",
        "You know you've been petting too much when the cursor gets fuzzy.",
        "Woof. (That was a professional-grade bark.)",
        "I learned to type with paws. Productivity: up. Keyboards: destroyed.",
        "If lost, return to desk. Will sit for snacks.",
        "I'm not lazy, I'm in power-save mode. 💤",
        "Even my dreams have a fetch quest.",
    ]

    static let nudges: [String] = [
        "Hey — shoulders down, jaw unclenched. Take a breath? 🌿",
        "Water break! Your kidneys miss you.",
        "20-20-20: look at something 20 feet away for 20 seconds. 👀",
        "Stretch your neck side to side. Trust me, future-you says thanks.",
        "You've been at it a while. Stand up, wiggle, sit back down.",
    ]

    static let meetingStart: [String] = [
        "Meeting detected — heading to the menu bar. 🐕💨",
        "Call time! See you on the other side. 👋",
    ]

    static let meetingEnd: [String] = [
        "Meeting's over! Back to my desk. 🎉",
        "All done calling — dropping back in. 🐾",
    ]

    static func random<T>(_ pool: [T]) -> T {
        pool.randomElement() ?? pool[0]
    }
}
