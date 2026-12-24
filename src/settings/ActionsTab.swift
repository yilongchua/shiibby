import SwiftUI

/// Settings ▸ Actions (REQ-BEH-14): how likely the pet is to do each thing.
struct ActionsTab<Status: View>: View {
    @Binding var behavior: BehaviorSettings
    var isReadOnly = false
    @ViewBuilder var status: () -> Status
    /// The mix when a drag began, so the other sliders keep their proportions
    /// even after one was pulled all the way to 100%.
    @State private var dragStart: ActionMix?

    private var available: [Activity] { PetSkin.skin(id: behavior.skinId).artwork?.activities ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                activitiesBox
                momentsBox
                HStack {
                    status()
                    Spacer()
                    Button("Reset to defaults") { behavior.actionMix = ActionMix() }
                        .disabled(isReadOnly || behavior.actionMix == ActionMix())
                }
            }
            .padding(8)
        }
    }

    private var activitiesBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Activities", isOn: $behavior.activitiesEnabled).font(.headline).disabled(isReadOnly)
                note("One starts after 1 to 3 minutes of rest. The sliders set how likely each one is; together they make 100%, so moving one adjusts the others.")
                if available.isEmpty {
                    note("This pet has no activities.")
                } else {
                    ForEach(available, id: \.self) { a in
                        row(a.title, behavior.actionMix.share(of: a, among: available), limit: 100, set: { value in
                            var mix = dragStart ?? behavior.actionMix
                            mix.setShare(of: a, to: value, among: available)
                            behavior.actionMix = mix
                        })
                    }
                    .disabled(!behavior.activitiesEnabled || isReadOnly || available.count < 2)
                    note("From 10 pm to 6 am naps are more likely than shown"
                         + " (now \(percent(behavior.actionMix.share(of: .sleep, among: available, isNight: true))) at night)."
                         + " Set naps to 0% for none.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private var momentsBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Little moments").font(.headline)
                note("What the pet may do right after a walk or a hop. Up to 30% each; the rest of the time it simply rests.")
                ForEach(ActionMix.momentKinds, id: \.self) { m in
                    row(Self.title(m), behavior.actionMix.chance(of: m), limit: ActionMix.momentLimit, set: {
                        behavior.actionMix.setChance(of: m, to: $0)
                    })
                }
                .disabled(isReadOnly)
                HStack {
                    Text("Rest").frame(width: 130, alignment: .leading)
                    Spacer()
                    Text(percent(behavior.actionMix.restChance)).monospacedDigit()
                }
                .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    static func title(_ m: OneShotBehavior) -> String {
        switch m {
        case .cute: return "Act cute"
        case .wave: return "Wave"
        case .review: return "Look at the screen"
        case .jump: return "Jump"
        case .expectant: return "Look up"
        }
    }

    private func row(_ title: String, _ value: Double, limit: Double, set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title).frame(width: 130, alignment: .leading)
            Slider(value: Binding(get: { value }, set: set), in: 0...limit) { Text(title) } onEditingChanged: { editing in
                dragStart = editing ? behavior.actionMix : nil
            }
            .labelsHidden()
            .accessibilityValue(percent(value))
            Text(percent(value)).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }

    private func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
