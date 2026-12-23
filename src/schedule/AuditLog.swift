import Foundation

// MARK: - Audit entry (REQ-SCH-11, rail 8)

/// One audit record. Every field is a plain string; "" means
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

/// JSONL log at `Settings.auditLogURL`
/// (`~/Library/Application Support/shiibby/schedule-log.jsonl`).
///
/// Contract (REQ-SCH-11):
/// - one JSON object per line, appended; written entries are never edited;
/// - at `maxBytes` the file is renamed to `schedule-log.1.jsonl` (older ones
///   shift up) and a new one starts. Only the oldest file, beyond
///   `keptArchives`, is ever dropped;
/// - `last(_:)` reads across the files, so rotation never hides recent entries;
/// - a failed write is reported through `writeProblem`, never ignored.
final class AuditLog {
    /// About 4,000 entries per file.
    static let defaultMaxBytes = 1_000_000
    static let keptArchives = 2

    let url: URL

    /// Set while entries can't be written; nil again once they can.
    private(set) var writeProblem: String? {
        didSet { if writeProblem != oldValue { onWriteProblemChange?(writeProblem) } }
    }
    var onWriteProblemChange: ((String?) -> Void)?

    private let maxBytes: Int
    private let dateProvider: () -> Date
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let iso = ISO8601DateFormatter()

    /// - Parameters:
    ///   - url: log location; defaults to the real `schedule-log.jsonl`.
    ///          Tests must pass a temp URL and never the real one.
    ///   - dateProvider: injectable clock for deterministic timestamps (tests).
    init(url: URL = Settings.auditLogURL, maxBytes: Int = AuditLog.defaultMaxBytes,
         dateProvider: @escaping () -> Date = { Date() }) {
        self.url = url
        self.maxBytes = maxBytes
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

    /// Append a pre-built entry (one JSON line + newline).
    func append(_ entry: AuditEntry) {
        do {
            var line = try encoder.encode(entry)
            line.append(0x0A) // "\n"
            try write(line)
            writeProblem = nil
        } catch {
            writeProblem = "The schedule log could not be written, so recent actions may be missing from it: "
                + error.localizedDescription
        }
    }

    private func write(_ line: Data) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > 0, size + line.count > maxBytes {
            // Can't rotate → keep appending: a big log beats a lost entry.
            do { try rotate() } catch { NSLog("shiibby: log rotation failed: \(error.localizedDescription)") }
        }
        if !fm.fileExists(atPath: url.path) {
            try Data().write(to: url, options: [.withoutOverwriting])
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        // A write cut short (disk full) leaves half a line: start a new one so
        // it can't swallow this entry.
        var out = line
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { out.insert(0x0A, at: 0) }
        }
        try handle.seekToEnd()
        try handle.write(contentsOf: out)
    }

    // MARK: rotation

    /// `schedule-log.jsonl` → `schedule-log.<n>.jsonl`; 1 is the newest archive.
    func archiveURL(_ n: Int) -> URL {
        url.deletingPathExtension().appendingPathExtension("\(n)").appendingPathExtension(url.pathExtension)
    }

    /// Oldest first, so an interruption at any point only leaves a gap in the
    /// numbering and never overwrites a file that should be kept.
    private func rotate() throws {
        let fm = FileManager.default
        for n in stride(from: Self.keptArchives, through: 0, by: -1) {
            let from = n == 0 ? url : archiveURL(n)
            guard fm.fileExists(atPath: from.path) else { continue }
            if n == Self.keptArchives {
                // Only drop the oldest if every slot is really needed.
                let full = (1..<n).allSatisfy { fm.fileExists(atPath: archiveURL($0).path) }
                if full { try fm.removeItem(at: from) }
            } else if !fm.fileExists(atPath: archiveURL(n + 1).path) {
                try fm.moveItem(at: from, to: archiveURL(n + 1))
            }
        }
    }

    // MARK: read (last-100 view source)

    /// Last `n` entries, oldest → newest, across rotated files. `n <= 0`
    /// returns everything kept. Corrupt lines are skipped, never repaired.
    func last(_ n: Int = 100) -> [AuditEntry] {
        var out: [AuditEntry] = []
        for file in [url] + (1...Self.keptArchives).map(archiveURL) {
            guard let data = try? Data(contentsOf: file) else { continue }
            out = data.split(separator: 0x0A).compactMap {
                try? decoder.decode(AuditEntry.self, from: Data($0))
            } + out
            if n > 0 && out.count >= n { break }
        }
        return n > 0 ? Array(out.suffix(n)) : out
    }

    func entryCount() -> Int { last(0).count }
}