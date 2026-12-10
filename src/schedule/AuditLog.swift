import Foundation

// MARK: - Audit entry (REQ-SCH-11, rail 8)

/// One append-only audit record. Every field is a plain string; "" means
/// "not applicable" so the JSONL schema stays stable and decoding tolerant.
/// One line per decision/event: what fired, which rail decided, why, and
/// what shiibby did (or intended to do) about it.
struct AuditEntry: Codable, Equatable {
    var timestamp: String      // ISO8601 (UTC, "yyyy-MM-dd'T'HH:mm:ssZ")
    var ruleId: String         // "" when the event is not rule-bound
    var ruleLabel: String      // rule displayName snapshot ("" when n/a)
    var rail: String           // rail name: "allowlist", "protection", ..., "engine", "execute"
    var outcome: String        // pass / skip / defer / log-only / executed / failed / ...
    var reason: String
    var action: String         // action taken (or intended), human-readable
}

// MARK: - Audit log

/// Append-only JSONL log at `Settings.auditLogURL`
/// (`~/Library/Application Support/shiibby/schedule-log.jsonl`).
///
/// Contract (REQ-SCH-11):
/// - one JSON object per line, appended;
/// - the file is NEVER rewritten or truncated — no truncate/edit API exists;
/// - `last(_:)` backs the settings ▸ Schedule ▸ Activity "last 100" view.
final class AuditLog {
    let url: URL

    private let dateProvider: () -> Date
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let iso = ISO8601DateFormatter()

    /// - Parameters:
    ///   - url: log location; defaults to the real `schedule-log.jsonl`.
    ///          Tests must pass a temp URL and never the real one.
    ///   - dateProvider: injectable clock for deterministic timestamps (tests).
    init(url: URL = Settings.auditLogURL, dateProvider: @escaping () -> Date = { Date() }) {
        self.url = url
        self.dateProvider = dateProvider
    }

    // MARK: append

    /// Append one decision/event. `rule` may be nil for engine-level events.
    func append(rail: String, outcome: String, reason: String = "", action: String = "",
                rule: Rule? = nil, at date: Date? = nil) {
        let entry = AuditEntry(
            timestamp: iso.string(from: date ?? dateProvider()),
            ruleId: rule?.id.uuidString ?? "",
            ruleLabel: rule?.displayName ?? "",
            rail: rail,
            outcome: outcome,
            reason: reason,
            action: action)
        append(entry)
    }

    /// Append a pre-built entry (one JSON line + newline). Append-only:
    /// the file is opened at end and written; existing bytes are untouched.
    func append(_ entry: AuditEntry) {
        guard let data = try? encoder.encode(entry) else { return }
        var line = data
        line.append(0x0A) // "\n"
        write(line)
    }

    private func write(_ line: Data) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { handle.closeFile() }
        handle.seekToEndOfFile()
        handle.write(line)
    }

    // MARK: read (last-100 view source)

    /// Last `n` entries, oldest → newest. `n <= 0` returns everything.
    /// Corrupt lines are skipped (the log is append-only, never repaired).
    func last(_ n: Int = 100) -> [AuditEntry] {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { return [] }
        var out: [AuditEntry] = []
        for line in text.split(separator: "\n") {
            if let entry = try? decoder.decode(AuditEntry.self, from: Data(line.utf8)) {
                out.append(entry)
            }
        }
        return n > 0 ? Array(out.suffix(n)) : out
    }

    func entryCount() -> Int { last(0).count }
}