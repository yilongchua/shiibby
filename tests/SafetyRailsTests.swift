import Foundation

// MARK: - SafetyRails tests (REQ-SCH-05..08): contractual rail ORDER + each rail.
// Deterministic: all signals injected; no AppKit, no wall clock.

private func railsExpect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

private func railsMakeRule(bundleId: String = "com.example.app",
                           action: String = "open",
                           enabled: Bool = true,
                           dryRun: Bool = false,
                           typingDefer: Bool = true,
                           meetingGuard: Bool = true,
                           maxDefer: Int = 300) -> Rule {
    Rule(bundleId: bundleId, displayName: bundleId, action: action,
         days: Rule.allDays, time: "09:00", scope: "wholeApp", enabled: enabled,
         force: false, maxDefer: maxDefer, typingDefer: typingDefer,
         meetingGuard: meetingGuard, dryRun: dryRun)
}

private func railsMakeSignals(installed: Bool = true,
                              running: Bool = false,
                              meeting: Bool = false,
                              typing: Bool = false) -> RailSignals {
    RailSignals(
        isInstalled: { _ in installed },
        isRunning: { _ in running },
        meetingActive: { meeting },
        isUserTyping: { typing })
}

public func runSafetyRailsTests() -> [String] {
    var failures: [String] = []

    let allPass = SafetyRails(signals: railsMakeSignals())

    // 1. CONTRACTUAL ORDER: a fully-passing rule visits the rails in the
    //    documented order, each emitting exactly one decision record.
    do {
        let ev = allPass.evaluate(rule: railsMakeRule(), protectedBundleIds: [])
        if case .execute = ev.verdict {
            // good
        } else {
            railsExpect(false, "all-pass rule → verdict execute, got \(ev.verdict)", &failures)
        }
        railsExpect(ev.decisions.map { $0.rail }
            == ["allowlist", "protection", "dry-run", "target", "meeting", "typing"],
            "rail order allowlist→protection→dry-run→target→meeting→typing, got \(ev.decisions.map { $0.rail })", &failures)
        railsExpect(ev.decisions.allSatisfy { $0.outcome == .pass },
            "every rail decision is .pass on the happy path", &failures)
    }

    // 2. Rail 1 — allowlist: disabled rules stop immediately.
    do {
        let ev = allPass.evaluate(rule: railsMakeRule(enabled: false), protectedBundleIds: [])
        if case .skip(let reason) = ev.verdict {
            railsExpect(reason == "rule-disabled", "disabled → skip rule-disabled, got \(reason)", &failures)
        } else {
            railsExpect(false, "disabled rule → skip verdict, got \(ev.verdict)", &failures)
        }
        railsExpect(ev.decisions.count == 1 && ev.decisions[0].rail == "allowlist",
            "allowlist is rail 1 and short-circuits", &failures)
    }

    // 3. Rail 2 — protection: always wins for close rules; open unaffected.
    do {
        let ev = allPass.evaluate(rule: railsMakeRule(bundleId: "com.apple.finder", action: "close"),
                                  protectedBundleIds: [])
        if case .skip(let reason) = ev.verdict {
            railsExpect(reason == "protected", "protected close → skip protected, got \(reason)", &failures)
        } else {
            railsExpect(false, "protected close → skip verdict, got \(ev.verdict)", &failures)
        }
        railsExpect(ev.decisions.map { $0.rail } == ["allowlist", "protection"],
            "protection is rail 2 and short-circuits before dry-run/target", &failures)
        railsExpect(ev.decisions.last?.outcome == .skip, "protection decision outcome .skip", &failures)

        // Open rules are unaffected by the protection list.
        let evOpen = allPass.evaluate(rule: railsMakeRule(bundleId: "com.apple.finder", action: "open"),
                                      protectedBundleIds: [])
        if case .execute = evOpen.verdict {
            // good
        } else {
            railsExpect(false, "open rule on protected app → execute (protection is close-only), got \(evOpen.verdict)", &failures)
        }

        // User-added protection merges with built-ins.
        let evUser = allPass.evaluate(rule: railsMakeRule(bundleId: "com.example.custom", action: "close"),
                                      protectedBundleIds: ["com.example.custom"])
        if case .skip(let reason) = evUser.verdict {
            railsExpect(reason == "protected", "user-protected close → skip protected, got \(reason)", &failures)
        } else {
            railsExpect(false, "user-protected close → skip verdict, got \(evUser.verdict)", &failures)
        }
    }

    // 4. Rail 3 — dry-run: log intent, stop before target/meeting/typing.
    do {
        let ev = allPass.evaluate(rule: railsMakeRule(dryRun: true), protectedBundleIds: [])
        if case .logOnly(let reason) = ev.verdict {
            railsExpect(reason == "dry-run", "dry-run → logOnly(dry-run), got \(reason)", &failures)
        } else {
            railsExpect(false, "dry-run rule → logOnly verdict, got \(ev.verdict)", &failures)
        }
        railsExpect(ev.decisions.count == 3, "dry-run stops after 3 rails, got \(ev.decisions.count)", &failures)
        railsExpect(ev.decisions[2].rail == "dry-run" && ev.decisions[2].outcome == .logOnly,
            "dry-run decision is rail 3 with outcome logOnly", &failures)
        railsExpect(ev.intent == "open com.example.app", "intent describes the intended action, got \(ev.intent)", &failures)
    }

    // 5. Rail 4 — target checks.
    do {
        let missing = SafetyRails(signals: railsMakeSignals(installed: false))
        let ev = missing.evaluate(rule: railsMakeRule(), protectedBundleIds: [])
        if case .skip(let reason) = ev.verdict {
            railsExpect(reason == "app-not-found", "missing app → skip app-not-found, got \(reason)", &failures)
        } else {
            railsExpect(false, "missing app → skip verdict, got \(ev.verdict)", &failures)
        }
        railsExpect(ev.decisions.count == 4 && ev.decisions[3].rail == "target",
            "target is rail 4", &failures)

        let notRunning = SafetyRails(signals: railsMakeSignals(running: false))
        let evClose = notRunning.evaluate(rule: railsMakeRule(action: "close"), protectedBundleIds: [])
        if case .skip(let reason) = evClose.verdict {
            railsExpect(reason == "not-running", "close + not running → skip not-running, got \(reason)", &failures)
        } else {
            railsExpect(false, "close + not running → skip verdict, got \(evClose.verdict)", &failures)
        }

        let alreadyOpen = SafetyRails(signals: railsMakeSignals(running: true))
        let evOpen = alreadyOpen.evaluate(rule: railsMakeRule(action: "open"), protectedBundleIds: [])
        if case .skip(let reason) = evOpen.verdict {
            railsExpect(reason == "already-open", "open + running → skip already-open, got \(reason)", &failures)
        } else {
            railsExpect(false, "open + running → skip verdict, got \(evOpen.verdict)", &failures)
        }

        // close + running, open + not running → proceed past target.
        let okClose = SafetyRails(signals: railsMakeSignals(running: true))
        let evOkClose = okClose.evaluate(rule: railsMakeRule(action: "close"), protectedBundleIds: [])
        if case .execute = evOkClose.verdict {} else {
            railsExpect(false, "close + running → execute, got \(evOkClose.verdict)", &failures)
        }
    }

    // 6. Rail 5 — meeting guard: defer while a meeting is active.
    do {
        let inMeeting = SafetyRails(signals: railsMakeSignals(running: true, meeting: true))
        let ev = inMeeting.evaluate(rule: railsMakeRule(action: "close"), protectedBundleIds: [])
        if case .defer(let reason, let recheck) = ev.verdict {
            railsExpect(reason == "meeting-active", "meeting → defer meeting-active, got \(reason)", &failures)
            railsExpect(recheck == 2, "defer recheck cadence 2 s, got \(recheck)", &failures)
        } else {
            railsExpect(false, "meeting active → defer verdict, got \(ev.verdict)", &failures)
        }
        railsExpect(ev.decisions.count == 5 && ev.decisions[4].rail == "meeting",
            "meeting is rail 5", &failures)

        // meetingGuard off → no deferral.
        let evOff = inMeeting.evaluate(rule: railsMakeRule(action: "close", meetingGuard: false),
                                       protectedBundleIds: [])
        if case .execute = evOff.verdict {} else {
            railsExpect(false, "meetingGuard off → execute despite meeting, got \(evOff.verdict)", &failures)
        }
    }

    // 7. Rail 6 — typing deferral: defer, capped at maxDefer; open never defers.
    do {
        let typing = SafetyRails(signals: railsMakeSignals(running: true, typing: true))

        let evDefer = typing.evaluate(rule: railsMakeRule(action: "close", maxDefer: 300),
                                      protectedBundleIds: [], deferElapsed: 0)
        if case .defer(let reason, _) = evDefer.verdict {
            railsExpect(reason == "user-typing", "typing → defer user-typing, got \(reason)", &failures)
        } else {
            railsExpect(false, "typing → defer verdict, got \(evDefer.verdict)", &failures)
        }
        railsExpect(evDefer.decisions.count == 6 && evDefer.decisions[5].rail == "typing",
            "typing is rail 6", &failures)

        // Cap reached → proceed (with a typed pass note).
        let evCap = typing.evaluate(rule: railsMakeRule(action: "close", maxDefer: 300),
                                    protectedBundleIds: [], deferElapsed: 300)
        if case .execute = evCap.verdict {} else {
            railsExpect(false, "typing cap reached → execute, got \(evCap.verdict)", &failures)
        }
        railsExpect(evCap.decisions.last?.rail == "typing"
            && evCap.decisions.last?.reason == "typing-cap-reached"
            && evCap.decisions.last?.outcome == .pass,
            "cap-reached emits typing pass with reason typing-cap-reached", &failures)

        // typingDefer off → no deferral.
        let evNoDefer = typing.evaluate(rule: railsMakeRule(action: "close", typingDefer: false),
                                        protectedBundleIds: [], deferElapsed: 0)
        if case .execute = evNoDefer.verdict {} else {
            railsExpect(false, "typingDefer off → execute despite typing, got \(evNoDefer.verdict)", &failures)
        }

        // Open rules never defer on typing (opening cannot destroy work).
        // Use a not-running target so rail 4 passes and rail 6 is reached.
        let openTyping = SafetyRails(signals: railsMakeSignals(running: false, typing: true))
        let evOpenTyping = openTyping.evaluate(rule: railsMakeRule(action: "open"),
                                               protectedBundleIds: [], deferElapsed: 0)
        if case .execute = evOpenTyping.verdict {} else {
            railsExpect(false, "open rule never defers on typing, got \(evOpenTyping.verdict)", &failures)
        }
        // Even when already open (rail-4 skip), an open rule never defers.
        let evAlreadyOpen = typing.evaluate(rule: railsMakeRule(action: "open"),
                                            protectedBundleIds: [], deferElapsed: 0)
        if case .defer = evAlreadyOpen.verdict {
            railsExpect(false, "open rule must never defer, got defer", &failures)
        }
    }

    // 8. mergedProtectedBundleIds: built-ins first, user list merged, deduped.
    do {
        let merged = SafetyRails.mergedProtectedBundleIds(
            ["com.example.custom", "com.apple.finder", "com.example.other"])
        railsExpect(Array(merged.prefix(SafetyRails.builtInProtectedBundleIds.count))
            == SafetyRails.builtInProtectedBundleIds,
            "built-in protections come first", &failures)
        railsExpect(merged.contains("com.example.custom") && merged.contains("com.example.other"),
            "user protections merged in", &failures)
        railsExpect(Set(merged).count == merged.count, "merged list is deduplicated", &failures)
        railsExpect(merged.contains("com.apple.finder")
            && merged.filter { $0 == "com.apple.finder" }.count == 1,
            "duplicate user entry does not double up built-in", &failures)
    }

    return failures
}