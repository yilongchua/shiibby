import AppKit
import Foundation

// MARK: - Undo entry

/// One closed target that can be relaunched within the undo window.
struct UndoEntry {
    let id: UUID
    let bundleId: String
    let displayName: String
    let closedAt: Date
    let relaunch: () -> Void
}

// MARK: - Undo bar logic (testable; no AppKit objects)

/// The 60-second undo window after any close executes (REQ-SCH-09, rail 6).
/// Undo relaunches exactly the apps this action closed, in order, and is
/// consumed after use. If the app was already re-opened manually, relaunch
/// is a no-op that logs `already-running` (the engine's relaunch closure
/// audits the outcome). Countdown/expiry logic lives here; the AppKit panel
/// (bottom of this file) is a thin wrapper built lazily — tests never
/// instantiate AppKit objects.
final class UndoBar {
    static let windowSeconds: TimeInterval = 60

    private(set) var entries: [UndoEntry] = []
    private let nowProvider: () -> Date

    /// Called when a new undo window opens (app layer shows/refreshes the
    /// floating panel). Not set in tests — logic stays AppKit-free.
    var onOffer: ((UndoEntry) -> Void)?


    init(nowProvider: @escaping () -> Date = { Date() }) {
        self.nowProvider = nowProvider
    }

    /// Offer the targets of a just-executed close action. Expired entries
    /// are pruned first.
    @discardableResult
    func offer(bundleId: String, displayName: String, relaunch: @escaping () -> Void) -> UndoEntry {
        pruneExpired()
        let entry = UndoEntry(id: UUID(), bundleId: bundleId, displayName: displayName,
                              closedAt: nowProvider(), relaunch: relaunch)
        entries.append(entry)
        onOffer?(entry)
        return entry
    }

    /// Entries still inside the 60 s window (oldest first).
    func activeEntries(now: Date? = nil) -> [UndoEntry] {
        let reference = now ?? nowProvider()
        let cutoff = reference.addingTimeInterval(-Self.windowSeconds)
        return entries.filter { $0.closedAt > cutoff }
    }

    var hasActiveUndo: Bool { !activeEntries().isEmpty }

    /// Seconds left before the oldest active entry expires (nil when none).
    func remainingSeconds(now: Date? = nil) -> Int? {
        guard let oldest = activeEntries(now: now).first else { return nil }
        let expiresAt = oldest.closedAt.addingTimeInterval(Self.windowSeconds)
        let remaining = expiresAt.timeIntervalSince(now ?? nowProvider())
        return max(0, Int(remaining.rounded(.up)))
    }

    /// Relaunch one entry and consume it. Returns false when the entry is
    /// unknown or already expired.
    @discardableResult
    func undo(entryId: UUID, now: Date? = nil) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entryId }) else { return false }
        let entry = entries[index]
        let reference = now ?? nowProvider()
        guard reference.timeIntervalSince(entry.closedAt) < Self.windowSeconds else {
            entries.remove(at: index)   // expired: consume without relaunching
            return false
        }
        entries.remove(at: index)
        entry.relaunch()
        return true
    }

    /// Relaunch every active entry in order (oldest action first) and
    /// consume the window. Returns what was relaunched.
    @discardableResult
    func undoAll(now: Date? = nil) -> [UndoEntry] {
        let active = activeEntries(now: now)
        let activeIDs = Set(active.map { $0.id })
        entries.removeAll { activeIDs.contains($0.id) }
        for entry in active {
            entry.relaunch()
        }
        return active
    }

    /// Drop entries whose window has passed (the action stays logged).
    func pruneExpired(now: Date? = nil) {
        let cutoff = (now ?? nowProvider()).addingTimeInterval(-Self.windowSeconds)
        entries.removeAll { $0.closedAt <= cutoff }
    }

    /// Dismiss without relaunching (user clicked the × / window closed).
    func dismissAll() {
        entries.removeAll()
    }
}

// MARK: - Undo bar panel (thin AppKit wrapper — built lazily, never in tests)

/// Minimal floating panel: "✅ Closed X — ↩ undo (0:58)". Created on first
/// `show(...)`; the app layer owns the lifecycle and refreshes the countdown
/// text. All countdown/relaunch logic lives in `UndoBar` above.
final class UndoBarPanel {
    private var panel: NSPanel?
    private let messageLabel = NSTextField(labelWithString: "")
    private let undoButton = NSButton()
    private var undoAction: (() -> Void)?

    func show(message: String, onUndo: @escaping () -> Void) {
        buildIfNeeded()
        messageLabel.stringValue = message
        undoAction = onUndo
        undoButton.title = "↩ Undo"
        guard let panel = panel else { return }
        position(panel)
        panel.orderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
        undoAction = nil
    }

    /// Update only the message text (countdown tick) — no repositioning,
    /// no re-fronting.
    func updateMessage(_ message: String) {
        messageLabel.stringValue = message
    }

    private func buildIfNeeded() {
        guard panel == nil else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 56),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = PanelLevels.overlay
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = NSColor.windowBackgroundColor

        messageLabel.font = NSFont.systemFont(ofSize: 13)
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        undoButton.bezelStyle = .rounded
        undoButton.translatesAutoresizingMaskIntoConstraints = false
        undoButton.target = self
        undoButton.action = #selector(undoTapped)

        let stack = NSStackView(views: [messageLabel, undoButton])
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        guard let content = panel.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        self.panel = panel
    }

    @objc private func undoTapped() {
        let action = undoAction
        hide()
        action?()
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrame(NSRect(x: visible.midX - size.width / 2,
                              y: visible.minY + 24,
                              width: size.width, height: size.height), display: true)
    }
}