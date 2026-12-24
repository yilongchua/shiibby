import AppKit
import SwiftUI

/// Settings ▸ Pet (REQ-PET-03): pick the pet from moving previews.
struct PetTab: View {
    let selectedId: String
    let isReadOnly: Bool
    let error: String?
    let onPick: (String) -> Void
    private let skins = PetSkin.all

    /// The pet on the desktop, which differs from the saved one if that is missing.
    private var shownId: String { PetSkin.skin(id: selectedId).id }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose your pet").font(.headline)
            Text("Click one to switch. It changes on your desktop straight away.")
                .font(.callout).foregroundColor(.secondary)
            if shownId != selectedId, !PetSkin.retiredIds.contains(selectedId) {
                Text("The pet you chose isn't in this copy of shiibby, so \(PetSkin.skin(id: selectedId).name) is shown instead.")
                    .font(.callout).foregroundColor(.orange)
            }
            if let error { Text(error).font(.caption).foregroundColor(.red) }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(skins, id: \.id) { card($0) }
                }
                .padding(2)
            }
        }
        .padding(8)
        .disabled(isReadOnly)
    }

    private func card(_ skin: PetSkin) -> some View {
        let isSelected = skin.id == shownId
        return Button { onPick(skin.id) } label: {
            VStack(spacing: 2) {
                TimelineView(.periodic(from: .now, by: 1.0 / 12)) { context in
                    PetPreview(skin: skin, time: context.date.timeIntervalSinceReferenceDate)
                }
                .frame(width: 154, height: 126)
                HStack(spacing: 4) {
                    if isSelected { Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor) }
                    Text(skin.name)
                }
                .font(.callout)
                .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(skin.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One standing pet, drawn exactly as on the desktop.
private struct PetPreview: NSViewRepresentable {
    let skin: PetSkin
    let time: TimeInterval

    final class Canvas: NSView {
        var pose = PetPose() { didSet { if pose != oldValue { needsDisplay = true } } }
        override func draw(_ dirtyRect: NSRect) { PetSprite.draw(pose: pose, in: bounds.offsetBy(dx: 0, dy: -11)) }   // centred in the card
        override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the card
    }

    func makeNSView(context: Context) -> Canvas { Canvas() }

    func updateNSView(_ view: Canvas, context: Context) {
        var pose = PetPose()
        pose.skin = skin
        pose.timeInAnimation = CGFloat(time.truncatingRemainder(dividingBy: 3600))
        view.pose = pose
    }
}
