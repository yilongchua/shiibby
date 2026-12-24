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

    /// Replace whatever is showing (or queued) with this bubble right away.
    /// Used for double-click so every double-click gives a fresh line.
    func showReplacing(_ text: String, duration: CGFloat = 6) {
        queue.removeAll()
        dismissTimer?.invalidate(); dismissTimer = nil
        panel?.orderOut(nil); panel = nil; current = nil
        show(text, duration: duration)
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

        place(panel, near: anchor)
        return panel
    }

    /// Centered just above the pet's outline, clamped to the screen; flips
    /// below it when there is no room above.
    private func place(_ panel: NSPanel, near anchor: NSRect) {
        let width = panel.frame.width, height = panel.frame.height
        let gap: CGFloat = 4
        var origin = NSPoint(x: anchor.midX - width / 2, y: anchor.maxY + gap)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }) {
            origin.x = min(max(origin.x, screen.visibleFrame.minX + 8),
                           screen.visibleFrame.maxX - width - 8)
            if origin.y + height > screen.visibleFrame.maxY - 8 {
                origin.y = anchor.minY - height - gap   // flip below the pet
            }
        }
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    /// Called every tick: the open bubble rides along with the pet.
    func followAnchor() {
        guard let panel, let anchor = anchorProvider() else { return }
        place(panel, near: anchor)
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
    /// Double-click lines (REQ-BEH-06): tech/work jokes, wake-up, break, keep-going and music.
    static let jokes: [String] = [
        // Tech & work jokes
        "You know you've been petting too much when the cursor gets fuzzy.",
        "It works on my machine. And my machine is a very good boy.",
        "There are 10 kinds of people: those who get binary, and those who are petting me.",
        "I'd tell you a UDP joke, but you might not get it.",
        "Why was the laptop cold? It left its Windows open. 🪟",
        "Meetings are just emails that learned to bark.",
        "Debugging: being the detective in a crime movie where you're also the culprit.",
        "I put the 'pro' in procrastinating. Also in 'pro-treats'.",
        "Ctrl+Z can't undo a nap. Trust me, I've tried.",
        "My code has no bugs. Only surprise features. 🐛",
        // Wake up / start the day
        "Rise and shine! Today's agenda: be awesome. ☀️",
        "Good morning! The day is a fresh bowl of kibble. 🥣",
        "Wake up, hero. The inbox won't conquer itself.",
        "New day, new tail wags. Let's go!",
        "Coffee first, then conquer. ☕",
        "Up and at 'em! Even the sun showed up on time.",
        "Today is a good day to have a good day. 🌤️",
        "Eyes open, tail up. First task: the easy one.",
        // Exercise & get moving
        "Time for a walk! Fresh air beats another tab. 🚶",
        "Go F45! Today's workout: 45 minutes of not sitting. 💪",
        "Barry's class tonight? Red room, loud music, zero regrets. 🔥",
        "Ten squats. Right now. I'll count. 🏋️",
        "Desk push-ups: 10 reps, then back to being a legend.",
        "Lunch break = walk break! Do a lap around the block. Your step count is looking shy 👟🌤️🚶‍♂️",
        "Gym bag by the door = future you says thanks.",
        "Burpees build character. Also appetite. Do five. 😅",
        "Take the stairs. Your legs have been waiting all day.",
        "A 10-minute walk is basically a productivity hack. 🌳",
        "Hustle for the muscle! Or at least stand up and stretch.",
        "Plank for 30 seconds. I'll judge silently. 🧘",
        "Cardio, then Slack. Not the other way round.",
        "Sweat now, snack later. That's the deal. 🥵",
        "Let's get those steps in. The sun's out, mostly. ☀️",
        // Take a break
        "Break time! Your chair is not a long-term relationship. 🪑",
        "Stand up, stretch, sip some water. I'll guard your desk.",
        "Blink slowly. Look far away. Your eyes will thank you. 👀",
        "A 5-minute walk beats 30 minutes of staring. Walkies?",
        "Hydrate or diedrate. 💧",
        "You've earned a snack. I've earned two.",
        "Even laptops sleep sometimes. Go outside!",
        "Roll those shoulders. Crunchy? Yeah, that's the screen talking.",
        "Quick break: breathe in for 4, out for 6. 🌿",
        "Rest is productive. I've been doing it for years. 💤",
        // Keep it going
        "You've got this. I believe in you. Also in treats. 🦴",
        "One more task. Then a treat. Deal?",
        "Progress, not perfection. Wag on!",
        "Small steps still get you across the room. Keep trotting.",
        "Look at you, doing the thing! Proud of you. 🐾",
        "Don't stop now. The fetch is almost back in your hand.",
        "Stuck? Take a lap, come back, it'll make sense.",
        "Tiny wins count. Wag for each one. 🎉",
        // Turn up the music
        "Turn up the music! Desk dance in 3... 2... 1... 🎶",
        "This task needs a soundtrack. Press play! 🎧",
        "Headphones on, world off. Let's groove.",
        "Music makes work go zoom. Volume: slightly too loud.",
        "I can't hear you over this imaginary bass drop. 🔊",
        "Put on your favourite song. Yes, that one. Now.",
        "Every good sprint has a playlist. What's yours?",
    ]

    private static var jokeBag: [String] = []
    private static var lastJoke: String?

    /// A shuffled bag: every line shows once before any repeats, and the
    /// first line of a new round is never the one just shown.
    static func nextJoke() -> String {
        if jokeBag.isEmpty {
            jokeBag = jokes.shuffled()
            if jokeBag.count > 1, jokeBag.last == lastJoke { jokeBag.swapAt(0, jokeBag.count - 1) }
        }
        let pick = jokeBag.removeLast()
        lastJoke = pick
        return pick
    }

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
