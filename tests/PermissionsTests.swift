import Foundation

// MARK: - Setup tab logic (REQ-SYS-07) with a fake: never prompts for real.

private final class FakePermissions: PermissionAccess {
    var allowed: Set<Permission> = []
    var requests: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { allowed.contains(permission) }
    func request(_ permission: Permission) { requests.append(permission) }
    func openSystemSettings(_ permission: Permission) {}
}

func runPermissionsTests() -> [String] {
    var f: [String] = []
    func expect(_ ok: Bool, _ msg: String) { if !ok { f.append(msg) } }
    let fake = FakePermissions()

    // 1. Opens by itself only on a first launch with something missing.
    for (allowed, missing) in [([], true), ([.accessibility], true), ([.screenRecording], true),
                               ([.accessibility, .screenRecording], false)] as [(Set<Permission>, Bool)] {
        fake.allowed = allowed
        expect(fake.shouldOpenSetup(isFirstLaunch: true) == missing, "first launch with \(allowed) → \(missing)")
        expect(!fake.shouldOpenSetup(isFirstLaunch: false), "later launches never open it (\(allowed))")
    }

    // 2. Status is live, and meeting protection follows the same source.
    let detector = MeetingDetector(hasScreenRecording: { fake.isGranted(.screenRecording) })
    detector.configure(targetBundleIds: [], patterns: ["Huddle"])
    detector.setEnabled(true)
    fake.allowed = []
    expect(fake.granted().isEmpty && detector.protection == .missingPermission, "nothing granted")
    fake.allowed = [.screenRecording]
    expect(fake.granted() == [.screenRecording] && detector.protection == .on, "granted while running")
    detector.stop()
    expect(fake.requests.isEmpty, "reading status never requests")

    // 3. First launch is remembered once settings are written, and an existing,
    //    damaged or lost settings file is not a first launch.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shiibby-permtests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("settings.json")
    let first = RuleStore(url: url)
    expect(first.isFirstLaunch, "no file → first launch")
    try? first.save()
    expect(!RuleStore(url: url).isFirstLaunch, "second launch")
    try? Data("garbage".utf8).write(to: url)
    expect(!RuleStore(url: url).isFirstLaunch, "damaged file")
    try? FileManager.default.removeItem(at: url)
    expect(!RuleStore(url: url).isFirstLaunch, "lost file, backup present")

    // 4. The prompting calls live in one place, and only the Setup tab's
    //    button reaches them.
    let sources = FileManager.default.enumerator(atPath: "src")?.compactMap { $0 as? String }
        .filter { $0.hasSuffix(".swift") } ?? []
    func users(of text: String) -> [String] {
        sources.filter { (try? String(contentsOfFile: "src/" + $0, encoding: .utf8))?.contains(text) == true }
    }
    for call in ["AXIsProcessTrustedWithOptions", "CGRequestScreenCaptureAccess"] {
        expect(users(of: call) == ["settings/Permissions.swift"], "\(call) only in Permissions.swift")
    }
    expect(users(of: "permissions.request(") == ["settings/SettingsRootView.swift"], "requested only from the Setup tab")
    return f
}
