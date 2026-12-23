import Foundation

// MARK: - Clock seam

/// Injected wall clock so the engine is deterministic in tests
/// (requirement: "~30 s tick, injected clock protocol").
protocol ScheduleClock {
    var now: Date { get }
}

struct SystemClock: ScheduleClock {
    var now: Date { Date() }
}

// MARK: - Schedule engine

/// Wall-clock driven rule engine (plan.md 3.4, REQ-SCH-01..04):
/// - Timer on the main runloop, ~30 s tick (plus a 2 s recheck timer while
///   any rule is deferred for typing/meeting);
/// - per-rule idempotence: a rule fires at most once per local day, tracked
///   via `Settings.ruleLastRunDay` (key = rule.id.uuidString,
///   value = "yyyy-MM-dd");
/// - missed-run policy: fire time passed while asleep/off → within
///   `Settings.catchUpMinutes` run late (audit `ran-late`), beyond it skip
///   (audit `missed-during-sleep`) and consume the day;
/// - pause/resume via `Settings.schedulePaused`;
/// - upcoming fire times exposed for the menu-bar "Focus session" submenu;
/// - **no AppKit**: the engine never touches UI — everything flows through
///   the injected executor protocol, registries, and audit log.
final class ScheduleEngine {
    static let tickInterval: TimeInterval = 30
    static let recheckInterval: TimeInterval = 2

    let store: RuleStore
    let catalog: AppCatalog
    let registry: ActionRegistry
    var executor: AppExecuting
    let chrome: ChromeProfiles
    let audit: AuditLog
    let undo: UndoBar
    let clock: ScheduleClock

    /// Phase 3 stubs (return false); the app layer or a later meeting
    /// module replaces them. Both are injected closures — no AppKit here.
    var meetingActiveProvider: () -> Bool = { false }
    var meetingProtectionProvider: () -> MeetingProtection = { .on }
    var typingProvider: () -> Bool = { false }

    private let railsOverride: SafetyRails?
    private var tickTimer: Timer?
    private var recheckTimer: Timer?
    /// While a deferral is live, `lastSeen` moves every recheck; a gap longer
    /// than this (or the catch-up window) means the Mac slept through it.
    static let deferralGapFloor: TimeInterval = 60
    /// Save-dialog retries: wait between attempts, and give up for the day
    /// after this many retries (each attempt re-sends the quit request).
    static let blockedRetryInterval: TimeInterval = 300
    static let maxBlockedRetries = 3
    /// How long the user is warned before a close they are typing through.
    static let closeWarningSeconds: TimeInterval = 10

    /// Rules whose close warning should be on screen right now (REQ-SCH-07).
    /// Called only when the set changes; empty = take the warning down.
    var onCloseWarningsChange: (([Rule]) -> Void)?
    private var shownWarnings: Set<UUID> = []

    /// A rule that reached its fire time today but is being held.
    private struct Deferral {
        let day: String             // local day the held run belongs to
        var reason: String          // last audited reason (spam control)
        var lastSeen: Date
        var typingSince: Date?      // typing cap counts typing time only
        var retryAt: Date?          // save-dialog backoff
        var blockedAttempts = 0
        var closesAt: Date?         // close warning on screen until then
    }
    private var deferrals: [UUID: Deferral] = [:]
    /// Rules whose action is still running (a close waiting out its grace
    /// period); ticks leave them alone until it completes.
    private var inFlight: Set<UUID> = []
    /// ruleIds paused because their target app is missing (REQ-SCH-14);
    /// auto-resume when the app reappears. NOT consumed for the day.
    private var pausedMissingApp: Set<UUID> = []
    /// Fire time already audited as "waiting-next-occurrence", per rule.
    private var notedWaiting: [UUID: Date] = [:]
    private var tickCount = 0

    private let calendar = Calendar.current
    private let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    init(store: RuleStore,
         catalog: AppCatalog,
         registry: ActionRegistry = .makeDefault(),
         executor: AppExecuting,
         chrome: ChromeProfiles = ChromeProfiles(),
         audit: AuditLog,
         undo: UndoBar = UndoBar(),
         clock: ScheduleClock = SystemClock(),
         rails: SafetyRails? = nil) {
        self.store = store
        self.catalog = catalog
        self.registry = registry
        self.executor = executor
        self.chrome = chrome
        self.audit = audit
        self.undo = undo
        self.clock = clock
        self.railsOverride = rails
        // Defense in depth: the executor refuses protected bundle ids even
        // if some caller bypasses SafetyRails (rail 2).
        self.executor.protectionCheck = { [store] bundleId in
            SafetyRails.mergedProtectedBundleIds(store.settings.protectedBundleIds).contains(bundleId)
        }
    }

    /// Rails with signals wired to the live catalog + executor and the
    /// injected meeting/typing providers. Rebuilt per access so provider
    /// swaps take effect immediately; tests may inject their own via `rails`.
    var rails: SafetyRails {
        if let override = railsOverride { return override }
        let cat = catalog
        let ex = executor
        let meeting = meetingActiveProvider
        let protection = meetingProtectionProvider
        let typing = typingProvider
        let chrome = self.chrome
        let registry = self.registry
        return SafetyRails(signals: RailSignals(
            isInstalled: { bundleId in cat.isInstalled(bundleId: bundleId) },
            isRunning: { bundleId in ex.isRunning(bundleId: bundleId) },
            meetingActive: { meeting() },
            meetingProtection: { protection() },
            isUserTyping: { typing() },
            isolatedInstanceRunning: { rule in
                guard case .chromeProfile(let name) = registry.resolveScope(rule.scope) else { return nil }
                return chrome.isolatedInstanceRunning(profile: name, using: ex)
            }))
    }

    // MARK: lifecycle

    /// Start the 30 s wall-clock tick on the main runloop.
    func start() {
        stop()
        catalog.rescan()
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t
        if let notice = store.loadNotice {
            audit.append(rail: "settings", outcome: store.isReadOnly ? "skip" : "recovered",
                         reason: store.isReadOnly ? "newer-schema" : "settings-recovered",
                         action: notice.text, at: clock.now)
        }
        tick()
    }

    func stop() {
        tickTimer?.invalidate(); tickTimer = nil
        recheckTimer?.invalidate(); recheckTimer = nil
    }

    // MARK: pause / resume (Settings.schedulePaused)

    var isPaused: Bool { store.settings.schedulePaused }

    func setPaused(_ paused: Bool) {
        try? store.setSchedulePaused(paused)
        audit.append(rail: "engine", outcome: "pass",
                     reason: paused ? "paused" : "resumed",
                     action: paused ? "schedule paused by user" : "schedule resumed by user",
                     at: clock.now)
        publishWarnings()
    }

    // MARK: ticking

    /// One full evaluation pass. Public so tests drive it with a fake clock.
    func tick() {
        guard !store.isReadOnly else { return }   // settings from a newer shiibby (REQ-SYS-06)
        tickCount += 1
        // REQ-SCH-14: keep the catalog live so apps installed after launch
        // appear without a restart (also whenever some rule's target is
        // currently missing).
        if tickCount % 10 == 1
            || store.rules.contains(where: { !catalog.isInstalled(bundleId: $0.bundleId) }) {
            catalog.rescan()
        }
        resumeMissingAppRules()
        for rule in store.rules {
            evaluateRule(rule, now: clock.now)
        }
        updateRecheckTimer()
    }

    /// Fast re-evaluation of deferred rules (2 s cadence while deferrals
    /// are pending — wireframes.md §6 rail 4).
    func recheckDeferred() {
        guard !store.isReadOnly else { return }
        let now = clock.now
        for id in Array(deferrals.keys) {
            guard let rule = store.rule(id: id) else {
                deferrals.removeValue(forKey: id)
                continue
            }
            evaluateRule(rule, now: now)
        }
        updateRecheckTimer()
    }

    private func resumeMissingAppRules() {
        for id in Array(pausedMissingApp) {
            guard let rule = store.rule(id: id) else {
                pausedMissingApp.remove(id)
                continue
            }
            if catalog.isInstalled(bundleId: rule.bundleId) {
                pausedMissingApp.remove(id)
                audit.append(rail: "engine", outcome: "pass", reason: "app-resumed",
                             action: "\(rule.displayName) is installed again; rule resumed",
                             rule: rule, at: clock.now)
            }
        }
    }

    private func updateRecheckTimer() {
        publishWarnings()
        if deferrals.isEmpty {
            recheckTimer?.invalidate(); recheckTimer = nil
        } else if recheckTimer == nil {
            let t = Timer(timeInterval: Self.recheckInterval, repeats: true) { [weak self] _ in
                self?.recheckDeferred()
            }
            RunLoop.main.add(t, forMode: .common)
            recheckTimer = t
        }
    }

    private func publishWarnings() {
        let active = isPaused ? [] : store.rules.filter { deferrals[$0.id]?.closesAt != nil }
        let ids = Set(active.map(\.id))
        guard ids != shownWarnings else { return }
        shownWarnings = ids
        onCloseWarningsChange?(active)
    }

    // MARK: per-rule evaluation

    private func evaluateRule(_ rule: Rule, now: Date) {
        guard !inFlight.contains(rule.id) else { return }
        guard !store.settings.schedulePaused else { return }
        guard rule.enabled else {
            deferrals.removeValue(forKey: rule.id)
            return
        }
        guard !pausedMissingApp.contains(rule.id) else { return }

        let dayKey = dayFormatter.string(from: now)
        // A held run never leaks into the next day (its typing cap and
        // retry count would otherwise apply to a fresh fire time).
        if let held = deferrals[rule.id], held.day != dayKey {
            deferrals.removeValue(forKey: rule.id)
            audit.append(rail: "engine", outcome: "skip", reason: "deferral-expired",
                         action: "\(rule.action) \(rule.displayName) was still held at midnight; dropped",
                         rule: rule, at: now)
        }
        // Idempotence: at most one run per rule per local day (REQ-SCH-01).
        guard store.lastRunDay(ruleId: rule.id) != dayKey else { return }
        guard let fireDate = fireDateToday(rule: rule, now: now) else { return }
        guard now >= fireDate else {
            deferrals.removeValue(forKey: rule.id)   // moved later while held
            return
        }
        // Switched on or edited after today's time: wait for the next
        // occurrence. Neither late nor missed, and the day isn't consumed.
        if var armed = store.armedAt(ruleId: rule.id) {
            if armed > now {
                store.rearm(ruleId: rule.id, at: now)
                armed = now
            }
            if fireDate <= armed {
                deferrals.removeValue(forKey: rule.id)
                if notedWaiting[rule.id] != fireDate {
                    notedWaiting[rule.id] = fireDate
                    audit.append(rail: "engine", outcome: "skip", reason: "waiting-next-occurrence",
                                 action: "switched on or edited after today's \(rule.time); "
                                    + "starts from the next occurrence",
                                 rule: rule, at: now)
                }
                return
            }
        }

        // Missed-run policy: within catch-up → run late; beyond → skip.
        // A rule we are actively holding (meeting / typing / save dialog)
        // was not missed, however long the hold: only a gap in our own
        // rechecks (the Mac slept) counts against it.
        let held = deferrals[rule.id]
        let elapsed = now.timeIntervalSince(fireDate)
        let catchUp = TimeInterval(store.settings.catchUpMinutes) * 60
        let missed = held.map { now.timeIntervalSince($0.lastSeen) > max(catchUp, Self.deferralGapFloor) }
            ?? (elapsed > catchUp)
        if missed {
            deferrals.removeValue(forKey: rule.id)
            store.markFired(ruleId: rule.id, day: dayKey)
            audit.append(rail: "engine", outcome: "skip", reason: "missed-during-sleep",
                         action: "fire time \(rule.time) passed by \(Int(elapsed / 60)) min "
                            + "(catch-up window \(store.settings.catchUpMinutes) min); skipped",
                         rule: rule, at: now)
            return
        }

        // Waiting out a save dialog: stay held until the next attempt.
        if let retryAt = held?.retryAt, now < retryAt {
            deferrals[rule.id]?.lastSeen = now
            return
        }

        let deferElapsed = held?.typingSince.map { now.timeIntervalSince($0) } ?? 0
        let evaluation = rails.evaluate(rule: rule,
                                        protectedBundleIds: store.settings.protectedBundleIds,
                                        deferElapsed: deferElapsed)

        switch evaluation.verdict {
        case .execute:
            // Typing cap reached: warn first, then close. The hold is checked
            // by the recheck timer, so nothing blocks meanwhile.
            let capReached = evaluation.decisions.contains { $0.reason == "typing-cap-reached" }
            // A warning interrupted by sleep or a pause no longer counts.
            let warnedUntil = held.flatMap {
                now.timeIntervalSince($0.lastSeen) <= Self.closeWarningSeconds ? $0.closesAt : nil
            }
            if let closesAt = warnedUntil, now < closesAt {
                deferrals[rule.id]?.lastSeen = now
                return
            }
            if warnedUntil == nil && capReached {
                var next = held ?? Deferral(day: dayKey, reason: "close-warning", lastSeen: now)
                next.reason = "close-warning"
                next.lastSeen = now
                next.typingSince = next.typingSince ?? now
                next.closesAt = now.addingTimeInterval(Self.closeWarningSeconds)
                deferrals[rule.id] = next
                auditDecisions(evaluation, rule: rule, now: now)
                audit.append(rail: "engine", outcome: "defer", reason: "close-warning",
                             action: "warned: closing \(rule.displayName) in \(Int(Self.closeWarningSeconds)) s",
                             rule: rule, at: now)
                return
            }
            deferrals[rule.id]?.closesAt = nil
            auditDecisions(evaluation, rule: rule, now: now)
            if held == nil && elapsed > Self.tickInterval {
                audit.append(rail: "engine", outcome: "pass", reason: "ran-late",
                             action: "fire time \(rule.time) passed by \(Int(elapsed)) s; "
                                + "running late (within catch-up window)",
                             rule: rule, at: now)
            }
            inFlight.insert(rule.id)
            dispatch(rule: rule, now: now) { [weak self] result in
                self?.finish(rule: rule, day: dayKey, result: result)
            }

        case .skip(let reason):
            deferrals.removeValue(forKey: rule.id)
            auditDecisions(evaluation, rule: rule, now: now)
            if reason == "app-not-found" {
                // REQ-SCH-14: pause the rule; auto-resume when the app
                // reappears. The day is NOT consumed.
                pausedMissingApp.insert(rule.id)
                audit.append(rail: "engine", outcome: "skip", reason: "app-not-found",
                             action: "\(rule.displayName) not installed; rule paused until it reappears",
                             rule: rule, at: now)
            } else {
                store.markFired(ruleId: rule.id, day: dayKey)
            }

        case .defer(let reason, _):
            // Audit once per reason; later rechecks stay silent until the
            // reason changes or the verdict resolves (audit-spam control).
            if held?.reason != reason {
                auditDecisions(evaluation, rule: rule, now: now)
            }
            var next = held ?? Deferral(day: dayKey, reason: reason, lastSeen: now)
            next.reason = reason
            next.lastSeen = now
            next.retryAt = nil
            next.closesAt = nil
            next.typingSince = reason == "user-typing" ? (next.typingSince ?? now) : nil
            deferrals[rule.id] = next

        case .logOnly(let reason):
            deferrals.removeValue(forKey: rule.id)
            auditDecisions(evaluation, rule: rule, now: now)
            audit.append(rail: "engine", outcome: "log-only", reason: reason,
                         action: evaluation.intent + " (dry-run — nothing executed)",
                         rule: rule, at: now)
            store.markFired(ruleId: rule.id, day: dayKey)
        }
    }

    /// The dispatched action is done: consume the day, or keep holding a
    /// close that a save dialog blocked.
    private func finish(rule: Rule, day: String, result: ActionResult?) {
        inFlight.remove(rule.id)
        if result?.reason == "blocked-by-dialog", holdForRetry(rule: rule, day: day) {
            // day NOT consumed — retried after the backoff
        } else {
            deferrals.removeValue(forKey: rule.id)
            store.markFired(ruleId: rule.id, day: day)
        }
        updateRecheckTimer()
    }

    /// A close blocked by a save dialog stays held and is retried after a
    /// backoff. Returns false once the retries are used up.
    private func holdForRetry(rule: Rule, day: String) -> Bool {
        // The close waited out its grace period first: re-read the clock.
        let now = clock.now
        var held = deferrals[rule.id] ?? Deferral(day: day, reason: "blocked-by-dialog", lastSeen: now)
        guard held.blockedAttempts < Self.maxBlockedRetries else {
            audit.append(rail: "engine", outcome: "skip", reason: "blocked-gave-up",
                         action: "\(rule.displayName) still blocked by a dialog after "
                            + "\(Self.maxBlockedRetries) retries; giving up for today",
                         rule: rule, at: now)
            return false
        }
        held.blockedAttempts += 1
        held.reason = "blocked-by-dialog"
        held.lastSeen = now
        held.typingSince = nil
        held.retryAt = now.addingTimeInterval(Self.blockedRetryInterval)
        deferrals[rule.id] = held
        return true
    }

    private func auditDecisions(_ evaluation: RailEvaluation, rule: Rule, now: Date) {
        for d in evaluation.decisions {
            audit.append(rail: d.rail, outcome: d.outcome.rawValue, reason: d.reason,
                         action: d.detail, rule: rule, at: now)
        }
    }

    // MARK: dispatch (registry lookup — never a per-app switch)

    /// `completion` gets nil when nothing could be dispatched.
    private func dispatch(rule: Rule, now: Date, completion: @escaping (ActionResult?) -> Void) {
        guard let handler = registry.handler(for: rule.action) else {
            audit.append(rail: "engine", outcome: "skip", reason: "unknown-action",
                         action: "no handler registered for action \"\(rule.action)\"; skipped",
                         rule: rule, at: now)
            return completion(nil)
        }
        let scope = registry.resolveScope(rule.scope)
        if case .unknown(let raw) = scope {
            audit.append(rail: "engine", outcome: "skip", reason: "unknown-scope",
                         action: "no resolver for scope \"\(raw)\"; skipped",
                         rule: rule, at: now)
            return completion(nil)
        }
        let ctx = ActionContext(rule: rule, scope: scope, executor: executor,
                                chrome: chrome, now: now)
        handler.perform(ctx) { [weak self] result in
            guard let self = self else { return }
            self.audit.append(rail: "execute", outcome: result.kind.rawValue, reason: result.reason,
                              action: result.detail, rule: rule, at: self.clock.now)
            if let plan = result.undo {
                self.offerUndo(plan: plan, rule: rule)
            }
            completion(result)
        }
    }

    /// Rail 6: after any close executes, offer a 60 s undo that relaunches
    /// exactly what was closed (whole app, or the isolated Chrome profile).
    private func offerUndo(plan: UndoPlan, rule: Rule) {
        switch plan {
        case .reopenApp(let bundleId):
            undo.offer(bundleId: bundleId, displayName: rule.displayName) { [weak self] in
                guard let self = self else { return }
                let result = self.executor.open(bundleId: bundleId)
                switch result {
                case .opened:
                    self.audit.append(rail: "undo", outcome: "executed", reason: "relaunched",
                                      action: "undo relaunched \(rule.displayName)",
                                      rule: rule, at: self.clock.now)
                case .alreadyRunning:
                    self.audit.append(rail: "undo", outcome: "skip", reason: "already-running",
                                      action: "undo no-op: \(rule.displayName) already open",
                                      rule: rule, at: self.clock.now)
                case .failed(let reason):
                    self.audit.append(rail: "undo", outcome: "failed", reason: reason,
                                      action: "undo relaunch failed", rule: rule,
                                      at: self.clock.now)
                }
            }
        case .relaunchIsolatedProfile(let name):
            undo.offer(bundleId: rule.bundleId, displayName: rule.displayName) { [weak self] in
                guard let self = self else { return }
                let result = self.chrome.launchIsolated(profile: name, using: self.executor)
                if case .failed(let reason) = result {
                    self.audit.append(rail: "undo", outcome: "failed", reason: reason,
                                      action: "undo relaunch of profile \(name) failed",
                                      rule: rule, at: self.clock.now)
                } else {
                    self.audit.append(rail: "undo", outcome: "executed", reason: "relaunched-profile",
                                      action: "undo relaunched isolated profile \(name)",
                                      rule: rule, at: self.clock.now)
                }
            }
        }
    }

    // MARK: fire-time math

    /// Today's fire datetime for a rule, or nil when the weekday doesn't
    /// match / the time string is invalid.
    private func fireDateToday(rule: Rule, now: Date) -> Date? {
        guard let (hour, minute) = ScheduleEngine.parseTime(rule.time) else { return nil }
        guard rule.days.contains(calendar.component(.weekday, from: now)) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)
    }

    /// "HH:mm" → (hour, minute); nil when malformed.
    static func parseTime(_ text: String) -> (Int, Int)? {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    /// Next fire times for the menu-bar "Focus session" submenu: upcoming,
    /// ascending, respecting days + per-day idempotence.
    func upcomingFireTimes(limit: Int = 8) -> [(rule: Rule, fireDate: Date)] {
        let now = clock.now
        var out: [(rule: Rule, fireDate: Date)] = []
        for rule in store.rules where rule.enabled {
            guard let (h, m) = ScheduleEngine.parseTime(rule.time) else { continue }
            for offset in 0..<8 {
                guard let day = calendar.date(byAdding: .day, value: offset,
                                              to: calendar.startOfDay(for: now)) else { continue }
                guard rule.days.contains(calendar.component(.weekday, from: day)) else { continue }
                guard let fire = calendar.date(bySettingHour: h, minute: m, second: 0, of: day) else { continue }
                if offset == 0 {
                    if fire <= now { continue }                                   // today's slot passed
                    if store.lastRunDay(ruleId: rule.id) == dayFormatter.string(from: fire) { continue }  // already ran
                }
                out.append((rule: rule, fireDate: fire))
                break
            }
        }
        return Array(out.sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }
}