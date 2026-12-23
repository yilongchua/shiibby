import Foundation

// MARK: - Rule store

/// CRUD + persistence over `Settings.rules`. The single source of truth is
/// the `Settings` struct (REQ-SCH-15): `schemaVersion` + additive migrations
/// are applied by `Settings.load`; this store never invents a parallel model.
///
/// Reference seeds (Slack 09:00 open / 18:00 close daily, Chrome Profile 2
/// open 09:00 / close 18:30 weekdays) ship DISABLED via `Settings.defaultSettings` — a
/// fresh install shows them but nothing fires until the user enables them.
final class RuleStore {
    enum StoreError: Error { case ruleNotFound }

    private(set) var settings: Settings
    let url: URL

    /// Load from disk (migration applied on load). Missing/corrupt file →
    /// `Settings.defaultSettings` (disabled reference rules).
    init(url: URL = Settings.storeURL) {
        self.url = url
        self.settings = Settings.load(from: url)
    }

    /// Test seam: start from an explicit Settings value.
    init(settings: Settings, url: URL) {
        self.settings = settings
        self.url = url
    }

    // MARK: queries

    var rules: [Rule] { settings.rules }

    func rule(id: UUID) -> Rule? { settings.rules.first { $0.id == id } }

    // MARK: CRUD (every mutation persists immediately)

    func add(_ rule: Rule) throws {
        settings.rules.append(rule)
        try save()
    }

    func update(_ rule: Rule) throws {
        guard let idx = settings.rules.firstIndex(where: { $0.id == rule.id }) else {
            throw StoreError.ruleNotFound
        }
        settings.rules[idx] = rule
        try save()
    }

    func remove(id: UUID) throws {
        let before = settings.rules.count
        settings.rules.removeAll { $0.id == id }
        guard settings.rules.count != before else { throw StoreError.ruleNotFound }
        try save()
    }

    func setEnabled(_ enabled: Bool, for id: UUID) throws {
        guard let idx = settings.rules.firstIndex(where: { $0.id == id }) else {
            throw StoreError.ruleNotFound
        }
        settings.rules[idx].enabled = enabled
        try save()
    }

    func setSchedulePaused(_ paused: Bool) throws {
        settings.schedulePaused = paused
        try save()
    }

    func save() throws { try settings.save(to: url) }

    /// Re-read from disk (another writer may have changed the file).
    func reload() { settings = Settings.load(from: url) }

    /// Replace the whole settings value (app-layer save) and persist.
    /// Keeps RuleStore the single writer of the settings file so the
    /// engine's idempotence marks and pause state are never clobbered.
    func replace(_ new: Settings) throws {
        settings = new
        try save()
    }

    // MARK: idempotence memory (REQ-SCH-01: one run per rule per day)

    /// Remember that `ruleId` fired on local day `day` ("yyyy-MM-dd").
    /// Best-effort persistence: the in-memory map is authoritative for the
    /// running engine even if the disk write fails.
    func markFired(ruleId: UUID, day: String) {
        settings.ruleLastRunDay[ruleId.uuidString] = day
        try? save()
    }

    func lastRunDay(ruleId: UUID) -> String? { settings.ruleLastRunDay[ruleId.uuidString] }

    func clearLastRunDays() {
        settings.ruleLastRunDay = [:]
        try? save()
    }
}