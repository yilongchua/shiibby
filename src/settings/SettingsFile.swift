import Foundation

// MARK: - Reading settings.json without losing anything (REQ-SYS-06)

/// Something the user has to be told about their stored data.
struct StoreNotice: Equatable {
    let text: String
    /// A file worth showing in Finder (e.g. the kept original).
    var file: URL? = nil
}

/// What happened when settings.json was read.
enum SettingsLoadOutcome: Equatable {
    /// Read completely, or first launch (no file yet).
    case clean
    /// Parts were unreadable; everything else was kept.
    case partial(problems: [String])
    /// The file was unusable or gone; the last-good backup was used.
    case restoredFromBackup
    /// The file was unusable and so was the backup.
    case defaultsUsed
    /// Written by a newer shiibby. Must never be overwritten by this build.
    case newerSchema(Int)
}

/// Collects problems while decoding, so one bad value never fails the file.
final class SettingsDecodeProblems {
    static let key = CodingUserInfoKey(rawValue: "shiibby.settings.problems")!

    /// Whole top-level fields that could not be read, by JSON key.
    var damagedFields: Set<String> = []
    var messages: [String] = []

    static func describe(_ error: Error) -> String {
        func field(_ path: [CodingKey]) -> String {
            path.last { $0.intValue == nil }?.stringValue ?? "value"
        }
        switch error {
        case DecodingError.keyNotFound(let key, _):
            return "\"\(key.stringValue)\" is missing"
        case DecodingError.typeMismatch(_, let ctx), DecodingError.valueNotFound(_, let ctx),
             DecodingError.dataCorrupted(let ctx):
            return "\"\(field(ctx.codingPath))\" is not valid"
        default:
            return "not valid"
        }
    }
}

/// Decodes one array element without ever throwing, so the rest of the array
/// is still read.
struct LossyRule: Decodable {
    private struct Label: Decodable { var displayName: String?; var bundleId: String? }

    let rule: Rule?
    let label: String?
    let problem: String?

    init(from decoder: Decoder) throws {
        do {
            rule = try Rule(from: decoder)
            label = nil
            problem = nil
        } catch {
            rule = nil
            let names = try? Label(from: decoder)
            label = names?.displayName ?? names?.bundleId
            problem = SettingsDecodeProblems.describe(error)
        }
    }
}

struct SettingsLoad {
    var settings: Settings
    var outcome: SettingsLoadOutcome
    /// Bytes of settings.json as read; nil when missing or unreadable.
    var fileData: Data?
    /// Bytes of the last-good backup as read.
    var backupData: Data?
}

/// Pure reading: never writes. `RuleStore` owns writing and preservation.
enum SettingsFile {
    static func backupURL(for url: URL) -> URL {
        sibling(of: url, suffix: "last-good")
    }

    static func sibling(of url: URL, suffix: String) -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        return url.deletingLastPathComponent().appendingPathComponent("\(base).\(suffix).json")
    }

    /// The file's schemaVersion when it is newer than this build supports.
    static func newerSchemaVersion(in data: Data) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = (object["schemaVersion"] as? NSNumber)?.doubleValue,
              version > Double(Settings.currentSchemaVersion) else { return nil }
        return Int(exactly: version.rounded(.up)) ?? Int.max
    }

    private enum Parsed {
        case usable(Settings, SettingsDecodeProblems)
        case newer(Int)
        case unusable
    }

    private static func parse(_ data: Data?) -> Parsed {
        guard let data else { return .unusable }
        if let version = newerSchemaVersion(in: data) { return .newer(version) }
        let problems = SettingsDecodeProblems()
        let decoder = JSONDecoder()
        decoder.userInfo[SettingsDecodeProblems.key] = problems
        guard let decoded = try? decoder.decode(Settings.self, from: data) else { return .unusable }
        return .usable(Settings.migrate(decoded), problems)
    }

    /// Defaults with no rules at all: nothing can fire.
    private static var inert: Settings {
        var s = Settings.defaultSettings
        s.rules = []
        return s
    }

    static func load(from url: URL) -> SettingsLoad {
        let exists = FileManager.default.fileExists(atPath: url.path)
        let data = try? Data(contentsOf: url)
        let backupData = try? Data(contentsOf: backupURL(for: url))
        func result(_ settings: Settings, _ outcome: SettingsLoadOutcome) -> SettingsLoad {
            SettingsLoad(settings: settings, outcome: outcome, fileData: data, backupData: backupData)
        }

        switch parse(data) {
        case .newer(let version):
            return result(inert, .newerSchema(version))
        case .usable(let settings, let problems):
            guard !problems.messages.isEmpty else { return result(settings, .clean) }
            return result(fillDamaged(settings, problems.damagedFields, from: parse(backupData)),
                          .partial(problems: problems.messages))
        case .unusable:
            break
        }

        switch parse(backupData) {
        case .newer(let version):
            return result(inert, .newerSchema(version))
        case .usable(let settings, let problems) where problems.messages.isEmpty:
            return result(settings, .restoredFromBackup)
        case .usable, .unusable:
            // No file and no backup is simply a first launch.
            let firstLaunch = !exists && backupData == nil
            return result(Settings.defaultSettings, firstLaunch ? .clean : .defaultsUsed)
        }
    }

    /// Unreadable top-level fields come from the backup when it has them;
    /// otherwise they keep their defaults, erring on the side of not acting.
    private static func fillDamaged(_ settings: Settings, _ damaged: Set<String>,
                                    from backup: Parsed) -> Settings {
        var s = settings
        if case .usable(let good, let problems) = backup, problems.messages.isEmpty {
            if damaged.contains("rules") { s.rules = good.rules }
            if damaged.contains("protectedBundleIds") { s.protectedBundleIds = good.protectedBundleIds }
            if damaged.contains("catchUpMinutes") { s.catchUpMinutes = good.catchUpMinutes }
            if damaged.contains("schedulePaused") { s.schedulePaused = good.schedulePaused }
            if damaged.contains("ruleLastRunDay") { s.ruleLastRunDay = good.ruleLastRunDay }
            if damaged.contains("ruleArmedAt") { s.ruleArmedAt = good.ruleArmedAt }
            if damaged.contains("chat") { s.chat = good.chat }
            if damaged.contains("behavior") { s.behavior = good.behavior }
        } else if damaged.contains("protectedBundleIds") || damaged.contains("schedulePaused") {
            // The user's never-close list or pause choice is unknown.
            s.schedulePaused = true
        }
        return s
    }
}
