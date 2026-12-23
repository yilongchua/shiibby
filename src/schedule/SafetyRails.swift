import Foundation

// MARK: - Safety rails (REQ-SCH-05..08, wireframes.md §6)

/// One rail's decision. Every rail emits exactly one record; the engine
/// forwards all of them to AuditLog (rail 8).
struct RailDecision: Equatable {
    enum Outcome: String, Equatable {
        case pass        // rail satisfied, continue down the pipeline
        case skip        // terminal: rule does not run today (logged)
        case `defer`     // hold and re-evaluate (typing / meeting)
        case logOnly     // dry-run: intent logged, no action taken
    }

    let rail: String       // "allowlist", "protection", "dry-run", "target", "meeting", "typing"
    let outcome: Outcome
    let reason: String     // machine-readable token, e.g. "protected", "user-typing"
    let detail: String     // human-readable sentence for the audit log
}

/// Result of evaluating a rule through the full pipeline.
struct RailEvaluation: Equatable {
    enum Verdict: Equatable {
        case execute          // all rails passed → engine dispatches the action
        case skip(reason: String)
        case `defer`(reason: String, recheckAfter: TimeInterval)
        case logOnly(reason: String)   // dry-run: intent was logged, nothing executed
    }

    let verdict: Verdict
    let decisions: [RailDecision]      // one per evaluated rail, in pipeline order
    let intent: String                 // human-readable intended action (audit + undo label)
}

/// The injected signal sources. Production wires real detectors (or stubs);
/// tests inject fakes. Phase 3 may stub `meetingActive` as always-false.
struct RailSignals {
    var isInstalled: (String) -> Bool          // target app resolvable right now?
    var isRunning: (String) -> Bool            // target app running right now?
    var meetingActive: () -> Bool              // stub false in Phase 3
    /// Can meetings be detected at all? Anything but `.on` is audited.
    var meetingProtection: () -> MeetingProtection = { .on }
    var isUserTyping: () -> Bool               // CGEventSource keydown within 3 s
    /// Profile-scoped rules: is THIS profile's isolated instance running?
    /// nil = not profile-scoped, use `isRunning` (whole app).
    var isolatedInstanceRunning: (Rule) -> Bool? = { _ in nil }
}

/// CONTRACTUAL evaluation order (docs/wireframes.md §6 pipeline):
///   1. allowlist   — only user-created, enabled rules act (REQ-SCH-05)
///   2. protection  — never-close list; always wins for close rules (REQ-SCH-06)
///   3. dry-run     — log intent only, stop (REQ-SCH-08)
///   4. target      — app installed? running? (skip: not-running / already-open)
///   5. meeting     — defer while a meeting is active (REQ-SCH-07)
///   6. typing      — defer while typing, capped at rule.maxDefer
///   7. execute     — engine's job after this returns `.execute`
///
/// SafetyRails itself never touches AppKit or spawns processes; it decides,
/// the engine acts. Open rules are unaffected by the protection list
/// (opening a protected app is harmless) and never defer on typing.
final class SafetyRails {
    /// Built-in never-close defaults. Settings.protectedBundleIds is merged
    /// on top; the union always wins for close rules. Hermes-related
    /// processes are CLI processes without bundle ids — the allowlist rail
    /// (rule must name the app explicitly) is what protects them.
    static let builtInProtectedBundleIds: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.apple.systempreferences",
        "com.apple.finder",
    ]

    /// Merged protection list: built-ins + user-configured (REQ-SCH-06).
    static func mergedProtectedBundleIds(_ userProtected: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for id in builtInProtectedBundleIds + userProtected where !seen.contains(id) {
            seen.insert(id)
            out.append(id)
        }
        return out
    }

    let signals: RailSignals

    init(signals: RailSignals) {
        self.signals = signals
    }

    // MARK: evaluation

    /// Evaluate one rule against the full pipeline. `protectedBundleIds` is
    /// the user list from Settings (merged with built-ins internally).
    /// `deferElapsed` is how many seconds this rule has already been
    /// deferred (typing cap bookkeeping — the engine tracks it).
    func evaluate(rule: Rule,
                  protectedBundleIds: [String],
                  deferElapsed: TimeInterval = 0) -> RailEvaluation {
        var decisions: [RailDecision] = []
        let intent = "\(rule.action) \(rule.displayName)"

        func decide(_ decision: RailDecision) -> RailEvaluation? {
            decisions.append(decision)
            switch decision.outcome {
            case .pass:
                return nil
            case .skip:
                return RailEvaluation(verdict: .skip(reason: decision.reason),
                                      decisions: decisions, intent: intent)
            case .defer:
                return RailEvaluation(verdict: .defer(reason: decision.reason, recheckAfter: 2),
                                      decisions: decisions, intent: intent)
            case .logOnly:
                return RailEvaluation(verdict: .logOnly(reason: decision.reason),
                                      decisions: decisions, intent: intent)
            }
        }

        // Rail 1 — allowlist: only user-created, enabled rules act (REQ-SCH-05).
        // The engine only ever iterates Settings.rules, so a rule reaching
        // here is by construction allowlisted; the enabled check is the
        // enforceable half.
        if !rule.enabled {
            if let done = decide(RailDecision(rail: "allowlist", outcome: .skip,
                                              reason: "rule-disabled",
                                              detail: "rule \"\(rule.displayName)\" is disabled")) {
                return done
            }
        } else {
            decisions.append(RailDecision(rail: "allowlist", outcome: .pass,
                                          reason: "", detail: "user-created rule, enabled"))
        }

        // Rail 2 — protection list: close rules only; always wins (REQ-SCH-06).
        if rule.action == "close" {
            let protectedIds = Set(SafetyRails.mergedProtectedBundleIds(protectedBundleIds))
            if protectedIds.contains(rule.bundleId) {
                if let done = decide(RailDecision(rail: "protection", outcome: .skip,
                                                  reason: "protected",
                                                  detail: "\(rule.bundleId) is on the never-close protection list")) {
                    return done
                }
            } else {
                decisions.append(RailDecision(rail: "protection", outcome: .pass,
                                              reason: "", detail: "not protected"))
            }
        } else {
            decisions.append(RailDecision(rail: "protection", outcome: .pass,
                                          reason: "", detail: "open rules unaffected by protection"))
        }

        // Rail 3 — dry-run: log the intent, take no action (REQ-SCH-08).
        if rule.dryRun {
            if let done = decide(RailDecision(rail: "dry-run", outcome: .logOnly,
                                              reason: "dry-run",
                                              detail: "would \(intent) (dry-run — nothing executed)")) {
                return done
            }
        } else {
            decisions.append(RailDecision(rail: "dry-run", outcome: .pass,
                                          reason: "", detail: "not a dry run"))
        }

        // Rail 4 — target check: installed? running state sane for the action?
        if !signals.isInstalled(rule.bundleId) {
            if let done = decide(RailDecision(rail: "target", outcome: .skip,
                                              reason: "app-not-found",
                                              detail: "\(rule.bundleId) is not installed; rule paused")) {
                return done
            }
        } else if rule.action == "close" && !signals.isRunning(rule.bundleId) {
            if let done = decide(RailDecision(rail: "target", outcome: .skip,
                                              reason: "not-running",
                                              detail: "\(rule.displayName) is not running; nothing to close")) {
                return done
            }
        } else if rule.action == "open"
                    && (signals.isolatedInstanceRunning(rule) ?? signals.isRunning(rule.bundleId)) {
            // The user's main Chrome being open must not block opening a
            // managed profile, which is a separate process (REQ-SCH-04).
            if let done = decide(RailDecision(rail: "target", outcome: .skip,
                                              reason: "already-open",
                                              detail: "\(rule.displayName) is already open")) {
                return done
            }
        } else {
            decisions.append(RailDecision(rail: "target", outcome: .pass,
                                          reason: "", detail: "target resolvable"))
        }

        // Rail 5 — meeting guard: defer while a meeting is active (REQ-SCH-07).
        if rule.meetingGuard && signals.meetingActive() {
            if let done = decide(RailDecision(rail: "meeting", outcome: .defer,
                                              reason: "meeting-active",
                                              detail: "meeting in progress; holding \(intent)")) {
                return done
            }
        } else if !rule.meetingGuard {
            decisions.append(RailDecision(rail: "meeting", outcome: .pass, reason: "", detail: "guard off"))
        } else {
            // Not detecting is not the same as "no meeting": say so (REQ-SCH-08).
            let (reason, detail): (String, String)
            switch signals.meetingProtection() {
            case .on:
                (reason, detail) = ("", "no meeting")
            case .off:
                (reason, detail) = ("meeting-detection-off",
                                    "meeting detection is switched off; could not check for a meeting")
            case .missingPermission:
                (reason, detail) = ("meeting-detection-no-permission",
                                    "Screen Recording permission is missing; could not check for a meeting")
            }
            decisions.append(RailDecision(rail: "meeting", outcome: .pass, reason: reason, detail: detail))
        }

        // Rail 6 — typing deferral: close rules only, capped at maxDefer.
        // Open rules never defer (opening cannot destroy work).
        if rule.action == "close" && rule.typingDefer && signals.isUserTyping() {
            if deferElapsed >= TimeInterval(rule.maxDefer) {
                decisions.append(RailDecision(rail: "typing", outcome: .pass,
                                              reason: "typing-cap-reached",
                                              detail: "typing deferral capped at \(rule.maxDefer)s; proceeding"))
            } else {
                if let done = decide(RailDecision(rail: "typing", outcome: .defer,
                                                  reason: "user-typing",
                                                  detail: "user is typing; holding \(intent) (cap \(rule.maxDefer)s)")) {
                    return done
                }
            }
        } else {
            decisions.append(RailDecision(rail: "typing", outcome: .pass,
                                          reason: "", detail: rule.action == "close" ? "user not typing" : "open rule never defers"))
        }

        // Rail 7 — execute: engine dispatches via ActionRegistry.
        return RailEvaluation(verdict: .execute, decisions: decisions, intent: intent)
    }
}