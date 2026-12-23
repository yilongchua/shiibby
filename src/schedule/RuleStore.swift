import Foundation

// MARK: - Rule store

/// CRUD + persistence over `Settings`, and the ONLY writer of settings.json.
/// The single source of truth is the `Settings` struct (REQ-SCH-15);
/// `SettingsFile` reads it, this store never invents a parallel model.
///
/// Never loses settings (REQ-SYS-06):
/// - a file this store did not itself read cleanly or write is copied to
///   `settings.recovered-<time>.json` before it is overwritten; if that copy
///   can't be made, the save fails instead;
/// - every good version is mirrored to `settings.last-good.json`;
/// - a file from a newer shiibby is never written (`isReadOnly`).
///
/// Reference seeds (Slack 09:00 open / 18:00 close daily, Chrome Profile 2
/// open 09:00 / close 18:30 weekdays) ship DISABLED via `Settings.defaultSettings` — a
/// fresh install shows them but nothing fires until the user enables them.
final class RuleStore {
    enum StoreError: Error, LocalizedError {
        case ruleNotFound
        case newerSchema(Int)
        case originalNotPreserved(String)

        var errorDescription: String? {
            switch self {
            case .ruleNotFound:
                return "That rule no longer exists."
            case .newerSchema:
                return "These settings were saved by a newer version of shiibby. Update shiibby to change them."
            case .originalNotPreserved(let why):
                return "The existing settings file could not be copied, so it was left alone (\(why))."
            }
        }
    }

    private(set) var settings: Settings
    let url: URL

    private(set) var loadOutcome: SettingsLoadOutcome = .clean
    /// No settings (or backup) existed. The first save ends this for good.
    private(set) var isFirstLaunch = false
    /// Set when loading had to recover something or run read-only.
    private(set) var loadNotice: StoreNotice?
    /// Set while settings can't be written to disk; nil again once they can.
    private(set) var saveProblem: String? {
        didSet { if saveProblem != oldValue { onSaveProblemChange?(saveProblem) } }
    }
    var onSaveProblemChange: ((String?) -> Void)?

    /// The file belongs to a newer shiibby: no writes, no rules firing.
    var isReadOnly: Bool {
        if case .newerSchema = loadOutcome { return true }
        return false
    }

    /// What settings.json held when this store last read it cleanly, preserved
    /// it or wrote it. Any other content is copied before being overwritten.
    private var knownData: Data?
    private let now: () -> Date

    /// Load from disk (migration applied on load).
    init(url: URL = Settings.storeURL, now: @escaping () -> Date = { Date() }) {
        self.url = url
        self.now = now
        self.settings = Settings.defaultSettings
        reload()
    }

    /// Test seam: start from an explicit Settings value.
    init(settings: Settings, url: URL, now: @escaping () -> Date = { Date() }) {
        self.settings = settings
        self.url = url
        self.now = now
    }

    // MARK: queries

    var rules: [Rule] { settings.rules }

    func rule(id: UUID) -> Rule? { settings.rules.first { $0.id == id } }

    // MARK: CRUD (every mutation persists immediately)

    func add(_ rule: Rule) throws {
        try mutate { $0.rules.append(rule) }
    }

    func update(_ rule: Rule) throws {
        guard let idx = settings.rules.firstIndex(where: { $0.id == rule.id }) else {
            throw StoreError.ruleNotFound
        }
        try mutate { $0.rules[idx] = rule }
    }

    func remove(id: UUID) throws {
        guard rule(id: id) != nil else { throw StoreError.ruleNotFound }
        try mutate { $0.rules.removeAll { $0.id == id } }
    }

    func setEnabled(_ enabled: Bool, for id: UUID) throws {
        guard let idx = settings.rules.firstIndex(where: { $0.id == id }) else {
            throw StoreError.ruleNotFound
        }
        try mutate { $0.rules[idx].enabled = enabled }
    }

    func setSchedulePaused(_ paused: Bool) throws {
        try mutate { $0.schedulePaused = paused }
    }

    /// Replace the whole settings value (app-layer save) and persist.
    func replace(_ new: Settings) throws {
        try mutate { $0 = new }
    }

    /// Apply a change and persist it. If only the disk write fails, the change
    /// still applies until quit (switching a rule off must work on a full disk).
    private func mutate(_ change: (inout Settings) -> Void) throws {
        if case .newerSchema(let version) = loadOutcome { throw StoreError.newerSchema(version) }
        let before = settings.rules
        change(&settings)
        armChangedRules(comparedTo: before)
        try save()
    }

    // MARK: arming (REQ-SCH-17)

    private let isoTime = ISO8601DateFormatter()

    /// A rule that was just switched on, or edited while on, starts counting
    /// now, so a fire time already behind us can't trigger it.
    private func armChangedRules(comparedTo before: [Rule]) {
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for rule in settings.rules where rule.enabled {
            if let was = old[rule.id], was.enabled, was.time == rule.time,
               Set(was.days) == Set(rule.days), was.action == rule.action,
               was.bundleId == rule.bundleId, was.scope == rule.scope { continue }
            settings.ruleArmedAt[rule.id.uuidString] = isoTime.string(from: now())
        }
        let ids = Set(settings.rules.map(\.id.uuidString))
        settings.ruleArmedAt = settings.ruleArmedAt.filter { ids.contains($0.key) }
    }

    /// When the rule was last switched on or edited; nil if long ago.
    func armedAt(ruleId: UUID) -> Date? {
        settings.ruleArmedAt[ruleId.uuidString].flatMap(isoTime.date(from:))
    }

    /// The recorded moment is in the future: the clock was moved back since.
    /// Count from now instead, or the rule would stay silent until then.
    func rearm(ruleId: UUID, at date: Date) {
        settings.ruleArmedAt[ruleId.uuidString] = isoTime.string(from: date)
        try? save()
    }

    // MARK: loading

    /// Re-read from disk (another writer may have changed the file).
    func reload() {
        let load = SettingsFile.load(from: url)
        settings = load.settings
        loadOutcome = load.outcome
        loadNotice = nil
        knownData = nil
        isFirstLaunch = load.outcome == .clean && load.fileData == nil

        switch load.outcome {
        case .clean:
            knownData = load.fileData
            if let data = load.fileData, data != load.backupData { try? writeBackup(data) }

        case .newerSchema:
            loadNotice = StoreNotice(text: "Your settings were saved by a newer version of shiibby. "
                + "They have not been changed. Schedule rules are switched off and settings can't be "
                + "saved until you update shiibby.")

        case .partial, .restoredFromBackup, .defaultsUsed:
            // Copy now, while nothing has been overwritten. If this fails,
            // `knownData` stays nil and `save` insists on a copy first.
            var copy: URL?
            if let data = load.fileData {
                copy = try? preserve(data)
                if copy != nil { knownData = data }
            }
            // The backup may hold a good version of what was just skipped, and
            // the next save replaces it.
            if let backup = load.backupData { _ = try? preserve(backup) }
            loadNotice = StoreNotice(text: recoveryText(load.outcome, copied: copy != nil), file: copy)
        }
    }

    private func recoveryText(_ outcome: SettingsLoadOutcome, copied: Bool) -> String {
        var text: String
        switch outcome {
        case .partial(let problems):
            text = "Part of your settings file could not be read. " + problems.joined(separator: " ")
                + " Everything else was kept. Please check your rules."
        case .restoredFromBackup:
            text = "Your settings file was missing or could not be read, so shiibby restored the last good copy. "
                + "Please check your rules."
        default:
            text = "Your settings file could not be read and there was no usable backup, "
                + "so shiibby started with default settings. All rules are off."
        }
        if copied { text += " The original file was kept." }
        return text
    }

    // MARK: saving

    func save() throws {
        do {
            try write()
        } catch {
            saveProblem = "Settings could not be saved: \(error.localizedDescription)"
            throw error
        }
    }

    private func write() throws {
        if case .newerSchema(let version) = loadOutcome { throw StoreError.newerSchema(version) }

        if FileManager.default.fileExists(atPath: url.path) {
            let onDisk: Data
            do { onDisk = try Data(contentsOf: url) } catch {
                throw StoreError.originalNotPreserved(error.localizedDescription)
            }
            if onDisk != knownData {
                if let version = SettingsFile.newerSchemaVersion(in: onDisk) {
                    reload()   // switch to read-only and tell the user
                    throw StoreError.newerSchema(version)
                }
                do { _ = try preserve(onDisk) } catch {
                    throw StoreError.originalNotPreserved(error.localizedDescription)
                }
            }
        }

        let data = try settings.encoded()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
        knownData = data
        do {
            try writeBackup(data)
            saveProblem = nil
        } catch {
            // The settings themselves are safe, so this is not a failed save.
            saveProblem = "Settings were saved, but the backup copy could not be written: "
                + error.localizedDescription
        }
    }

    private func writeBackup(_ data: Data) throws {
        try data.write(to: SettingsFile.backupURL(for: url), options: [.atomic])
    }

    /// Copy `data` next to the settings file. An identical earlier copy is
    /// reused, so relaunching with the same bad file doesn't pile up copies.
    private func preserve(_ data: Data) throws -> URL {
        let dir = url.deletingLastPathComponent()
        let prefix = SettingsFile.sibling(of: url, suffix: "recovered-").deletingPathExtension().lastPathComponent
        let siblings = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        if let same = siblings.first(where: {
            $0.lastPathComponent.hasPrefix(prefix) && (try? Data(contentsOf: $0)) == data
        }) { return same }

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let name = "recovered-" + stamp.string(from: now())
        var copy = SettingsFile.sibling(of: url, suffix: name)
        var n = 2
        while FileManager.default.fileExists(atPath: copy.path) {
            copy = SettingsFile.sibling(of: url, suffix: "\(name)-\(n)")
            n += 1
        }
        try data.write(to: copy, options: [.atomic])
        return copy
    }

    // MARK: idempotence memory (REQ-SCH-01: one run per rule per day)

    /// Remember that `ruleId` fired on local day `day` ("yyyy-MM-dd").
    /// The in-memory map is authoritative for the running engine; a failed
    /// write is reported through `saveProblem`.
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
