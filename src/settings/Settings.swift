import Foundation

// MARK: - App catalog entry

/// A launchable app as seen by AppCatalog / the rule-editor picker.
/// Any app installed on the machine is targetable — apps are data, not code (REQ-SCH-14).
struct AppInfo: Codable, Equatable, Hashable {
    var bundleId: String
    var displayName: String
    var isRunning: Bool
    var path: String?
}

// MARK: - Schedule rule (REQ-SCH-*)

/// One schedule rule: "<app> → <open|close> → <days> at <HH:mm>".
/// - `action` / `scope` are registry keys, never hardcoded branches (REQ-SCH-15).
/// - Decoding is tolerant: missing keys fall back to defaults so future additive
///   fields migrate old settings.json files without data loss.
struct Rule: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var bundleId: String
    var displayName: String        // snapshot for UI/audit; bundleId is the source of truth
    var action: String             // ActionRegistry key — v1: "open" | "close"
    var days: [Int]                // Calendar weekdays: 1 = Sunday ... 7 = Saturday
    var time: String               // "HH:mm", 24-hour, local timezone
    var scope: String              // ScopeResolver key — v1: "wholeApp" | "chromeProfile:<name>"
    var enabled: Bool = false      // conservative default: example rules ship disabled
    var force: Bool = false        // opt-in kill after grace period (close rules only)
    var maxDefer: Int = 300        // typing-deferral cap, seconds (rail 4)
    var typingDefer: Bool = true   // per-rule rail 4 toggle
    var meetingGuard: Bool = true  // per-rule rail 5 toggle
    var dryRun: Bool = false       // rail 7

    // MARK: day helpers

    static let allDays = [1, 2, 3, 4, 5, 6, 7]
    static let weekdayDays = [2, 3, 4, 5, 6]
    private static let dayNames = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    static func daysDaily() -> [Int] { allDays }
    static func daysWeekdays() -> [Int] { weekdayDays }

    var daysLabel: String {
        let sorted = days.sorted()
        if sorted == Rule.allDays { return "daily" }
        if sorted == Rule.weekdayDays { return "Mon–Fri" }
        return sorted.map { Rule.dayNames[$0] }.joined(separator: ", ")
    }

    // MARK: init

    init(id: UUID = UUID(), bundleId: String, displayName: String, action: String,
         days: [Int], time: String, scope: String = "wholeApp", enabled: Bool = false,
         force: Bool = false, maxDefer: Int = 300, typingDefer: Bool = true,
         meetingGuard: Bool = true, dryRun: Bool = false) {
        self.id = id
        self.bundleId = bundleId
        self.displayName = displayName
        self.action = action
        self.days = days
        self.time = time
        self.scope = scope
        self.enabled = enabled
        self.force = force
        self.maxDefer = maxDefer
        self.typingDefer = typingDefer
        self.meetingGuard = meetingGuard
        self.dryRun = dryRun
    }

    // MARK: Codable (tolerant — additive migrations, REQ-SCH-15)

    private enum CodingKeys: String, CodingKey {
        case id, bundleId, displayName, action, days, time, scope
        case enabled, force, maxDefer, typingDefer, meetingGuard, dryRun
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        bundleId = try c.decode(String.self, forKey: .bundleId)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? bundleId
        action = try c.decodeIfPresent(String.self, forKey: .action) ?? "close"
        days = try c.decodeIfPresent([Int].self, forKey: .days) ?? Rule.allDays
        time = try c.decodeIfPresent(String.self, forKey: .time) ?? "09:00"
        scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? "wholeApp"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        force = try c.decodeIfPresent(Bool.self, forKey: .force) ?? false
        maxDefer = try c.decodeIfPresent(Int.self, forKey: .maxDefer) ?? 300
        typingDefer = try c.decodeIfPresent(Bool.self, forKey: .typingDefer) ?? true
        meetingGuard = try c.decodeIfPresent(Bool.self, forKey: .meetingGuard) ?? true
        dryRun = try c.decodeIfPresent(Bool.self, forKey: .dryRun) ?? false

        // A rule that could never fire (or would crash the day label) is
        // malformed too: report it instead of keeping it silently dead.
        func reject(_ key: CodingKeys) -> DecodingError {
            .dataCorruptedError(forKey: key, in: c, debugDescription: "out of range")
        }
        if bundleId.isEmpty { throw reject(.bundleId) }
        if ScheduleEngine.parseTime(time) == nil { throw reject(.time) }
        if !days.allSatisfy(Rule.allDays.contains) { throw reject(.days) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(bundleId, forKey: .bundleId)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(action, forKey: .action)
        try c.encode(days, forKey: .days)
        try c.encode(time, forKey: .time)
        try c.encode(scope, forKey: .scope)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(force, forKey: .force)
        try c.encode(maxDefer, forKey: .maxDefer)
        try c.encode(typingDefer, forKey: .typingDefer)
        try c.encode(meetingGuard, forKey: .meetingGuard)
        try c.encode(dryRun, forKey: .dryRun)
    }
}

// MARK: - Chat provider config (REQ-CHAT-*)

/// Per-provider settings. `extras` keeps provider-specific knobs out of the
/// schema (e.g. "apiKey", "binary", "timeoutSeconds") so new providers need
/// no schema change — only a migration when a field becomes first-class.
struct ProviderConfig: Codable, Equatable {
    var endpoint: String = ""
    var model: String = ""
    var safeMode: Bool = false
    var extras: [String: String] = [:]

    init(endpoint: String = "", model: String = "", safeMode: Bool = false,
         extras: [String: String] = [:]) {
        self.endpoint = endpoint
        self.model = model
        self.safeMode = safeMode
        self.extras = extras
    }

    private enum CodingKeys: String, CodingKey { case endpoint, model, safeMode, extras }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        safeMode = try c.decodeIfPresent(Bool.self, forKey: .safeMode) ?? false
        extras = try c.decodeIfPresent([String: String].self, forKey: .extras) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(endpoint, forKey: .endpoint)
        try c.encode(model, forKey: .model)
        try c.encode(safeMode, forKey: .safeMode)
        try c.encode(extras, forKey: .extras)
    }
}

struct ChatSettings: Codable, Equatable {
    /// Chat is hidden for now: no Settings tab, no badge, no connections. Set to
    /// true to bring it back; everyone's saved chat settings are kept.
    static let isOffered = false

    var enabled: Bool = false
    var activeProviderId: String = "openai-compatible"
    var providerOrder: [String] = ["openai-compatible", "hermes-cli"]
    var configs: [String: ProviderConfig] = ChatSettings.defaultConfigs
    var hideQuietlyWhenUnavailable: Bool = true

    static var defaultConfigs: [String: ProviderConfig] {
        var oai = ProviderConfig()
        oai.endpoint = "http://192.168.1.209:9000/v1"
        oai.model = "qwen38"
        return ["openai-compatible": oai, "hermes-cli": ProviderConfig()]
    }

    init(enabled: Bool = false, activeProviderId: String = "openai-compatible",
         providerOrder: [String] = ["openai-compatible", "hermes-cli"],
         configs: [String: ProviderConfig] = ChatSettings.defaultConfigs,
         hideQuietlyWhenUnavailable: Bool = true) {
        self.enabled = enabled
        self.activeProviderId = activeProviderId
        self.providerOrder = providerOrder
        self.configs = configs
        self.hideQuietlyWhenUnavailable = hideQuietlyWhenUnavailable
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, activeProviderId, providerOrder, configs, hideQuietlyWhenUnavailable
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        activeProviderId = try c.decodeIfPresent(String.self, forKey: .activeProviderId) ?? "openai-compatible"
        providerOrder = try c.decodeIfPresent([String].self, forKey: .providerOrder) ?? ["openai-compatible", "hermes-cli"]
        configs = try c.decodeIfPresent([String: ProviderConfig].self, forKey: .configs) ?? ChatSettings.defaultConfigs
        hideQuietlyWhenUnavailable = try c.decodeIfPresent(Bool.self, forKey: .hideQuietlyWhenUnavailable) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(activeProviderId, forKey: .activeProviderId)
        try c.encode(providerOrder, forKey: .providerOrder)
        try c.encode(configs, forKey: .configs)
        try c.encode(hideQuietlyWhenUnavailable, forKey: .hideQuietlyWhenUnavailable)
    }
}

// MARK: - Behavior settings

struct BehaviorSettings: Codable, Equatable {
    var skinId: String = "shiibby"
    var petScale: Double = 1.0
    var walksEnabled: Bool = true
    var iconPerching: Bool = true   // REQ-BEH-09: perch on desktop-icon tops (needs Accessibility)
    var keyboardControl: Bool = true   // REQ-BEH-10: arrow-key control (← → walk, ↑ jump); needs Accessibility
    var keepAwakeEnabled: Bool = false   // REQ-BEH-12: keep Mac awake (built-in caffeinate -id); default off
    var nudgesEnabled: Bool = true
    var jokesEnabled: Bool = true
    var activitiesEnabled: Bool = true   // REQ-BEH-13: now and then eat, drink, sleep, swing, …
    var actionMix = ActionMix()   // REQ-BEH-14: how likely each action is
    var hideWhileTyping: Bool = false   // REQ-BEH-05(a): hide the pet for typingGuardSeconds after a keydown
    var typingGuardSeconds: Double = 3.0
    var fullscreenRatio: Double = 0.98
    var meetingPatterns: [String] = ["Huddle", "Calling"]
    var meetingDetectionEnabled: Bool = true
    var cameraProbeEnabled: Bool = false   // exploratory (REQ-MTG-01 source 4); v0: not implemented
    var mediaAppBundleIds: [String] = [
        "com.apple.Music", "com.spotify.client", "org.videolan.vlc",
        "com.apple.QuickTimePlayerX", "com.apple.TV", "com.apple.Home",
    ]

    init() {}

    private enum CodingKeys: String, CodingKey {
        case skinId, petScale, walksEnabled, iconPerching, keyboardControl, keepAwakeEnabled, nudgesEnabled, jokesEnabled, activitiesEnabled, actionMix
        case hideWhileTyping, typingGuardSeconds, fullscreenRatio, meetingPatterns
        case meetingDetectionEnabled, cameraProbeEnabled, mediaAppBundleIds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BehaviorSettings()
        let savedSkinID = try c.decodeIfPresent(String.self, forKey: .skinId) ?? d.skinId
        skinId = PetSkin.canonicalID(savedSkinID)
        petScale = try c.decodeIfPresent(Double.self, forKey: .petScale) ?? d.petScale
        walksEnabled = try c.decodeIfPresent(Bool.self, forKey: .walksEnabled) ?? d.walksEnabled
        iconPerching = try c.decodeIfPresent(Bool.self, forKey: .iconPerching) ?? d.iconPerching
        keyboardControl = try c.decodeIfPresent(Bool.self, forKey: .keyboardControl) ?? d.keyboardControl
        keepAwakeEnabled = try c.decodeIfPresent(Bool.self, forKey: .keepAwakeEnabled) ?? d.keepAwakeEnabled
        nudgesEnabled = try c.decodeIfPresent(Bool.self, forKey: .nudgesEnabled) ?? d.nudgesEnabled
        jokesEnabled = try c.decodeIfPresent(Bool.self, forKey: .jokesEnabled) ?? d.jokesEnabled
        activitiesEnabled = try c.decodeIfPresent(Bool.self, forKey: .activitiesEnabled) ?? d.activitiesEnabled
        actionMix = try c.decodeIfPresent(ActionMix.self, forKey: .actionMix) ?? d.actionMix
        hideWhileTyping = try c.decodeIfPresent(Bool.self, forKey: .hideWhileTyping) ?? d.hideWhileTyping
        typingGuardSeconds = try c.decodeIfPresent(Double.self, forKey: .typingGuardSeconds) ?? d.typingGuardSeconds
        fullscreenRatio = try c.decodeIfPresent(Double.self, forKey: .fullscreenRatio) ?? d.fullscreenRatio
        meetingPatterns = try c.decodeIfPresent([String].self, forKey: .meetingPatterns) ?? d.meetingPatterns
        meetingDetectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .meetingDetectionEnabled) ?? d.meetingDetectionEnabled
        cameraProbeEnabled = try c.decodeIfPresent(Bool.self, forKey: .cameraProbeEnabled) ?? d.cameraProbeEnabled
        mediaAppBundleIds = try c.decodeIfPresent([String].self, forKey: .mediaAppBundleIds) ?? d.mediaAppBundleIds
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(skinId, forKey: .skinId)
        try c.encode(petScale, forKey: .petScale)
        try c.encode(walksEnabled, forKey: .walksEnabled)
        try c.encode(iconPerching, forKey: .iconPerching)
        try c.encode(keyboardControl, forKey: .keyboardControl)
        try c.encode(keepAwakeEnabled, forKey: .keepAwakeEnabled)
        try c.encode(nudgesEnabled, forKey: .nudgesEnabled)
        try c.encode(jokesEnabled, forKey: .jokesEnabled)
        try c.encode(activitiesEnabled, forKey: .activitiesEnabled)
        try c.encode(actionMix, forKey: .actionMix)
        try c.encode(hideWhileTyping, forKey: .hideWhileTyping)
        try c.encode(typingGuardSeconds, forKey: .typingGuardSeconds)
        try c.encode(fullscreenRatio, forKey: .fullscreenRatio)
        try c.encode(meetingPatterns, forKey: .meetingPatterns)
        try c.encode(meetingDetectionEnabled, forKey: .meetingDetectionEnabled)
        try c.encode(cameraProbeEnabled, forKey: .cameraProbeEnabled)
        try c.encode(mediaAppBundleIds, forKey: .mediaAppBundleIds)
    }
}

// MARK: - Top-level settings (schemaVersion + additive migrations, REQ-SCH-15 / REQ-SYS-02)

struct Settings: Codable, Equatable {
    static let currentSchemaVersion = 2
    static let appDirName = "shiibby"

    var schemaVersion: Int = Settings.currentSchemaVersion
    var rules: [Rule] = []
    var protectedBundleIds: [String] = [
        "com.apple.Terminal", "com.googlecode.iterm2",
        "com.apple.systempreferences", "com.apple.finder",
    ]
    var catchUpMinutes: Int = 10
    var schedulePaused: Bool = false
    /// Idempotence memory: rule id (uuid string) → last fire day "yyyy-MM-dd" (rail: one run per rule per day).
    var ruleLastRunDay: [String: String] = [:]
    /// Rule id → when it was last switched on or edited (ISO 8601). Fire times
    /// up to that moment don't count: the rule waits for its next occurrence.
    /// Persisted so a restart can still tell that apart from a missed run.
    var ruleArmedAt: [String: String] = [:]
    var chat: ChatSettings = ChatSettings()
    var behavior: BehaviorSettings = BehaviorSettings()

    // MARK: storage locations

    static var appSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent(appDirName, isDirectory: true)
    }
    static var storeURL: URL { appSupportDir.appendingPathComponent("settings.json") }
    static var auditLogURL: URL { appSupportDir.appendingPathComponent("schedule-log.jsonl") }

    static func ensureDirs() throws {
        try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
    }

    // MARK: defaults (reference rule set ships DISABLED — plan.md 3.12)

    static var defaultSettings: Settings {
        var s = Settings()
        s.rules = [
            Rule(bundleId: "com.tinyspeck.slackmacgap", displayName: "Slack",
                 action: "open", days: Rule.allDays, time: "09:00"),
            Rule(bundleId: "com.tinyspeck.slackmacgap", displayName: "Slack",
                 action: "close", days: Rule.allDays, time: "18:00"),
            // Pair for the close rule below: shiibby only closes a Chrome
            // instance it launched itself, so it needs an open rule too.
            Rule(bundleId: "com.google.Chrome", displayName: "Google Chrome",
                 action: "open", days: Rule.weekdayDays, time: "09:00",
                 scope: "chromeProfile:Profile 2"),
            Rule(bundleId: "com.google.Chrome", displayName: "Google Chrome",
                 action: "close", days: Rule.weekdayDays, time: "18:30",
                 scope: "chromeProfile:Profile 2"),
        ]
        return s
    }

    // MARK: load / migrate / encode

    /// Read-only convenience; see `SettingsFile.load` for what went wrong.
    /// Writing goes through `RuleStore`, the single writer.
    static func load(from url: URL = storeURL) -> Settings {
        SettingsFile.load(from: url).settings
    }

    /// Additive migrations only: bump version, fill new fields with defaults.
    /// Nothing is ever removed (REQ-SCH-15). Future steps append here.
    static func migrate(_ s: Settings) -> Settings {
        var s = s
        if s.schemaVersion < 1 {
            s.schemaVersion = 1
        }
        if s.schemaVersion < 2 {
            // v2: a profile close rule can only close an instance shiibby
            // opened. Give each unpaired one a matching open rule, disabled.
            for (idx, rule) in s.rules.enumerated().reversed()
            where rule.action == "close" && rule.scope.hasPrefix("chromeProfile")
                && !s.rules.contains(where: { $0.action == "open" && $0.scope == rule.scope }) {
                s.rules.insert(Rule(bundleId: rule.bundleId, displayName: rule.displayName,
                                    action: "open", days: rule.days, time: "09:00",
                                    scope: rule.scope), at: idx)
            }
            s.schemaVersion = 2
        }
        return s
    }

    /// Merge a UI-edited settings snapshot with engine-owned state from the
    /// live store when saving from the settings window.
    ///
    /// User-owned fields — `rules` (including the per-rule `enabled` checkbox),
    /// `chat`, `behavior`, `catchUpMinutes`, `protectedBundleIds` — come from
    /// `updated`, because the settings UI is where they are edited. State the
    /// engine mutates at runtime (`ruleLastRunDay` via `markFired`, `ruleArmedAt`,
    /// `schedulePaused` via `setPaused`) comes from `store`, so a stale UI
    /// snapshot can never clobber what the engine wrote since the window
    /// opened (REQ-SCH-15). Exception: `schedulePaused` is also a settings
    /// toggle, so when it differs from `pausedBaseline` (what the window last
    /// showed) the user flipped it and their choice wins. The engine only ever *reads* `rules`, so letting
    /// the snapshot's rules win is safe.
    static func mergedForSave(_ updated: Settings, engineState store: Settings,
                              pausedBaseline: Bool? = nil) -> Settings {
        var merged = updated
        merged.ruleLastRunDay = store.ruleLastRunDay
        merged.ruleArmedAt = store.ruleArmedAt
        let userFlippedPause = pausedBaseline.map { $0 != updated.schedulePaused } ?? false
        merged.schedulePaused = userFlippedPause ? updated.schedulePaused : store.schedulePaused
        return merged
    }

    func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }

    // MARK: Codable (tolerant)

    init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, rules, protectedBundleIds, catchUpMinutes
        case schedulePaused, ruleLastRunDay, ruleArmedAt, chat, behavior
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let problems = decoder.userInfo[SettingsDecodeProblems.key] as? SettingsDecodeProblems

        // Each field stands alone: a bad one is reported and keeps its default.
        func read<T: Decodable>(_ key: CodingKeys, or fallback: T) -> T {
            do {
                return try c.decodeIfPresent(T.self, forKey: key) ?? fallback
            } catch {
                problems?.damagedFields.insert(key.rawValue)
                problems?.messages.append("The \"\(key.rawValue)\" section could not be read.")
                return fallback
            }
        }
        schemaVersion = read(.schemaVersion, or: Settings.currentSchemaVersion)
        let entries: [LossyRule] = read(.rules, or: [])
        rules = entries.compactMap(\.rule)
        for (index, entry) in entries.enumerated() {
            guard let problem = entry.problem else { continue }
            let name = entry.label.map { " (\($0))" } ?? ""
            problems?.messages.append("Rule \(index + 1)\(name) was skipped: \(problem).")
        }
        protectedBundleIds = read(.protectedBundleIds, or: Settings.defaultSettings.protectedBundleIds)
        catchUpMinutes = read(.catchUpMinutes, or: 10)
        schedulePaused = read(.schedulePaused, or: false)
        ruleLastRunDay = read(.ruleLastRunDay, or: [:])
        ruleArmedAt = read(.ruleArmedAt, or: [:])
        chat = read(.chat, or: ChatSettings())
        behavior = read(.behavior, or: BehaviorSettings())
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(rules, forKey: .rules)
        try c.encode(protectedBundleIds, forKey: .protectedBundleIds)
        try c.encode(catchUpMinutes, forKey: .catchUpMinutes)
        try c.encode(schedulePaused, forKey: .schedulePaused)
        try c.encode(ruleLastRunDay, forKey: .ruleLastRunDay)
        try c.encode(ruleArmedAt, forKey: .ruleArmedAt)
        try c.encode(chat, forKey: .chat)
        try c.encode(behavior, forKey: .behavior)
    }
}
