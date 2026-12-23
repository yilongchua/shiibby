import AppKit
import Foundation

// MeetingState (60 s debounce), WellnessNudger gating, and Settings persistence tests.

private func expect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

func runMeetingStateTests() -> [String] {
    var f: [String] = []

    // Fake clock.
    var clock: TimeInterval = 1000
    let state = MeetingState(now: { clock })

    var transitions: [Bool] = []
    state.onChange = { transitions.append($0) }

    // 1. Signal activates immediately.
    state.noteActiveSignal()
    expect(state.isActive, "signal → active", &f)
    expect(transitions == [true], "onChange(true) fired once", &f)

    // 2. Repeated signals keep it active and push the debounce window.
    clock += 30
    state.noteActiveSignal()
    expect(state.isActive, "still active after re-signal", &f)
    expect(!state.willEndBy(clock + 59), "re-signal pushes end past +59 s", &f)
    expect(state.willEndBy(clock + 61), "ends at +61 s after last signal", &f)

    // 3. No signal for < 60 s → still active.
    clock += 59.9
    state.noteNoSignal()
    expect(state.isActive, "active 59.9 s after last signal", &f)

    // 4. Crossing 60 s → ended.
    clock += 0.2
    expect(state.willEndBy(clock), "debounce expired", &f)
    state.endMeeting()
    expect(!state.isActive, "ended", &f)
    expect(transitions == [true, false], "onChange(false) fired", &f)

    // 5. Manual toggle on → active; off with fresh detector signal → stays.
    clock += 100
    state.setManual(true)
    expect(state.isActive && state.isManual, "manual on → active", &f)
    state.noteActiveSignal()   // detector also sees it
    clock += 10
    state.setManual(false)     // manual off, but detector signal is 10 s fresh
    expect(state.isActive, "manual off with fresh detector signal stays active", &f)
    clock += 61
    state.noteNoSignal()
    state.endMeeting()
    expect(!state.isActive, "ended after debounce", &f)

    // 6. Idempotent end. Full sequence: on(1), off(2), manual-on(3), off(4).
    state.endMeeting()
    expect(transitions == [true, false, true, false],
           "onChange sequence exact (\(transitions.count) entries)", &f)

    // 7. F4: a manual meeting has no debounce; only the user ends it, at once.
    state.setManual(true)
    clock += 5 * 3600
    state.noteNoSignal()
    expect(state.isActive && !state.willEndBy(clock), "manual meeting outlives the debounce", &f)
    state.setManual(false)
    expect(!state.isActive && !state.isManual, "manual off ends it immediately", &f)

    // 7b. Switched on and off within a minute, with no detector signal.
    state.setManual(true)
    clock += 5
    state.setManual(false)
    expect(!state.isActive, "manual off within 60 s ends it too", &f)

    // 7c. The real end timer: a detected meeting's countdown must not end a
    //     manual one that started meanwhile.
    var end = 0
    state.endCheckProvider = { end += 1 }
    state.noteActiveSignal()
    expect(end == 1, "detected meeting schedules its end", &f)
    state.setManual(true)
    clock += 120
    state.noteActiveSignal()
    expect(end == 1 && state.isManual, "no end is scheduled while manual", &f)
    state.setManual(false)
    expect(end == 2 && state.isActive, "manual off with a fresh signal resumes the countdown", &f)

    // 8. Right-click menu: one checkable item that flips the manual meeting.
    let menu = PetContextMenu()
    var manual = false
    menu.isManualMeeting = { manual }
    menu.onSetManualMeeting = { manual = $0 }
    for expected in [true, false] {
        let built = menu.makeMenu()
        expect(built.items.count == 1 && (built.items[0].state == .on) == manual, "tick shows the current state", &f)
        // Straight to the target: menu dispatch needs a running NSApplication.
        if let item = built.items.first, let action = item.action { _ = item.target?.perform(action) }
        expect(manual == expected, "choosing it sets manual to \(expected)", &f)
    }

    // 9. F3: protection is on, off or missing permission — never a false "on".
    for (enabled, permitted, patterns, want) in [
        (true, true, ["Huddle"], MeetingProtection.on),
        (true, false, ["Huddle"], .missingPermission),
        (false, true, ["Huddle"], .off),
        (false, false, ["Huddle"], .off),
        (true, true, [], .off),
    ] {
        let detector = MeetingDetector(hasScreenRecording: { permitted })
        detector.configure(targetBundleIds: [], patterns: patterns)
        detector.setEnabled(enabled)
        expect(detector.protection == want, "enabled=\(enabled) permitted=\(permitted) → \(want)", &f)
        detector.stop()
    }

    return f
}

func runWellnessNudgerTests() -> [String] {
    var f: [String] = []

    var clock: TimeInterval = 0
    let nudger = WellnessNudger(interval: 3600, workWindow: 300, displayDuration: 10,
                                now: { clock })
    var nudges: [String] = []
    nudger.onNudge = { nudges.append($0) }

    // 1. Due when active recently and never nudged.
    clock = 100
    nudger.noteActivity()          // activity at t=100
    clock = 200
    expect(nudger.isDue(at: 200, lastActivity: 100, lastNudge: nil), "due after activity", &f)

    // 2. Not due when idle beyond the work window.
    expect(!nudger.isDue(at: 500, lastActivity: 100, lastNudge: nil), "not due when idle > 300 s", &f)

    // 3. Not due again within the hour after a nudge.
    expect(!nudger.isDue(at: 2000, lastActivity: 1990, lastNudge: 1000), "not due < 1 h after nudge", &f)
    expect(nudger.isDue(at: 4601, lastActivity: 4600, lastNudge: 1000), "due ≥ 1 h after nudge", &f)

    // 4. Suppression gate blocks firing in check().
    nudger.isSuppressed = { true }
    clock = 10_000
    nudger.noteActivity()
    nudger.check()
    expect(nudges.isEmpty, "suppressed → no nudge", &f)

    // 5. Unsuppressed + due → fires with pool text.
    nudger.isSuppressed = { false }
    clock = 20_000
    nudger.noteActivity()
    nudger.check()
    expect(nudges.count == 1 && !nudges[0].isEmpty, "nudge fired with text", &f)

    // 6. Immediate second check does not re-fire (interval).
    nudger.check()
    expect(nudges.count == 1, "no double-fire within interval", &f)

    // 7. Settings toggles start/stop nudges and meeting detection.
    nudger.setEnabled(false)
    expect(!nudger.isActive, "nudges off → timer never starts", &f)
    nudger.setEnabled(true)
    nudger.setEnabled(true)
    expect(nudger.isActive, "nudges on → running", &f)
    nudger.setEnabled(false)
    expect(!nudger.isActive, "nudges off again → stopped", &f)

    let detector = MeetingDetector()
    detector.configure(targetBundleIds: [], patterns: [])   // no target app → inert polls
    detector.setEnabled(true)
    expect(detector.isRunning, "meeting detection on → running", &f)
    detector.setEnabled(false)
    expect(!detector.isRunning, "meeting detection off → stopped", &f)

    return f
}

func runSettingsTests() -> [String] {
    var f: [String] = []
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("shiibby-settings-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let store = tmp.appendingPathComponent("settings.json")
    defer { try? FileManager.default.removeItem(at: tmp) }

    // 1. Defaults: schemaVersion 2, four disabled reference rules.
    let defaults = Settings.defaultSettings
    expect(defaults.schemaVersion == 2, "schemaVersion == 2", &f)
    expect(defaults.rules.count == 4, "4 reference rules", &f)
    expect(defaults.rules.allSatisfy { !$0.enabled }, "reference rules ship disabled", &f)
    expect(defaults.protectedBundleIds.contains("com.apple.Terminal"), "Terminal protected by default", &f)
    expect(defaults.behavior.iconPerching, "icon perching on by default", &f)
    expect(defaults.behavior.keyboardControl, "keyboard control on by default", &f)

    // 2. Round-trip: save → load → equal.
    var s = defaults
    s.rules[0].enabled = true
    s.behavior.skinId = "midnight"
    s.behavior.iconPerching = false
    s.behavior.keyboardControl = false
    s.catchUpMinutes = 15
    do {
        try RuleStore(settings: s, url: store).save()
        let loaded = Settings.load(from: store)
        expect(loaded == s, "round-trip equality", &f)
        expect(loaded.rules[0].enabled, "enabled flag survives", &f)
        expect(loaded.behavior.skinId == "midnight", "skin survives", &f)
        expect(!loaded.behavior.iconPerching, "icon-perching toggle survives round-trip", &f)
        expect(!loaded.behavior.keyboardControl, "keyboard-control toggle survives round-trip", &f)
    } catch {
        f.append("save/load threw: \(error)")
    }

    // 3. Tolerant decoding: old file missing new keys still loads with defaults.
    let legacyJSON = """
    {"schemaVersion":1,"rules":[],"protectedBundleIds":["com.apple.Terminal"],
     "catchUpMinutes":10}
    """
    let legacyStore = tmp.appendingPathComponent("legacy.json")
    try? legacyJSON.data(using: .utf8)!.write(to: legacyStore)
    let legacy = Settings.load(from: legacyStore)
    expect(legacy.catchUpMinutes == 10, "legacy catchUpMinutes", &f)
    expect(legacy.chat.enabled == false, "legacy chat defaults filled", &f)
    expect(legacy.behavior.meetingPatterns == ["Huddle", "Calling"], "legacy behavior defaults filled", &f)
    expect(legacy.behavior.iconPerching, "legacy icon-perching defaults to on", &f)
    expect(legacy.behavior.keyboardControl, "legacy keyboard-control defaults to on", &f)
    expect(legacy.ruleLastRunDay.isEmpty, "legacy idempotence map empty", &f)

    // 4. Migration is additive: version bumps, nothing removed.
    var old = Settings()
    old.schemaVersion = 0
    let migrated = Settings.migrate(old)
    expect(migrated.schemaVersion == Settings.currentSchemaVersion, "migrated to current version", &f)

    // 4b. v1 → v2: an unpaired Chrome profile close rule gains a disabled
    //     open rule; existing rules are untouched; reloading adds nothing.
    var v1 = Settings()
    v1.schemaVersion = 1
    v1.rules = Settings.defaultSettings.rules.filter { !($0.action == "open" && $0.scope.hasPrefix("chromeProfile")) }
    v1.rules[2].enabled = true
    let v2 = Settings.migrate(v1)
    let added = v2.rules.filter { r in !v1.rules.contains { $0.id == r.id } }
    expect(added.count == 1 && added.first?.action == "open"
           && added.first?.scope == v1.rules[2].scope && added.first?.enabled == false,
           "v2 adds one disabled matching open rule", &f)
    expect(v2.rules.filter { r in v1.rules.contains { $0.id == r.id } } == v1.rules,
           "v2 keeps existing rules unchanged", &f)
    expect(Settings.migrate(v2) == v2, "v2 migration is idempotent", &f)

    // 5. Rule day labels.
    expect(Rule(bundleId: "x", displayName: "X", action: "open",
                days: Rule.allDays, time: "09:00").daysLabel == "daily", "daily label", &f)
    expect(Rule(bundleId: "x", displayName: "X", action: "open",
                days: Rule.weekdayDays, time: "09:00").daysLabel == "Mon–Fri", "weekday label", &f)

    // 6. mergedForSave (settings-window save): user-owned fields — including
    //    the rule enable checkboxes — come from the UI snapshot; engine-mutated
    //    state (idempotence marks, pause) comes from the live store.
    let base = Settings.defaultSettings
    var uiSnapshot = base
    uiSnapshot.rules[0].enabled = true          // user ticks the checkbox
    uiSnapshot.catchUpMinutes = 20
    var engineState = base                       // same rule ids, still disabled
    engineState.ruleLastRunDay = [base.rules[1].id.uuidString: "2026-12-11"]
    engineState.schedulePaused = true
    let merged = Settings.mergedForSave(uiSnapshot, engineState: engineState)
    expect(merged.rules[0].enabled, "ticked rule survives the save merge", &f)
    expect(!merged.rules[1].enabled && !merged.rules[2].enabled, "unticked rules stay disabled", &f)
    expect(merged.rules.map(\.id) == base.rules.map(\.id), "rule ids stable across save", &f)
    expect(merged.catchUpMinutes == 20, "UI catch-up window survives", &f)
    expect(merged.ruleLastRunDay == engineState.ruleLastRunDay, "engine idempotence marks preserved", &f)
    expect(merged.schedulePaused, "engine pause state preserved", &f)

    // 7. "Schedule paused" toggle: a user flip wins; an untouched toggle never
    //    clobbers a pause made from the menu bar while the window was open.
    var pausedUI = base
    pausedUI.schedulePaused = true
    expect(Settings.mergedForSave(pausedUI, engineState: base, pausedBaseline: false).schedulePaused,
           "pause flipped in settings is saved", &f)
    expect(!Settings.mergedForSave(base, engineState: engineState, pausedBaseline: true).schedulePaused,
           "resume flipped in settings is saved", &f)
    expect(Settings.mergedForSave(base, engineState: engineState, pausedBaseline: false).schedulePaused,
           "untouched toggle keeps the menu-bar pause", &f)

    return f
}
