import Foundation

// MARK: - AuditLog tests (REQ-SCH-11): JSONL format, appending, rotation,
// last(n), write failures.
// Writes to a temp URL only — never the real schedule-log.jsonl.

private func auditExpect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

public func runAuditLogTests() -> [String] {
    var failures: [String] = []

    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("shiibby-audittests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let url = dir.appendingPathComponent("audit-test.jsonl")
    let fixed = Date(timeIntervalSince1970: 1_700_000_000)  // 2023-11-14T22:13:20Z
    let log = AuditLog(url: url, dateProvider: { fixed })
    let iso = ISO8601DateFormatter()

    // 1. Round-trip: one JSON object per line with all contract fields.
    let rule = Rule(bundleId: "com.example.app", displayName: "Example",
                    action: "open", days: [2, 3, 4, 5, 6], time: "09:00")
    log.append(rail: "typing", outcome: "defer", reason: "user-typing",
               action: "holding open Example", rule: rule)
    do {
        let entries = log.last(0)
        auditExpect(entries.count == 1, "one entry after one append, got \(entries.count)", &failures)
        guard let e = entries.first else { return failures }
        auditExpect(e.timestamp == iso.string(from: fixed),
            "timestamp is ISO8601 from injected clock: \(e.timestamp)", &failures)
        auditExpect(e.ruleId == rule.id.uuidString, "ruleId = rule.id.uuidString", &failures)
        auditExpect(e.ruleLabel == "Example", "ruleLabel = rule.displayName snapshot", &failures)
        auditExpect(e.rail == "typing" && e.outcome == "defer" && e.reason == "user-typing",
            "rail/outcome/reason round-trip", &failures)
        auditExpect(e.action == "holding open Example", "action round-trip", &failures)
    }

    // 2. Append-only: existing bytes are never rewritten or truncated.
    let dataBefore = (try? Data(contentsOf: url)) ?? Data()
    log.append(rail: "execute", outcome: "executed", reason: "launched",
               action: "launched Example")
    do {
        let dataAfter = (try? Data(contentsOf: url)) ?? Data()
        auditExpect(dataAfter.starts(with: dataBefore),
            "previous bytes untouched after a second append (append-only)", &failures)
        auditExpect(dataAfter.count > dataBefore.count, "file grew", &failures)
        auditExpect(log.last(0).count == 2, "two entries total", &failures)
    }

    // 3. File shape: newline-terminated JSONL, one object per line.
    do {
        let data = (try? Data(contentsOf: url)) ?? Data()
        let text = String(data: data, encoding: .utf8) ?? ""
        auditExpect(text.hasSuffix("\n"), "log ends with a newline", &failures)
        let lines = text.split(separator: "\n")
        auditExpect(lines.count == 2, "exactly 2 physical lines, got \(lines.count)", &failures)
        auditExpect(lines.allSatisfy { line in
            (try? JSONDecoder().decode(AuditEntry.self, from: Data(line.utf8))) != nil
        }, "every line decodes as an AuditEntry", &failures)
    }

    // 4. last(n): suffix semantics, oldest → newest.
    do {
        for i in 0..<3 {
            log.append(rail: "engine", outcome: "skip", reason: "reason-\(i)")
        }
        auditExpect(log.last(0).count == 5, "five entries total", &failures)
        let tail = log.last(2)
        auditExpect(tail.count == 2, "last(2) returns 2", &failures)
        auditExpect(tail.first?.reason == "reason-1" && tail.last?.reason == "reason-2",
            "last(2) is oldest→newest suffix", &failures)
        auditExpect(log.last(10).count == 5, "last(n > count) returns everything", &failures)
        auditExpect(log.entryCount() == log.last(0).count, "entryCount agrees with last(0)", &failures)
    }

    // 5. Corrupt lines are skipped, never crash, never repaired.
    do {
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data("{{{ not json at all\n".utf8))
            try? handle.close()
        }
        auditExpect(log.last(0).count == 5,
            "corrupt line skipped (still 5 valid entries), got \(log.last(0).count)", &failures)
    }

    // 6. Engine-level events carry empty rule fields.
    do {
        log.append(rail: "engine", outcome: "skip", reason: "missed-during-sleep")
        let last = log.last(1).first
        auditExpect(last?.ruleId == "" && last?.ruleLabel == "",
            "rule-less event → empty ruleId/ruleLabel", &failures)
    }

    // 7. The test log never lives at the real location.
    auditExpect(url.deletingLastPathComponent().path.hasPrefix(FileManager.default.temporaryDirectory.path),
        "test log lives under a temp directory, got \(url.path)", &failures)

    // 8. F18 rotation: size stays bounded, no recent entry is lost, entries
    //    stay in order, and last(100) reads across the files.
    do {
        let rotURL = dir.appendingPathComponent("rotating.jsonl")
        let rot = AuditLog(url: rotURL, maxBytes: 5_000, dateProvider: { fixed })
        let total = 500
        var alwaysComplete = true
        for i in 0..<total {
            rot.append(rail: "engine", outcome: "pass", reason: "n\(i)")
            let tail = rot.last(20).map(\.reason)
            if tail != (max(0, i - 19)...i).map({ "n\($0)" }) { alwaysComplete = false }
        }
        auditExpect(alwaysComplete, "the latest 20 entries are complete after every append", &failures)
        let kept = rot.last(0).map(\.reason)
        auditExpect(kept == (total - kept.count..<total).map { "n\($0)" }, "kept entries are the newest, in order", &failures)
        auditExpect(kept.count < total && kept.count > 60, "oldest entries dropped only, kept \(kept.count)", &failures)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("rotating") }.sorted()
        auditExpect(names == ["rotating.1.jsonl", "rotating.2.jsonl", "rotating.jsonl"],
                    "one live file and two archives, got \(names)", &failures)
        for name in names {
            let size = (try? Data(contentsOf: dir.appendingPathComponent(name)).count) ?? 0
            auditExpect(size <= 5_000, "\(name) within the limit, got \(size)", &failures)
        }
        // A rotation interrupted between renames (no .1) loses nothing more.
        try? FileManager.default.removeItem(at: rot.archiveURL(1))
        let second = try? Data(contentsOf: rot.archiveURL(2))
        while !FileManager.default.fileExists(atPath: rot.archiveURL(1).path) {
            rot.append(rail: "engine", outcome: "pass", reason: "more")
            if rot.last(0).count > total { break }
        }
        auditExpect(second != nil && (try? Data(contentsOf: rot.archiveURL(2))) == second,
                    "a gap is filled without dropping the oldest file", &failures)
    }

    // 9. Write failures are surfaced once, and clear when writing works again.
    do {
        let blocked = dir.appendingPathComponent("blocked.jsonl")
        try? FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let bad = AuditLog(url: blocked, dateProvider: { fixed })
        var changes: [Bool] = []
        bad.onWriteProblemChange = { changes.append($0 != nil) }
        bad.append(rail: "engine", outcome: "pass")
        bad.append(rail: "engine", outcome: "pass")
        auditExpect(bad.writeProblem != nil && changes == [true], "failure surfaced once, got \(changes)", &failures)
        try? FileManager.default.removeItem(at: blocked)
        bad.append(rail: "engine", outcome: "pass")
        auditExpect(bad.writeProblem == nil && changes == [true, false], "clears after a good write", &failures)
    }

    // 10. Half a line left by an interrupted write doesn't swallow the next.
    do {
        let cut = dir.appendingPathComponent("cut.jsonl")
        try? Data("{\"timestamp\":\"20".utf8).write(to: cut)
        let log = AuditLog(url: cut, dateProvider: { fixed })
        log.append(rail: "engine", outcome: "pass", reason: "after")
        auditExpect(log.last(0).map(\.reason) == ["after"], "entry after a cut line is readable", &failures)
    }

    // 11. F5: the signing key must never be importable by every app.
    do {
        let script = (try? String(contentsOfFile: "scripts/setup-signing.sh", encoding: .utf8)) ?? ""
        let imports = script.split(separator: "\n").filter { $0.hasPrefix("security import") }
        auditExpect(imports.count == 2 && !imports.contains { $0.split(separator: " ").contains("-A") },
                    "setup-signing.sh imports without -A", &failures)
        auditExpect(imports.contains { $0.contains("ss.key") && $0.contains("-T /usr/bin/codesign") },
                    "only codesign is trusted with the key", &failures)
    }

    return failures
}