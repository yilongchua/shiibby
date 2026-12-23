import AppKit

/// The pet's right-click menu (REQ-BEH-07). Rich interaction lives on the pet;
/// the menu bar keeps its fixed four items.
final class PetContextMenu: NSObject {
    static let meetingTitle = "I'm in a meeting"

    var isManualMeeting: () -> Bool = { false }
    var onSetManualMeeting: ((Bool) -> Void)?

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let item = NSMenuItem(title: Self.meetingTitle, action: #selector(toggleMeeting), keyEquivalent: "")
        item.target = self
        item.state = isManualMeeting() ? .on : .off
        menu.addItem(item)
        return menu
    }

    @objc private func toggleMeeting() {
        onSetManualMeeting?(!isManualMeeting())
    }
}
