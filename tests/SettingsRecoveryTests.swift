import Foundation

// MARK: - Settings recovery tests (REQ-SYS-06): one bad value never costs the
// user the rest, originals are kept, newer files are never written.
// Temp folders only — never the real Application Support folder.

private func recExpect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

private func files(in dir: URL, containing part: String) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.lastPathComponent.contains(part) }
}

public func runSettingsRecoveryTests() -> [String] {
    var f: [String] = []
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("shiibby-recoverytests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }

    /// A fresh folder with settings.json holding `text` (nil = no file).
    func makeURL(_ text: String?) -> URL {
        let dir = root.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("settings.json")
        if let text { try? Data(text.utf8).write(to: url) }
        return url
    }
    func read(_ url: URL) -> Data? { try? Data(contentsOf: url) }

    let good = #"{"id":"11111111-1111-1111-1111-111111111111","bundleId":"com.a","displayName":"Good","action":"close","time":"18:00","enabled":true}"#

    // 1. F1: each kind of bad rule is skipped alone; everything else is kept,
    //    the original is copied, and a save doesn't destroy it.
    let badRules = [
        #"{"displayName":"Bad","time":"09:00"}"#,                       // no bundleId
        #"{"bundleId":"com.b","displayName":"Bad","days":"monday"}"#,   // wrong type
        #"{"bundleId":"com.b","displayName":"Bad","time":"25:99"}"#,    // impossible time
        #"{"bundleId":"com.b","displayName":"Bad","days":[9]}"#,        // impossible day
        #""not a rule""#, "null", "7",
    ]
    for bad in badRules {
        let text = "{\"schemaVersion\":2,\"rules\":[\(bad),\(good)],\"catchUpMinutes\":25,\"protectedBundleIds\":[\"com.mine\"]}"
        let url = makeURL(text)
        let store = RuleStore(url: url)
        recExpect(store.rules.map(\.displayName) == ["Good"] && store.rules.first?.enabled == true,
                  "good rule kept beside \(bad), got \(store.rules.map(\.displayName))", &f)
        recExpect(store.settings.catchUpMinutes == 25 && store.settings.protectedBundleIds == ["com.mine"],
                  "other settings kept beside \(bad)", &f)
        recExpect(store.loadNotice?.text.contains("Rule 1") == true, "user is told which rule: \(bad)", &f)
        let copy = store.loadNotice?.file
        recExpect(copy.flatMap(read) == Data(text.utf8), "original copied before any save: \(bad)", &f)
        try? store.setSchedulePaused(true)
        recExpect(copy.flatMap(read) == Data(text.utf8), "copy survives a save: \(bad)", &f)
        let again = RuleStore(url: url)
        recExpect(again.loadNotice == nil && again.settings.schedulePaused && again.rules.count == 1,
                  "saved file is clean again: \(bad)", &f)
    }

    // 2. Relaunching with the same bad file keeps one copy, not one per launch.
    do {
        let url = makeURL("{\"rules\":[7,\(good)]}")
        for _ in 0..<3 { _ = RuleStore(url: url) }
        recExpect(files(in: url.deletingLastPathComponent(), containing: "recovered").count == 1,
                  "identical originals are copied once", &f)
    }

    // 3. Unreadable file → last-good backup, including the very latest change.
    do {
        let url = makeURL(nil)
        let store = RuleStore(url: url)
        recExpect(store.loadNotice == nil && store.rules.count == 4, "first launch: defaults, no notice", &f)
        try? store.setEnabled(true, for: store.rules[1].id)
        try? store.setEnabled(false, for: store.rules[1].id)
        try? store.setEnabled(true, for: store.rules[0].id)
        let before = store.settings
        try? Data("{ truncated".utf8).write(to: url)
        let restored = RuleStore(url: url)
        recExpect(restored.settings == before, "restored exactly the last good settings", &f)
        recExpect(restored.loadOutcome == .restoredFromBackup && restored.loadNotice?.file != nil,
                  "restore is reported with the original kept", &f)

        // The file going missing is a loss too, not a first launch.
        try? restored.save()
        try? FileManager.default.removeItem(at: url)
        recExpect(RuleStore(url: url).settings == before, "missing file restored from backup", &f)
    }

    // 4. Unreadable with no backup → all rules off, original kept.
    do {
        let url = makeURL("garbage")
        let store = RuleStore(url: url)
        recExpect(store.loadOutcome == .defaultsUsed && store.rules.allSatisfy { !$0.enabled },
                  "no backup → disabled defaults", &f)
        try? store.save()
        recExpect(files(in: url.deletingLastPathComponent(), containing: "recovered").first.flatMap(read)
                  == Data("garbage".utf8), "garbage original still kept after a save", &f)
    }

    // 5. A damaged section comes from the backup; an unknown never-close list
    //    without a backup pauses the schedule instead of guessing.
    do {
        let url = makeURL(#"{"rules":[\#(good)],"protectedBundleIds":["com.mine"]}"#)
        _ = RuleStore(url: url)   // clean load writes the backup
        let damaged = #"{"rules":[\#(good)],"protectedBundleIds":7}"#
        try? Data(damaged.utf8).write(to: url)
        let store = RuleStore(url: url)
        recExpect(store.settings.protectedBundleIds == ["com.mine"] && !store.settings.schedulePaused,
                  "damaged never-close list taken from the backup", &f)
        recExpect(store.rules.count == 1, "rules unaffected by another damaged section", &f)
        recExpect(RuleStore(url: makeURL(damaged)).settings.schedulePaused,
                  "unknown never-close list pauses the schedule", &f)
    }

    // 6. If the original can't be copied, it is not overwritten either.
    do {
        let url = makeURL("{\"rules\":[7,\(good)]}")
        let dir = url.deletingLastPathComponent().path
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir)
        let store = RuleStore(url: url)
        var problems: [String?] = []
        store.onSaveProblemChange = { problems.append($0) }
        recExpect((try? store.setSchedulePaused(true)) == nil, "save refused without a copy", &f)
        recExpect(store.saveProblem != nil && problems.count == 1, "failed save is surfaced once", &f)
        recExpect(store.settings.schedulePaused, "change still applies until quit", &f)
        recExpect(read(url) == Data("{\"rules\":[7,\(good)]}".utf8), "original untouched", &f)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir)
        try? store.save()
        recExpect(store.saveProblem == nil && problems.count == 2, "problem clears once saving works", &f)
        recExpect(files(in: url.deletingLastPathComponent(), containing: "recovered").count == 1,
                  "copy made before the first successful save", &f)
    }

    // 7. A file edited by hand while the app runs is copied before a save.
    do {
        let url = makeURL("{\"rules\":[\(good)]}")
        let store = RuleStore(url: url)
        let edited = Data("{\"rules\":[], \"mine\": true}".utf8)
        try? edited.write(to: url)
        try? store.save()
        recExpect(files(in: url.deletingLastPathComponent(), containing: "recovered").compactMap(read) == [edited],
                  "outside edit kept", &f)
    }

    // 8. F19: a newer file is never written, nothing fires, the user is told.
    do {
        let newer = "{\"schemaVersion\":3,\"rules\":[\(good)],\"futureField\":{\"a\":1}}"
        let url = makeURL(newer)
        let store = RuleStore(url: url)
        recExpect(store.isReadOnly && store.rules.isEmpty && store.loadNotice != nil,
                  "newer schema → read-only, no rules, notice", &f)
        recExpect((try? store.replace(Settings.defaultSettings)) == nil, "replace refused", &f)
        recExpect((try? store.setSchedulePaused(true)) == nil, "pause refused", &f)
        store.markFired(ruleId: UUID(), day: "2026-12-23")
        recExpect(read(url) == Data(newer.utf8), "newer file byte-identical", &f)
        recExpect(files(in: url.deletingLastPathComponent(), containing: "last-good").isEmpty,
                  "no backup written from a newer file", &f)

        // Same when the newer file appears while this version is running.
        let url2 = makeURL("{\"rules\":[\(good)]}")
        let running = RuleStore(url: url2)
        try? Data(newer.utf8).write(to: url2)
        recExpect((try? running.setSchedulePaused(true)) == nil && running.isReadOnly,
                  "newer file found at save time → read-only", &f)
        recExpect(read(url2) == Data(newer.utf8), "newer file untouched at save time", &f)

        // A broken file whose backup is newer must not replace that backup.
        let url3 = makeURL("garbage")
        try? Data(newer.utf8).write(to: SettingsFile.backupURL(for: url3))
        recExpect(RuleStore(url: url3).isReadOnly, "newer backup → read-only", &f)
    }

    return f
}
