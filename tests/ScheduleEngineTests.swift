import AppKit
import Foundation

// MARK: - ScheduleEngine tests (REQ-SCH-01..04, 08..11, 14): deterministic via
// injected clock + fake executor + seam-driven catalog. Also covers the
// ChromeProfiles mechanism-A logic and UndoBar countdown/undo logic
// (no AppKit objects are ever instantiated here).

private func engExpect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

// MARK: fakes

private final class FakeClock: ScheduleClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

private final class FakeExecutor: AppExecuting, ProcessInspecting {
    /// What the system would report per PID; set by `openInstance`.
    var identities: [pid_t: ProcessIdentity] = [:]
    func identity(of pid: pid_t) -> ProcessIdentity? { identities[pid] }

    var protectionCheck: (String) -> Bool = { _ in false }
    var openCalls: [String] = []
    var closeCalls: [(bundleId: String, pid: pid_t?, force: Bool)] = []
    var instanceCalls: [(bundleId: String, arguments: [String])] = []
    var openResult: AppExecutor.OpenResult = .opened
    var closeResult: AppExecutor.CloseResult = .closed
    var runningBundleIds: Set<String> = []
    var alivePids: Set<pid_t> = []
    var nextPid: pid_t = 4242

    func open(bundleId: String) -> AppExecutor.OpenResult {
        openCalls.append(bundleId)
        return openResult
    }

    func openInstance(bundleId: String, arguments: [String], newInstance: Bool,
                      completion: @escaping (pid_t?, AppExecutor.OpenResult) -> Void) -> AppExecutor.OpenResult {
        instanceCalls.append((bundleId, arguments))
        let pid = nextPid
        nextPid += 1
        if case .opened = openResult {
            alivePids.insert(pid)
            identities[pid] = ProcessIdentity(startTime: Int64(pid) * 1000, arguments: ["Chrome"] + arguments)
        }
        completion(pid, openResult)
        return openResult
    }

    /// When true, closes stay pending until `finishClose` (grace period).
    var holdCloses = false
    private var pendingClose: ((AppExecutor.CloseResult) -> Void)?
    func finishClose(_ result: AppExecutor.CloseResult) {
        let done = pendingClose
        pendingClose = nil
        done?(result)
    }

    func close(bundleId: String, pid: pid_t?, force: Bool,
               completion: @escaping (AppExecutor.CloseResult) -> Void) {
        closeCalls.append((bundleId, pid, force))
        if case .closed = closeResult, let pid = pid { alivePids.remove(pid) }
        if case .forceKilled = closeResult, let pid = pid { alivePids.remove(pid) }
        if holdCloses { pendingClose = completion } else { completion(closeResult) }
    }

    func isRunning(bundleId: String) -> Bool { runningBundleIds.contains(bundleId) }
    func isPIDAlive(_ pid: pid_t) -> Bool { alivePids.contains(pid) }
}

// MARK: fixture plumbing

private final class EngAppBox {
    var apps: [(url: URL, name: String)] = []
}

private final class EngTempRegistry {
    static var dirs: [URL] = []
    static func register(_ url: URL) { dirs.append(url) }
    static func cleanup() {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }
}

private func engMakeFakeApp(in dir: URL, name: String, bundleId: String) -> URL {
    let appURL = dir.appendingPathComponent(name + ".app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>CFBundleIdentifier</key><string>\(bundleId)</string>
        <key>CFBundleName</key><string>\(name)</string>
        <key>CFBundleExecutable</key><string>\(name)</string>
        <key>CFBundlePackageType</key><string>APPL</string>
    </dict>
    </plist>
    """
    try? plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
    return appURL
}

private struct EngFixture {
    let engine: ScheduleEngine
    let clock: FakeClock
    let executor: FakeExecutor
    let store: RuleStore
    let audit: AuditLog
    let catalog: AppCatalog
    let chrome: ChromeProfiles
    let box: EngAppBox
    let tempDir: URL
}

private func engMakeFixture(rules: [Rule], installed: [(name: String, bundleId: String)],
                            start: Date, running: Set<String> = [],
                            catchUpMinutes: Int = 10) -> EngFixture {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("shiibby-enginetests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    EngTempRegistry.register(tempDir)

    let box = EngAppBox()
    for spec in installed {
        let url = engMakeFakeApp(in: tempDir, name: spec.name, bundleId: spec.bundleId)
        box.apps.append((url: url, name: spec.name))
    }
    let catalog = AppCatalog()
    catalog.enumerator = { box.apps }
    catalog.runningProvider = { [] }
    catalog.rescan()

    var settings = Settings()
    settings.rules = rules
    settings.catchUpMinutes = catchUpMinutes
    let store = RuleStore(settings: settings, url: tempDir.appendingPathComponent("settings.json"))
    let audit = AuditLog(url: tempDir.appendingPathComponent("audit.jsonl"))
    let executor = FakeExecutor()
    executor.runningBundleIds = running
    let chrome = ChromeProfiles(appSupportDir: tempDir, inspector: executor)
    let clock = FakeClock(start)
    let engine = ScheduleEngine(store: store, catalog: catalog, executor: executor,
                                chrome: chrome, audit: audit, clock: clock)
    return EngFixture(engine: engine, clock: clock, executor: executor, store: store,
                      audit: audit, catalog: catalog, chrome: chrome, box: box, tempDir: tempDir)
}

private func engMakeRule(bundleId: String, action: String, days: [Int] = Rule.allDays,
                         time: String = "09:00", scope: String = "wholeApp",
                         enabled: Bool = true, force: Bool = false, maxDefer: Int = 300,
                         typingDefer: Bool = true, meetingGuard: Bool = true,
                         dryRun: Bool = false) -> Rule {
    Rule(id: UUID(), bundleId: bundleId, displayName: bundleId, action: action,
         days: days, time: time, scope: scope, enabled: enabled, force: force,
         maxDefer: maxDefer, typingDefer: typingDefer, meetingGuard: meetingGuard, dryRun: dryRun)
}

/// Fixed reference: 2026-12-11 09:00:00 local.
private func engRefDate() -> Date {
    var comps = DateComponents()
    comps.year = 2026; comps.month = 12; comps.day = 11
    comps.hour = 9; comps.minute = 0; comps.second = 0
    return Calendar.current.date(from: comps)!
}

private let engDayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f
}()

public func runScheduleEngineTests() -> [String] {
    var failures: [String] = []
    EngTempRegistry.cleanup()
    let ref = engRefDate()
    let refDayKey = engDayFormatter.string(from: ref)
    let cal = Calendar.current
    let refWeekday = cal.component(.weekday, from: ref)

    // 1. Fires at fire time; once per local day; fires again the next day.
    do {
        let rule = engMakeRule(bundleId: "com.test.notez", action: "open", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Notez", "com.test.notez")],
                                start: ref.addingTimeInterval(15))
        fx.engine.tick()
        engExpect(fx.executor.openCalls == ["com.test.notez"],
                  "open rule fires at/after fire time, got \(fx.executor.openCalls)", &failures)
        engExpect(fx.store.lastRunDay(ruleId: rule.id) == refDayKey,
                  "idempotence memory records the local day", &failures)
        engExpect(fx.audit.last(0).contains { $0.rail == "execute" && $0.outcome == "executed" },
                  "audit records the executed action", &failures)

        fx.engine.tick()
        engExpect(fx.executor.openCalls.count == 1,
                  "second tick the same day does not re-fire", &failures)

        fx.clock.now = ref.addingTimeInterval(86400 + 15)
        fx.engine.tick()
        engExpect(fx.executor.openCalls.count == 2,
                  "next day fires again", &failures)
    }

    // 2. Weekday filter: a rule for today's weekday does not fire tomorrow.
    do {
        let rule = engMakeRule(bundleId: "com.test.wk", action: "open", days: [refWeekday], time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Wk", "com.test.wk")],
                                start: ref.addingTimeInterval(86400 + 15))
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty,
                  "weekday-restricted rule stays silent on a non-matching day", &failures)

        // Positive control on the matching weekday.
        let fx2 = engMakeFixture(rules: [rule], installed: [("Wk", "com.test.wk")],
                                 start: ref.addingTimeInterval(15))
        fx2.engine.tick()
        engExpect(fx2.executor.openCalls.count == 1,
                  "weekday-restricted rule fires on its weekday", &failures)
    }

    // 3. Missed-run within catch-up → runs late, audited "ran-late".
    do {
        let rule = engMakeRule(bundleId: "com.test.late", action: "open", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Late", "com.test.late")],
                                start: ref.addingTimeInterval(5 * 60))
        fx.engine.tick()
        engExpect(fx.executor.openCalls.count == 1, "ran late within catch-up window", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "ran-late" },
                  "audit notes ran-late", &failures)
    }

    // 4. Missed-run beyond catch-up → skipped + audited "missed-during-sleep",
    //    day consumed.
    do {
        let rule = engMakeRule(bundleId: "com.test.slept", action: "open", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Slept", "com.test.slept")],
                                start: ref.addingTimeInterval(30 * 60), catchUpMinutes: 10)
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty, "beyond catch-up → no action", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "missed-during-sleep" },
                  "audit notes missed-during-sleep", &failures)
        engExpect(fx.store.lastRunDay(ruleId: rule.id) == refDayKey,
                  "missed day is consumed (no retry storm)", &failures)
    }

    // 5. Before fire time → nothing.
    do {
        let rule = engMakeRule(bundleId: "com.test.early", action: "open", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Early", "com.test.early")],
                                start: ref.addingTimeInterval(-60))
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty && fx.store.lastRunDay(ruleId: rule.id) == nil,
                  "before fire time → silent, day not consumed", &failures)
    }

    // 6. Pause / resume via Settings.schedulePaused.
    do {
        let rule = engMakeRule(bundleId: "com.test.paused", action: "open", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Paused", "com.test.paused")],
                                start: ref.addingTimeInterval(15))
        fx.engine.setPaused(true)
        engExpect(fx.store.settings.schedulePaused, "setPaused persists schedulePaused", &failures)
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty, "paused schedule does not fire", &failures)
        fx.engine.setPaused(false)
        fx.engine.tick()
        engExpect(fx.executor.openCalls.count == 1, "resumed schedule fires", &failures)
    }

    // 7. app-not-found: rule pauses (day NOT consumed), auto-resumes when the
    //    app reappears (REQ-SCH-14).
    do {
        let rule = engMakeRule(bundleId: "com.test.ghost", action: "open", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [], start: ref.addingTimeInterval(15))
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty, "missing app → no action", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "app-not-found" },
                  "audit notes app-not-found", &failures)
        engExpect(fx.store.lastRunDay(ruleId: rule.id) == nil,
                  "app-not-found does not consume the day", &failures)

        // Install the app; the engine's next tick rescans (missing target)
        // and resumes the rule.
        let late = engMakeFakeApp(in: fx.tempDir, name: "Ghost", bundleId: "com.test.ghost")
        fx.box.apps.append((url: late, name: "Ghost"))
        fx.engine.tick()
        engExpect(fx.executor.openCalls == ["com.test.ghost"],
                  "rule auto-resumes and fires once the app reappears, got \(fx.executor.openCalls)", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "app-resumed" },
                  "audit notes app-resumed", &failures)
    }

    // 8. Unknown action → audited "unknown-action", never crashes.
    do {
        let rule = engMakeRule(bundleId: "com.test.x", action: "teleport", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("X", "com.test.x")],
                                start: ref.addingTimeInterval(15))
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty && fx.executor.closeCalls.isEmpty,
                  "unknown action spawns nothing", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "unknown-action" },
                  "audit notes unknown-action", &failures)
    }

    // 9. Unknown scope → audited "unknown-scope", never crashes.
    do {
        let rule = engMakeRule(bundleId: "com.test.y", action: "open",
                               time: "09:00", scope: "warp:core")
        let fx = engMakeFixture(rules: [rule], installed: [("Y", "com.test.y")],
                                start: ref.addingTimeInterval(15))
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty, "unknown scope spawns nothing", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "unknown-scope" },
                  "audit notes unknown-scope", &failures)
    }

    // 10. Dry-run rule → logged "log-only", nothing executed, day consumed.
    do {
        let rule = engMakeRule(bundleId: "com.test.dry", action: "open",
                               time: "09:00", dryRun: true)
        let fx = engMakeFixture(rules: [rule], installed: [("Dry", "com.test.dry")],
                                start: ref.addingTimeInterval(15))
        fx.engine.tick()
        engExpect(fx.executor.openCalls.isEmpty, "dry-run executes nothing", &failures)
        engExpect(fx.audit.last(0).contains { $0.outcome == "log-only" },
                  "audit notes log-only", &failures)
        engExpect(fx.store.lastRunDay(ruleId: rule.id) == refDayKey,
                  "dry-run consumes the day", &failures)
    }

    // 11. Protected close → refused before anything else acts.
    do {
        let rule = engMakeRule(bundleId: "com.apple.finder", action: "close", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [], start: ref.addingTimeInterval(15),
                                running: ["com.apple.finder"])
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.isEmpty, "protected app is never closed", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "protected" },
                  "audit notes protected", &failures)
    }

    // 12. Typing deferral: defer while typing, proceed at the maxDefer cap.
    do {
        let rule = engMakeRule(bundleId: "com.test.type", action: "close",
                               time: "09:00", maxDefer: 5)
        let fx = engMakeFixture(rules: [rule], installed: [("Type", "com.test.type")],
                                start: ref.addingTimeInterval(15), running: ["com.test.type"])
        fx.engine.typingProvider = { true }
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.isEmpty, "typing → close deferred", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "user-typing" },
                  "audit notes user-typing deferral", &failures)

        fx.clock.now = ref.addingTimeInterval(15 + 6)   // deferral elapsed 6 s ≥ maxDefer 5
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.isEmpty, "cap reached → warned before closing", &failures)
        fx.clock.now += ScheduleEngine.closeWarningSeconds
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.count == 1, "warning over → close proceeds", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "typing-cap-reached" },
                  "audit notes typing-cap-reached", &failures)
    }

    // 13. Meeting guard: defer while a meeting is active, proceed after.
    do {
        let rule = engMakeRule(bundleId: "com.test.meet", action: "close", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Meet", "com.test.meet")],
                                start: ref.addingTimeInterval(15), running: ["com.test.meet"])
        fx.engine.meetingActiveProvider = { true }
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.isEmpty, "meeting → close deferred", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "meeting-active" },
                  "audit notes meeting-active", &failures)

        fx.engine.meetingActiveProvider = { false }
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.count == 1, "meeting over → close proceeds", &failures)
    }

    // 14. Close executes → 60 s undo offered; undoAll relaunches (in order);
    //     undo of an already-open app is a logged no-op.
    do {
        let rule = engMakeRule(bundleId: "com.test.undo", action: "close", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Undo", "com.test.undo")],
                                start: ref.addingTimeInterval(15), running: ["com.test.undo"])
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.count == 1, "close executed", &failures)
        engExpect(fx.engine.undo.hasActiveUndo, "undo window open after close", &failures)

        fx.engine.undo.undoAll()
        engExpect(fx.executor.openCalls == ["com.test.undo"],
                  "undo relaunches exactly what was closed", &failures)
        engExpect(!fx.engine.undo.hasActiveUndo, "undo consumed after use", &failures)
        engExpect(fx.audit.last(0).contains { $0.rail == "undo" && $0.reason == "relaunched" },
                  "audit notes undo relaunch", &failures)

        // Already-running path: undo no-ops and logs "already-running".
        fx.executor.openResult = .alreadyRunning
        fx.store.clearLastRunDays()
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.count == 2, "rule can fire again after day reset", &failures)
        fx.engine.undo.undoAll()
        engExpect(fx.audit.last(0).contains { $0.rail == "undo" && $0.reason == "already-running" },
                  "undo no-op audited already-running", &failures)
    }

    // 15. Chrome mechanism A through the engine: isolated launch, close hits
    //     EXACTLY the tracked PID, undo relaunches the isolated instance.
    do {
        let rule = engMakeRule(bundleId: "com.google.Chrome", action: "close",
                               time: "09:00", scope: "chromeProfile:Profile 2")
        let fx = engMakeFixture(rules: [rule],
                                installed: [("Google Chrome", "com.google.Chrome")],
                                start: ref.addingTimeInterval(15), running: ["com.google.Chrome"])
        let launch = fx.chrome.launchIsolated(profile: "Profile 2", using: fx.executor)
        engExpect(launch == .opened, "isolated launch accepted", &failures)
        engExpect(fx.chrome.trackedPID(profile: "Profile 2") == 4242,
                  "launched PID tracked for the profile", &failures)
        engExpect(FileManager.default.fileExists(
            atPath: fx.chrome.resolveProfileDirectory(name: "Profile 2").path),
            "profile user-data-dir created under the (overridden) root", &failures)

        fx.engine.tick()
        let chromeClose = fx.executor.closeCalls
        engExpect(chromeClose.count == 1
                      && chromeClose[0].bundleId == "com.google.Chrome"
                      && chromeClose[0].pid == 4242
                      && chromeClose[0].force == false,
                  "close targets exactly the isolated instance PID, got \(chromeClose)", &failures)

        fx.engine.undo.undoAll()
        engExpect(fx.executor.instanceCalls.count == 2,
                  "undo relaunches the isolated profile instance", &failures)
        if fx.executor.instanceCalls.count == 2 {
            let args = fx.executor.instanceCalls[1].arguments
            engExpect(args.contains { $0.hasPrefix("--user-data-dir=") }
                && args.contains { $0.hasSuffix("Profile 2") },
                "relaunch carries --user-data-dir/--profile-directory, got \(args)", &failures)
        }
    }

    // 16. ChromeProfiles unit behavior: safety refusals + mechanism detection.
    do {
        let fx = engMakeFixture(rules: [], installed: [], start: ref)
        let chrome = fx.chrome
        let ex = fx.executor

        // Never terminate a Chrome process shiibby did not launch.
        var untracked: AppExecutor.CloseResult?
        chrome.closeIsolated(profile: "Nope", force: false, using: ex) { untracked = $0 }
        let untrackedRefused: Bool
        if case .failed = untracked { untrackedRefused = true } else { untrackedRefused = false }
        engExpect(untrackedRefused, "untracked profile close refused, got \(String(describing: untracked))", &failures)
        engExpect(ex.closeCalls.isEmpty, "refusal spawned no terminate", &failures)

        // Tracked but dead → notRunning, then untracked.
        _ = chrome.launchIsolated(profile: "Dead", using: ex)
        ex.alivePids.removeAll()
        var dead: AppExecutor.CloseResult?
        chrome.closeIsolated(profile: "Dead", force: false, using: ex) { dead = $0 }
        engExpect(dead == .notRunning, "dead isolated instance → notRunning, got \(String(describing: dead))", &failures)
        engExpect(chrome.trackedPID(profile: "Dead") == nil, "dead instance untracked", &failures)

        // Mechanism detection + labels.
        engExpect(ChromeProfiles.detectMechanism(chromeInstalled: true) == .isolatedInstance,
                  "Chrome installed → mechanism A", &failures)
        engExpect(ChromeProfiles.detectMechanism(chromeInstalled: false) == .windowSweepBeta,
                  "Chrome missing → mechanism B (beta)", &failures)
        engExpect(ChromeProfiles.mechanismLabel(.isolatedInstance).contains("A")
                  && ChromeProfiles.mechanismLabel(.windowSweepBeta).lowercased().contains("beta"),
                  "mechanism labels identify A and beta-B", &failures)

        // Sanitization keeps names path-safe without mangling readable ones.
        engExpect(ChromeProfiles.sanitizeProfileName("Profile 2") == "Profile 2",
                  "readable profile names preserved", &failures)
        engExpect(!ChromeProfiles.sanitizeProfileName("../../etc").contains("/"),
                  "path separators neutralized", &failures)
        engExpect(ChromeProfiles.sanitizeProfileName("") == "profile",
                  "empty name falls back", &failures)

        // Mechanism B sweep is read-only detection; must not crash.
        _ = ChromeProfiles.sweepWindows(titlePatterns: ["shiibby-test-no-such-title"])
        engExpect(true, "window sweep smoke (no crash)", &failures)
    }

    // 17. UndoBar logic: countdown, consumption, expiry, ordering.
    do {
        var t = ref
        let bar = UndoBar(nowProvider: { t })
        var relaunched: [String] = []
        let e1 = bar.offer(bundleId: "a", displayName: "A") { relaunched.append("a") }
        t = t.addingTimeInterval(30)
        let e2 = bar.offer(bundleId: "b", displayName: "B") { relaunched.append("b") }
        engExpect(bar.activeEntries().count == 2, "two active undo entries", &failures)
        engExpect(bar.remainingSeconds() == 30, "countdown from the oldest entry, got \(String(describing: bar.remainingSeconds()))", &failures)

        engExpect(bar.undo(entryId: e1.id), "undo within window succeeds", &failures)
        engExpect(relaunched == ["a"], "undo relaunches its own target", &failures)
        engExpect(bar.activeEntries().count == 1, "entry consumed", &failures)

        t = t.addingTimeInterval(61)   // e2 now past its own 60 s window
        engExpect(!bar.undo(entryId: e2.id), "expired undo refused", &failures)
        engExpect(relaunched == ["a"], "expired undo does not relaunch", &failures)

        let e3 = bar.offer(bundleId: "c", displayName: "C") { relaunched.append("c") }
        let e4 = bar.offer(bundleId: "d", displayName: "D") { relaunched.append("d") }
        let undone = bar.undoAll()
        engExpect(undone.map { $0.bundleId } == ["c", "d"], "undoAll relaunches in order", &failures)
        engExpect(relaunched == ["a", "c", "d"], "relaunch order recorded", &failures)
        engExpect(!bar.hasActiveUndo, "window cleared", &failures)
        _ = (e3, e4)

        // Prune: expired entries disappear on prune.
        t = t.addingTimeInterval(61)
        bar.pruneExpired()
        engExpect(bar.entries.isEmpty && !bar.hasActiveUndo, "pruneExpired drops stale entries", &failures)
    }

    // 18. upcomingFireTimes: ascending, weekday-aware, excludes ran-today and
    //     disabled rules.
    do {
        let ruleA = engMakeRule(bundleId: "com.test.a", action: "open", time: "09:00")
        let ruleB = engMakeRule(bundleId: "com.test.b", action: "close", time: "18:00")
        let ruleC = engMakeRule(bundleId: "com.test.c", action: "open", time: "12:00", enabled: false)
        let fx = engMakeFixture(rules: [ruleA, ruleB, ruleC], installed: [], start: ref)
        fx.store.markFired(ruleId: ruleA.id, day: refDayKey)   // already ran today

        let upcoming = fx.engine.upcomingFireTimes()
        engExpect(upcoming.count == 2, "two upcoming fire times (A ran today → tomorrow), got \(upcoming.count)", &failures)
        if upcoming.count == 2 {
            engExpect(upcoming[0].rule.id == ruleB.id, "soonest is B at 18:00 today", &failures)
            engExpect(upcoming[0].fireDate == cal.date(byAdding: .hour, value: 9, to: ref),
                  "B fires today 18:00", &failures)
            engExpect(upcoming[1].rule.id == ruleA.id, "then A tomorrow 09:00", &failures)
            engExpect(upcoming[1].fireDate == cal.date(byAdding: .day, value: 1, to: ref),
                  "A's next slot is tomorrow", &failures)
        }
    }

    // 19. parseTime edge cases.
    do {
        engExpect(ScheduleEngine.parseTime("09:00")?.0 == 9 && ScheduleEngine.parseTime("09:00")?.1 == 0,
                  "parseTime 09:00", &failures)
        engExpect(ScheduleEngine.parseTime("24:00") == nil, "hour 24 rejected", &failures)
        engExpect(ScheduleEngine.parseTime("09:60") == nil, "minute 60 rejected", &failures)
        engExpect(ScheduleEngine.parseTime("abc") == nil, "garbage rejected", &failures)
        engExpect(ScheduleEngine.parseTime("") == nil, "empty rejected", &failures)
    }

    // 20. start() ticks immediately (then stop() — the runloop never runs in
    //     tests, so the repeating timer is inert here).
    do {
        let rule = engMakeRule(bundleId: "com.test.startup", action: "open", time: "09:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Startup", "com.test.startup")],
                                start: ref.addingTimeInterval(15))
        fx.engine.start()
        engExpect(fx.executor.openCalls.count == 1, "start() evaluates immediately", &failures)
        fx.engine.stop()
    }

    // 21. A meeting far longer than the catch-up window only delays the close.
    do {
        let rule = engMakeRule(bundleId: "com.test.long", action: "close")
        let fx = engMakeFixture(rules: [rule], installed: [("Long", "com.test.long")],
                                start: ref.addingTimeInterval(15), running: ["com.test.long"])
        fx.engine.meetingActiveProvider = { true }
        fx.engine.tick()
        for minute in 1...90 {
            fx.clock.now = ref.addingTimeInterval(TimeInterval(minute * 60))
            fx.engine.recheckDeferred()
        }
        engExpect(fx.executor.closeCalls.isEmpty, "90 min meeting → still held", &failures)
        // Typing right after the meeting gets its full cap, not the meeting's time.
        fx.engine.meetingActiveProvider = { false }
        fx.engine.typingProvider = { true }
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.isEmpty, "meeting time doesn't use up the typing cap", &failures)
        fx.engine.typingProvider = { false }
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.count == 1, "long meeting over → close proceeds", &failures)
        engExpect(!fx.audit.last(0).contains { $0.reason == "missed-during-sleep" },
                  "long meeting is not logged as missed", &failures)
    }

    // 22. Sleeping through a hold still counts as missed; a hold never leaks
    //     into the next day.
    do {
        let rule = engMakeRule(bundleId: "com.test.sleep", action: "close")
        let fx = engMakeFixture(rules: [rule], installed: [("Sleep", "com.test.sleep")],
                                start: ref.addingTimeInterval(15), running: ["com.test.sleep"])
        fx.engine.typingProvider = { true }
        fx.engine.tick()
        fx.clock.now = ref.addingTimeInterval(3 * 3600)
        fx.engine.typingProvider = { false }
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.isEmpty, "slept 3 h mid-hold → skipped", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "missed-during-sleep" },
                  "slept mid-hold → audited as missed", &failures)

        let fy = engMakeFixture(rules: [rule], installed: [("Sleep", "com.test.sleep")],
                                start: ref.addingTimeInterval(15), running: ["com.test.sleep"])
        fy.engine.typingProvider = { true }
        fy.engine.tick()
        fy.clock.now = ref.addingTimeInterval(86400 + 15)
        fy.engine.tick()
        engExpect(fy.executor.closeCalls.isEmpty, "next day: typing still defers", &failures)
        engExpect(fy.audit.last(0).contains { $0.reason == "deferral-expired" },
                  "yesterday's hold audited as expired", &failures)
    }

    // 23. Save dialog: held, retried after the backoff, day consumed on success.
    do {
        let rule = engMakeRule(bundleId: "com.test.dialog", action: "close")
        // catchUpMinutes 0 must not break the hold either.
        let fx = engMakeFixture(rules: [rule], installed: [("Dialog", "com.test.dialog")],
                                start: ref, running: ["com.test.dialog"], catchUpMinutes: 0)
        fx.executor.closeResult = .deferredBlockedByDialog
        fx.engine.tick()
        func advance(_ seconds: TimeInterval) {
            var left = seconds
            while left > 0 {
                fx.clock.now += 30
                fx.engine.recheckDeferred()
                left -= 30
            }
        }
        advance(240)
        engExpect(fx.executor.closeCalls.count == 1, "no retry before the backoff", &failures)
        fx.executor.closeResult = .closed
        advance(60)
        engExpect(fx.executor.closeCalls.count == 2, "retried after the backoff", &failures)
        engExpect(fx.store.lastRunDay(ruleId: rule.id) != nil, "successful retry consumes the day", &failures)
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.count == 2, "no further attempts", &failures)
    }

    // 24. Save dialog never answered: bounded retries, then give up for today.
    do {
        let rule = engMakeRule(bundleId: "com.test.stuck", action: "close")
        let fx = engMakeFixture(rules: [rule], installed: [("Stuck", "com.test.stuck")],
                                start: ref, running: ["com.test.stuck"])
        fx.executor.closeResult = .deferredBlockedByDialog
        for _ in 0..<120 {
            fx.engine.tick()
            fx.clock.now += 30
        }
        engExpect(fx.executor.closeCalls.count == 1 + ScheduleEngine.maxBlockedRetries,
                  "bounded retries, got \(fx.executor.closeCalls.count)", &failures)
        engExpect(fx.audit.last(0).contains { $0.reason == "blocked-gave-up" }, "give-up audited", &failures)
    }

    // 25. Default Chrome profile pair works with the main Chrome running:
    //     open launches the isolated instance (once), close closes exactly it.
    do {
        let chromeId = ChromeProfiles.chromeBundleId
        var rules = Settings.defaultSettings.rules.filter { $0.bundleId == chromeId }
        for i in rules.indices { rules[i].enabled = true }
        let fx = engMakeFixture(rules: rules, installed: [("Google Chrome", chromeId)],
                                start: ref.addingTimeInterval(15), running: [chromeId])
        fx.engine.tick()
        engExpect(fx.executor.instanceCalls.count == 1, "profile opens beside main Chrome", &failures)
        let pid = fx.chrome.trackedPID(profile: "Profile 2")
        fx.clock.now = ref.addingTimeInterval(9.5 * 3600 + 15)
        fx.engine.tick()
        engExpect(pid != nil && fx.executor.closeCalls.map { $0.pid } == [pid],
                  "close targets exactly the isolated instance", &failures)

        let open = engMakeRule(bundleId: chromeId, action: "open", scope: "chromeProfile:P")
        let fy = engMakeFixture(rules: [open], installed: [("Google Chrome", chromeId)],
                                start: ref.addingTimeInterval(15))
        fy.chrome.launchIsolated(profile: "P", using: fy.executor)
        fy.engine.tick()
        engExpect(fy.executor.instanceCalls.count == 1, "already-open profile isn't launched twice", &failures)
    }

    // 26. A close in its grace period: ticks neither repeat it nor consume the
    //     day, and undo / audit wait for the real outcome.
    do {
        let rule = engMakeRule(bundleId: "com.test.slow", action: "close")
        let fx = engMakeFixture(rules: [rule], installed: [("Slow", "com.test.slow")],
                                start: ref, running: ["com.test.slow"])
        fx.executor.holdCloses = true
        fx.engine.tick()
        fx.clock.now += 5
        fx.engine.tick()
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.count == 1, "pending close isn't sent again", &failures)
        engExpect(fx.store.lastRunDay(ruleId: rule.id) == nil, "pending close doesn't consume the day", &failures)
        engExpect(fx.engine.undo.activeEntries().isEmpty, "no undo before the app closed", &failures)

        fx.executor.finishClose(.deferredBlockedByDialog)
        fx.clock.now += 200
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.count == 1, "late 'blocked' result starts the backoff", &failures)
        fx.clock.now += 50
        fx.engine.tick()
        fx.clock.now += 50
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.count == 2, "retried after the backoff", &failures)
        fx.executor.finishClose(.closed)
        engExpect(fx.store.lastRunDay(ruleId: rule.id) != nil, "late 'closed' result consumes the day", &failures)
        engExpect(fx.engine.undo.activeEntries().count == 1, "undo offered once closed", &failures)
        fx.engine.stop()
    }

    // MARK: F2 — switching a rule on, or editing it, after today's time

    /// The fixture's store starts from explicit settings; these tests need the
    /// store to see the fake clock, and to survive an app restart.
    func makeArmingEngine(_ fx: EngFixture, store: RuleStore) -> ScheduleEngine {
        ScheduleEngine(store: store, catalog: fx.catalog, executor: fx.executor,
                       chrome: fx.chrome, audit: fx.audit, clock: fx.clock)
    }
    func reasons(_ fx: EngFixture) -> [String] { fx.audit.last(0).map(\.reason) }

    // 27. Enabled 5 min late, or 3 h late: silent today (also after a restart),
    //     day not consumed, fires tomorrow.
    for late in [5.0 * 60, 3.0 * 3600] as [TimeInterval] {
        let rule = engMakeRule(bundleId: "com.test.arm", action: "close", enabled: false)
        let fx = engMakeFixture(rules: [rule], installed: [("Arm", "com.test.arm")],
                                start: ref.addingTimeInterval(late), running: ["com.test.arm"])
        let store = RuleStore(settings: fx.store.settings, url: fx.store.url, now: { fx.clock.now })
        // The way the settings window saves it.
        var edited = store.settings
        edited.rules[0].enabled = true
        try? store.replace(Settings.mergedForSave(edited, engineState: store.settings))
        let engine = makeArmingEngine(fx, store: store)
        engine.tick()
        fx.clock.now += 60
        engine.tick()
        let restarted = makeArmingEngine(fx, store: RuleStore(url: store.url, now: { fx.clock.now }))
        restarted.tick()
        engExpect(fx.executor.closeCalls.isEmpty, "enabled \(Int(late)) s late → doesn't fire today", &failures)
        engExpect(!reasons(fx).contains("missed-during-sleep") && !reasons(fx).contains("ran-late"),
                  "enabled \(Int(late)) s late → neither missed nor late", &failures)
        engExpect(reasons(fx).contains("waiting-next-occurrence"), "waiting is explained in the log", &failures)
        engExpect(restarted.store.lastRunDay(ruleId: rule.id) == nil, "day not consumed", &failures)
        fx.clock.now = ref.addingTimeInterval(86400 + 15)
        restarted.tick()
        engExpect(fx.executor.closeCalls.count == 1, "fires at the next occurrence", &failures)
    }

    // 28. Time or days edited so today's slot is already past → waits; moved
    //     to later today → fires then. Unrelated saves don't re-arm.
    do {
        let rule = engMakeRule(bundleId: "com.test.edit", action: "close", time: "12:00")
        let fx = engMakeFixture(rules: [rule], installed: [("Edit", "com.test.edit")],
                                start: ref.addingTimeInterval(5 * 60), running: ["com.test.edit"])
        let store = RuleStore(settings: fx.store.settings, url: fx.store.url, now: { fx.clock.now })
        let engine = makeArmingEngine(fx, store: store)
        var edited = rule
        edited.time = "09:00"
        try? store.update(edited)
        engine.tick()
        engExpect(fx.executor.closeCalls.isEmpty, "time moved into the past → waits", &failures)
        edited.time = "09:10"
        try? store.update(edited)
        fx.clock.now = ref.addingTimeInterval(10 * 60 + 15)
        engine.tick()
        engExpect(fx.executor.closeCalls.count == 1, "time moved to later today → fires then", &failures)

        let other = engMakeRule(bundleId: "com.test.edit", action: "close",
                                days: [refWeekday % 7 + 1], time: "09:00")
        try? store.add(other)
        var today = other
        today.days = [refWeekday]
        try? store.update(today)
        engine.tick()
        engExpect(fx.executor.closeCalls.count == 1, "days edited to include today → waits", &failures)

        let armed = store.armedAt(ruleId: today.id)
        fx.clock.now += 120
        try? store.setSchedulePaused(false)
        engExpect(armed != nil && store.armedAt(ruleId: today.id) == armed, "unrelated save doesn't re-arm", &failures)
    }

    // 29. Genuine catch-up still works for a rule enabled earlier: across a
    //     restart, within the window → late; beyond → missed.
    for (minutes, runs) in [(5.0, true), (30.0, false)] {
        let rule = engMakeRule(bundleId: "com.test.wake", action: "close", enabled: false)
        let fx = engMakeFixture(rules: [rule], installed: [("Wake", "com.test.wake")],
                                start: ref.addingTimeInterval(-3600), running: ["com.test.wake"])
        try? RuleStore(settings: fx.store.settings, url: fx.store.url, now: { fx.clock.now })
            .setEnabled(true, for: rule.id)
        fx.clock.now = ref.addingTimeInterval(minutes * 60)
        makeArmingEngine(fx, store: RuleStore(url: fx.store.url, now: { fx.clock.now })).tick()
        engExpect(fx.executor.closeCalls.count == (runs ? 1 : 0), "restart \(minutes) min late: runs=\(runs)", &failures)
        engExpect(reasons(fx).contains(runs ? "ran-late" : "missed-during-sleep"),
                  "restart \(minutes) min late is audited", &failures)
    }

    // 30. Enabled while the clock was wrongly in the future: not silenced
    //     until that date.
    do {
        let rule = engMakeRule(bundleId: "com.test.clock", action: "close", enabled: false)
        let fx = engMakeFixture(rules: [rule], installed: [("Clock", "com.test.clock")],
                                start: ref.addingTimeInterval(400 * 86400), running: ["com.test.clock"])
        let store = RuleStore(settings: fx.store.settings, url: fx.store.url, now: { fx.clock.now })
        try? store.setEnabled(true, for: rule.id)
        let engine = makeArmingEngine(fx, store: store)
        fx.clock.now = ref.addingTimeInterval(60)
        engine.tick()
        engExpect(fx.executor.closeCalls.isEmpty, "clock moved back → waits today", &failures)
        fx.clock.now = ref.addingTimeInterval(86400 + 15)
        engine.tick()
        engExpect(fx.executor.closeCalls.count == 1, "clock moved back → fires the next day", &failures)
    }

    // 31. A held rule moved to later today is neither missed nor closed early.
    do {
        let rule = engMakeRule(bundleId: "com.test.heldedit", action: "close")
        let fx = engMakeFixture(rules: [rule], installed: [("Held", "com.test.heldedit")],
                                start: ref.addingTimeInterval(15), running: ["com.test.heldedit"])
        fx.engine.typingProvider = { true }
        fx.engine.tick()
        var later = rule
        later.time = "11:00"
        try? fx.store.replace({ var s = fx.store.settings; s.rules = [later]; return s }())
        // The fixture's store uses the real clock; pin the edit to the fake one.
        fx.store.rearm(ruleId: rule.id, at: fx.clock.now)
        fx.engine.recheckDeferred()
        fx.engine.typingProvider = { false }
        fx.clock.now = ref.addingTimeInterval(2 * 3600 + 15)
        fx.engine.tick()
        engExpect(fx.executor.closeCalls.count == 1 && !reasons(fx).contains("missed-during-sleep"),
                  "held rule moved later fires at its new time", &failures)
    }

    // MARK: F10 — warning before closing at the typing cap

    func makeCapped() -> (EngFixture, Rule, () -> [[String]]) {
        let rule = engMakeRule(bundleId: "com.test.warn", action: "close", maxDefer: 4)
        let fx = engMakeFixture(rules: [rule], installed: [("Warn", "com.test.warn")],
                                start: ref.addingTimeInterval(15), running: ["com.test.warn"])
        var shown: [[String]] = []
        fx.engine.onCloseWarningsChange = { shown.append($0.map(\.bundleId)) }
        fx.engine.typingProvider = { true }
        fx.engine.tick()
        fx.clock.now += 4
        fx.engine.recheckDeferred()
        return (fx, rule, { shown })
    }

    // 32. Shown at the cap, full 10 s even if typing stops, then taken down.
    do {
        let (fx, _, shown) = makeCapped()
        engExpect(shown() == [["com.test.warn"]], "warning shown at the cap, got \(shown())", &failures)
        engExpect(reasons(fx).contains("close-warning"), "warning audited", &failures)
        fx.engine.typingProvider = { false }
        for _ in 0..<4 { fx.clock.now += 2; fx.engine.recheckDeferred() }
        engExpect(fx.executor.closeCalls.isEmpty, "no close within the 10 s", &failures)
        fx.clock.now += 2
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.count == 1, "closes once the warning is over", &failures)
        engExpect(shown().last == [], "warning taken down", &failures)
    }

    // 33. Switching the rule off, pausing, or a meeting calls it off; a pause
    //     doesn't let the old warning count later.
    do {
        let (fx, rule, shown) = makeCapped()
        try? fx.store.setEnabled(false, for: rule.id)
        fx.clock.now += 12
        fx.engine.recheckDeferred()
        engExpect(fx.executor.closeCalls.isEmpty && shown().last == [], "rule switched off → no close", &failures)

        let (fy, _, shownY) = makeCapped()
        fy.engine.setPaused(true)
        engExpect(shownY().last == [], "pause takes the warning down", &failures)
        fy.clock.now += 60
        fy.engine.tick()
        fy.engine.setPaused(false)
        fy.engine.tick()
        engExpect(fy.executor.closeCalls.isEmpty, "after a pause the user is warned again first", &failures)

        let (fz, _, shownZ) = makeCapped()
        fz.engine.meetingActiveProvider = { true }
        fz.clock.now += 12
        fz.engine.recheckDeferred()
        engExpect(fz.executor.closeCalls.isEmpty && shownZ().last == [], "meeting starts → held, warning down", &failures)
    }

    // 34. F3: when the meeting guard passes only because meetings can't be
    //     detected, the log says so; guard-off rules and real passes don't.
    for (protection, guarded, want) in [
        (MeetingProtection.missingPermission, true, "meeting-detection-no-permission"),
        (.off, true, "meeting-detection-off"),
        (.on, true, ""), (.missingPermission, false, ""),
    ] {
        let rule = engMakeRule(bundleId: "com.test.guard", action: "close", meetingGuard: guarded)
        let fx = engMakeFixture(rules: [rule], installed: [("Guard", "com.test.guard")],
                                start: ref.addingTimeInterval(15), running: ["com.test.guard"])
        fx.engine.meetingProtectionProvider = { protection }
        fx.engine.tick()
        let entry = fx.audit.last(0).first { $0.rail == "meeting" }
        engExpect(entry?.outcome == "pass" && entry?.reason == want,
                  "\(protection), guard \(guarded) → \"\(want)\", got \(String(describing: entry?.reason))", &failures)
        engExpect(fx.executor.closeCalls.count == 1, "unavailable detection passes, not blocks", &failures)
    }

    // MARK: F9 — Chrome tracking across a restart

    /// Launch "P", then hand back a new ChromeProfiles as after a restart.
    func relaunched(_ fx: EngFixture) -> ChromeProfiles {
        fx.chrome.launchIsolated(profile: "P", using: fx.executor)
        return ChromeProfiles(appSupportDir: fx.tempDir, inspector: fx.executor)
    }
    func close(_ chrome: ChromeProfiles, _ fx: EngFixture) -> AppExecutor.CloseResult? {
        var out: AppExecutor.CloseResult?
        chrome.closeIsolated(profile: "P", force: true, using: fx.executor) { out = $0 }
        return out
    }

    // 35. All three match → re-adopted, not opened twice, closed exactly.
    do {
        let fx = engMakeFixture(rules: [], installed: [], start: ref)
        let chrome = relaunched(fx)
        engExpect(chrome.isolatedInstanceRunning(profile: "P", using: fx.executor), "re-adopted after restart", &failures)
        engExpect(close(chrome, fx) == .closed && fx.executor.closeCalls.map(\.pid) == [4242],
                  "re-adopted instance is closed by its own PID", &failures)
        engExpect(ChromeProfiles(appSupportDir: fx.tempDir, inspector: fx.executor).trackedPID(profile: "P") == nil,
                  "closed instance is forgotten on disk too", &failures)
    }

    // 36. Any mismatch → never closed, even with force: a reused PID that is
    //     now the main Chrome, another start time, another folder, two
    //     folders, or a process that can't be inspected.
    do {
        let mainChrome = ["Google Chrome"]
        for (name, change) in [
            ("main Chrome reusing the PID", { ProcessIdentity(startTime: 1, arguments: mainChrome) }),
            ("same start, no data dir", { ProcessIdentity(startTime: 4_242_000, arguments: mainChrome) }),
            ("other start time", { nil }),
            ("other data dir", { ProcessIdentity(startTime: 4_242_000, arguments: ["Chrome", "--user-data-dir=/other"]) }),
            ("uninspectable", { nil }),
        ] as [(String, () -> ProcessIdentity?)] {
            for restarted in [true, false] {   // the same check guards a running session
                let fx = engMakeFixture(rules: [], installed: [], start: ref)
                let after = relaunched(fx)
                let chrome = restarted ? after : fx.chrome
                if name == "other start time" {
                    let args = fx.executor.identities[4242]!.arguments
                    fx.executor.identities[4242] = ProcessIdentity(startTime: 7, arguments: args)
                } else {
                    fx.executor.identities[4242] = change()
                }
                engExpect(!chrome.isolatedInstanceRunning(profile: "P", using: fx.executor), "\(name): not adopted", &failures)
                let result = close(chrome, fx)
                engExpect(fx.executor.closeCalls.isEmpty && result != .closed && result != nil,
                          "\(name): never closed (restarted \(restarted)), got \(String(describing: result))", &failures)
            }
        }
    }

    // 37. Chrome handing the launch to another process, or a damaged tracking
    //     file, leaves nothing to close.
    do {
        let fx = engMakeFixture(rules: [], installed: [], start: ref)
        final class Blind: ProcessInspecting {
            func identity(of pid: pid_t) -> ProcessIdentity? { ProcessIdentity(startTime: 1, arguments: ["Google Chrome"]) }
        }
        let chrome = ChromeProfiles(appSupportDir: fx.tempDir, inspector: Blind())
        chrome.launchIsolated(profile: "P", using: fx.executor)
        engExpect(chrome.trackedPID(profile: "P") == nil, "unverified launch isn't tracked", &failures)

        _ = relaunched(fx)
        try? Data("{".utf8).write(to: fx.tempDir.appendingPathComponent("chrome-instances.json"))
        let damaged = ChromeProfiles(appSupportDir: fx.tempDir, inspector: fx.executor)
        _ = close(damaged, fx)
        engExpect(fx.executor.closeCalls.isEmpty, "damaged tracking file → nothing closed", &failures)
    }

    // 38. The real inspector reads a real process (a child of this test).
    do {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "read x", "sh", "--user-data-dir=/tmp/a b"]
        let input = Pipe()
        child.standardInput = input
        let before = Date()
        try? child.run()
        let inspector = SystemProcessInspector()
        let identity = inspector.identity(of: child.processIdentifier)
        engExpect(identity?.arguments == ["/bin/sh", "-c", "read x", "sh", "--user-data-dir=/tmp/a b"],
                  "arguments read exactly, got \(String(describing: identity?.arguments))", &failures)
        engExpect(abs(Double(identity?.startTime ?? 0) / 1_000_000 - before.timeIntervalSince1970) < 5,
                  "start time is the launch time", &failures)
        engExpect(inspector.identity(of: child.processIdentifier) == identity, "identity is stable", &failures)
        try? input.fileHandleForWriting.close()
        child.waitUntilExit()
        engExpect(inspector.identity(of: child.processIdentifier) == nil, "exited process has no identity", &failures)
    }

    EngTempRegistry.cleanup()
    return failures
}