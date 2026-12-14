import Foundation

// REQ-BEH-12: keep-awake (built-in caffeinate) — settings persistence and
// the IOKit manager lifecycle. The manager makes real power assertions but
// creates and releases them inside the test (no side effect afterwards;
// verified live that `pmset -g assertions` shows "shiibby keep-awake"
// while active).

private func kaExpect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

func runKeepAwakeTests() -> [String] {
    var f: [String] = []

    // 1. Default OFF — power behaviour is never changed silently.
    var s = Settings.defaultSettings
    kaExpect(s.behavior.keepAwakeEnabled == false,
             "keepAwakeEnabled defaults OFF", &f)

    // 2. Round-trips through the encoder (all four Codable sites wired).
    do {
        s.behavior.keepAwakeEnabled = true
        let data = try JSONEncoder().encode(s.behavior)
        let back = try JSONDecoder().decode(BehaviorSettings.self, from: data)
        kaExpect(back.keepAwakeEnabled == true,
                 "keepAwakeEnabled round-trips true", &f)
    } catch {
        f.append("BehaviorSettings encode/decode threw: \(error)")
    }

    // 3. Additive migration: a legacy JSON without the key decodes to OFF.
    do {
        let legacy = #"{"skinId":"shiibby","petScale":1.0,"keyboardControl":false}"#
        let old = try JSONDecoder().decode(BehaviorSettings.self,
                                           from: legacy.data(using: .utf8)!)
        kaExpect(old.keepAwakeEnabled == false,
                 "missing key → default OFF (additive, REQ-SCH-15)", &f)
        kaExpect(old.keyboardControl == false,
                 "other legacy fields still decode", &f)
    } catch {
        f.append("legacy BehaviorSettings decode threw: \(error)")
    }

    // 4. Manager lifecycle: real IOKit assertions, created + released in-test.
    let m = KeepAwakeManager()
    kaExpect(!m.isActive, "manager starts inactive", &f)
    kaExpect(m.setActive(true), "activate succeeds (both assertions create)", &f)
    kaExpect(m.isActive, "isActive after activate", &f)
    kaExpect(m.setActive(true), "double-activate is idempotent (no double-assert)", &f)
    kaExpect(!m.setActive(false), "deactivate returns resulting state (off)", &f)
    kaExpect(!m.isActive, "isActive false after deactivate", &f)
    kaExpect(!m.setActive(false), "double-deactivate is a safe no-op", &f)
    kaExpect(m.setActive(true), "re-activate after release works", &f)
    m.setActive(false)   // leave the machine exactly as we found it

    return f
}