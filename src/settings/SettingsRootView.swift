import AppKit
import SwiftUI

/// Settings window content (v0: Behavior tab functional; Schedule/Chat tabs
/// are wired when the M3/M4 modules integrate). onSave receives the mutated
/// copy — AppDelegate persists + applies it.
struct SettingsRootView: View {
    @State var settings: Settings
    /// Returns a message when saving failed.
    let onSave: (Settings) -> String?
    /// Live chat availability snapshot (id → available). AppDelegate wires
    /// this to the registry; nil hides the status rows.
    var chatStatusProvider: (() -> [String: Bool])? = nil
    /// Problems with stored data (REQ-SYS-06), re-read while the window is open.
    var noticesProvider: () -> [StoreNotice] = { [] }
    /// Settings from a newer shiibby can be looked at but not saved.
    var isReadOnly = false
    /// Live state (not the unsaved toggle), so it never claims protection
    /// that isn't there (REQ-MTG-04).
    var meetingProtectionProvider: () -> MeetingProtection = { .off }
    @State private var meetingProtection = MeetingProtection.off
    @State private var notices: [StoreNotice] = []
    @State private var saveError: String?
    /// Changes the pet at once and saves only that; returns a message if it could not.
    var onPickPet: (String) -> String? = { _ in nil }
    @State private var petError: String?
    var permissions: PermissionAccess = SystemPermissions()
    /// The tab to open on.
    @State var tab: Tab = .behavior
    @State private var granted: Set<Permission> = []
    @State private var grantedAtOpen: Set<Permission> = []
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    enum Tab: String, CaseIterable { case pet = "Pet", behavior = "Behavior", schedule = "Schedule", chat = "Chat", setup = "Setup", about = "About" }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(notices.indices, id: \.self) { noticeRow(notices[$0]) }
            TabView(selection: $tab) {
                PetTab(selectedId: settings.behavior.skinId, isReadOnly: isReadOnly, error: petError, onPick: pickPet)
                    .tabItem { Label("Pet", systemImage: "pawprint.fill") }.tag(Tab.pet)
                behaviorTab.tabItem { Label("Behavior", systemImage: "figure.walk") }.tag(Tab.behavior)
                scheduleTab.tabItem { Label("Schedule", systemImage: "calendar") }.tag(Tab.schedule)
                chatTab.tabItem { Label("Chat", systemImage: "bubble.left") }.tag(Tab.chat)
                setupTab.tabItem { Label("Setup", systemImage: "checklist") }.tag(Tab.setup)
                aboutTab.tabItem { Label("About", systemImage: "info.circle") }.tag(Tab.about)
            }
            .frame(width: 560, height: 420)
        }
        .padding(12)
        .onAppear {
            grantedAtOpen = permissions.granted()
            refreshStatus()
        }
        .onReceive(refresh) { _ in refreshStatus() }
    }

    private func refreshStatus() {
        notices = noticesProvider()
        granted = permissions.granted()
        meetingProtection = meetingProtectionProvider()
    }

    private func noticeRow(_ notice: StoreNotice) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            Text(notice.text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let file = notice.file {
                Button("Show file") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
        }
        .padding(8)
        .frame(width: 560)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.15)))
    }

    private var saveButton: some View {
        HStack {
            Button("Save") {
                saveError = onSave(settings)
                refreshStatus()
            }
            .buttonStyle(.borderedProminent)
            .disabled(isReadOnly)
            if let saveError {
                Text(saveError).font(.caption).foregroundColor(.red)
            }
        }
    }

    private func pickPet(_ id: String) {
        petError = onPickPet(id)
        if !isReadOnly { settings.behavior.skinId = id }   // so a later Save keeps it
    }

    // MARK: Behavior

    private var behaviorTab: some View {
        Form {
            Slider(value: $settings.behavior.petScale, in: 0.6...1.8) {
                Text("Size")
            }
            Toggle("Walks enabled", isOn: $settings.behavior.walksEnabled)
            Toggle("Perch on desktop icons (needs Accessibility)", isOn: $settings.behavior.iconPerching)
            Toggle("Arrow-key control (↑ jump, ← → walk)", isOn: $settings.behavior.keyboardControl)
            Toggle("Keep Mac awake (caffeinate)", isOn: $settings.behavior.keepAwakeEnabled)
            Toggle("Wellness nudges", isOn: $settings.behavior.nudgesEnabled)
            Toggle("Jokes on double-click", isOn: $settings.behavior.jokesEnabled)
            Toggle("Hide while typing / fullscreen / media", isOn: Binding(
                get: { true },
                set: { _ in } // always on in v0; per-signal toggles land later
            ))
            Toggle("Meeting auto-hide (needs Screen Recording, see Setup)", isOn: $settings.behavior.meetingDetectionEnabled)
            saveButton
        }
    }

    // MARK: Setup (REQ-SYS-07)

    private var setupTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Permissions").font(.headline)
            Text("Both are optional. shiibby only asks when you press a button here.")
                .font(.callout).foregroundColor(.secondary)
            ForEach(Permission.allCases, id: \.self) { permissionRow($0) }
            Spacer()
        }
        .padding(8)
    }

    private func permissionRow(_ permission: Permission) -> some View {
        let isGranted = granted.contains(permission)
        return GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(permission.title).font(.headline)
                    Spacer()
                    Label(isGranted ? "Granted" : "Not granted",
                          systemImage: isGranted ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundColor(isGranted ? .green : .orange)
                }
                Text(permission.purpose).fixedSize(horizontal: false, vertical: true)
                Text(permission.withoutIt)
                    .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if permission == .screenRecording {
                    Text("Meeting protection: \(meetingProtectionText)").bold()
                }
                if !isGranted {
                    HStack {
                        Button("Allow…") {
                            permissions.request(permission)
                            refreshStatus()
                        }
                        Button("Open System Settings") { permissions.openSystemSettings(permission) }
                    }
                    if permission == .screenRecording {
                        Text("Already allowed it? macOS applies this only after you quit and reopen shiibby.")
                            .font(.caption).foregroundColor(.secondary)
                    }
                } else if !grantedAtOpen.contains(permission) {
                    Text("Just allowed. Quit and reopen shiibby so every feature picks it up.")
                        .font(.caption).foregroundColor(.orange)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private var meetingProtectionText: String {
        switch meetingProtection {
        case .on: return "on"
        case .off: return "off (Meeting auto-hide is switched off)"
        case .missingPermission: return "missing permission"
        }
    }

    // MARK: Schedule

    private var scheduleTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Schedule rules")
                .font(.headline)
            Text("Tick a rule to enable it, then press Save — the engine picks the change up on its next tick. Rules ship unticked on purpose; nothing fires until you tick it. (Full rule editor + live app picker: a later milestone.)")
                .font(.callout)
                .foregroundColor(.secondary)
            List {
                ForEach(settings.rules.indices, id: \.self) { idx in
                    Toggle(isOn: $settings.rules[idx].enabled) {
                        VStack(alignment: .leading) {
                            Text("\(settings.rules[idx].displayName) — \(settings.rules[idx].action) at \(settings.rules[idx].time) (\(settings.rules[idx].daysLabel))")
                            Text("scope: \(settings.rules[idx].scope) · dry-run: \(settings.rules[idx].dryRun ? "yes" : "no")")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            Toggle("Schedule paused", isOn: $settings.schedulePaused)
            Stepper("Catch-up window: \(settings.catchUpMinutes) min",
                    value: $settings.catchUpMinutes, in: 0...120, step: 5)
            saveButton
        }
        .padding(8)
    }

    // MARK: Chat (M4 — functional provider editor)

    private static let providerLabels: [String: String] = [
        "openai-compatible": "OpenAI-compatible (vLLM / LM Studio / Ollama)",
        "hermes-cli": "Hermes CLI bridge (local)",
    ]

    private func providerLabel(_ id: String) -> String {
        Self.providerLabels[id] ?? id
    }

    private var chatTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chat bubble")
                .font(.headline)
            Toggle("Chat enabled", isOn: $settings.chat.enabled)
            Text("Off by default. When enabled, shiibby probes providers and shows a 💬 badge near the pet; unreachable providers stay silently disabled.")
                .font(.caption)
                .foregroundColor(.secondary)

            Picker("Active provider", selection: $settings.chat.activeProviderId) {
                ForEach(settings.chat.providerOrder, id: \.self) { id in
                    Text(providerLabel(id)).tag(id)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Fallback order (top → bottom)")
                    .font(.subheadline.bold())
                ForEach(Array(settings.chat.providerOrder.enumerated()), id: \.offset) { idx, id in
                    HStack {
                        Text("\(idx + 1). \(providerLabel(id))")
                        Spacer()
                        Button("↑") { moveProvider(idx, -1) }
                            .disabled(idx == 0)
                        Button("↓") { moveProvider(idx, +1) }
                            .disabled(idx == settings.chat.providerOrder.count - 1)
                        if let status = chatStatusProvider?()[id] {
                            Text(status ? "● available" : "○ unreachable")
                                .font(.caption)
                                .foregroundColor(status ? .green : .secondary)
                        }
                    }
                }
            }

            // Per-provider config for the active provider.
            if settings.chat.activeProviderId == "openai-compatible" {
                Divider()
                TextField("Endpoint", text: endpointBinding)
                TextField("Model", text: modelBinding)
            } else if settings.chat.activeProviderId == "hermes-cli" {
                Divider()
                Toggle("Safe mode (--safe-mode: read-only agent tools)",
                       isOn: safeModeBinding)
                    .font(.caption)
            }

            saveButton
        }
        .padding(8)
    }

    private var endpointBinding: Binding<String> {
        Binding(
            get: { settings.chat.configs["openai-compatible"]?.endpoint ?? "" },
            set: { newValue in
                var cfg = settings.chat.configs["openai-compatible"] ?? ProviderConfig()
                cfg.endpoint = newValue
                settings.chat.configs["openai-compatible"] = cfg
            })
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { settings.chat.configs["openai-compatible"]?.model ?? "" },
            set: { newValue in
                var cfg = settings.chat.configs["openai-compatible"] ?? ProviderConfig()
                cfg.model = newValue
                settings.chat.configs["openai-compatible"] = cfg
            })
    }

    private var safeModeBinding: Binding<Bool> {
        Binding(
            get: { settings.chat.configs["hermes-cli"]?.safeMode ?? false },
            set: { newValue in
                var cfg = settings.chat.configs["hermes-cli"] ?? ProviderConfig()
                cfg.safeMode = newValue
                settings.chat.configs["hermes-cli"] = cfg
            })
    }

    private func moveProvider(_ idx: Int, _ delta: Int) {
        let target = idx + delta
        guard target >= 0, target < settings.chat.providerOrder.count else { return }
        settings.chat.providerOrder.swapAt(idx, target)
    }

    // MARK: About

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("shiibby")
                .font(.largeTitle.bold())
            Text("Version 0.1.0 (local build)")
            Text("A desktop buddy that enforces your app schedule. Zero third-party dependencies; built with swiftc + AppKit.")
            Text("Docs: docs/ in the repo — requirements.md, wireframes.md, plan.md are the source of truth.")
                .font(.callout)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(8)
    }
}
