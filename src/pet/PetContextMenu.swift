import AppKit

/// The pet's right-click menu (REQ-BEH-07). Rich interaction lives on the pet;
/// the menu bar stays short.
final class PetContextMenu: NSObject {
    static let meetingTitle = "I'm in a meeting"

    var isManualMeeting: () -> Bool = { false }
    var onSetManualMeeting: ((Bool) -> Void)?

    /// REQ-BEH-13: what the current pet has pictures for.
    var activities: () -> [Activity] = { [] }
    var onActivity: ((Activity) -> Void)?

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let available = activities()
        for (index, activity) in available.enumerated() {
            let entry = NSMenuItem(title: activity.title, action: #selector(startActivity), keyEquivalent: "")
            entry.target = self
            entry.representedObject = activity.rawValue
            menu.insertItem(entry, at: index)
        }
        if !available.isEmpty { menu.addItem(.separator()) }
        let item = NSMenuItem(title: Self.meetingTitle, action: #selector(toggleMeeting), keyEquivalent: "")
        item.target = self
        item.state = isManualMeeting() ? .on : .off
        menu.addItem(item)
        return menu
    }

    @objc private func startActivity(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let activity = Activity(rawValue: raw) else { return }
        onActivity?(activity)
    }

    @objc private func toggleMeeting() {
        onSetManualMeeting?(!isManualMeeting())
    }
}
