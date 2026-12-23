import Foundation

// MARK: - Action + scope registries (REQ-SCH-15, ground rule 6)

/// String-keyed dispatch: a new action or scope is a new registry entry —
/// the engine never grows a switch. Unknown action/scope → audit + skip,
/// never crash.

/// Typed scope. `chromeProfile:<name>` is the canonical form from
/// Settings.swift; `chromeProfile(name)` (wireframes.md §5 notation) also
/// resolves.
enum ResolvedScope: Equatable {
    case wholeApp
    case chromeProfile(name: String)
    case unknown(raw: String)
}

/// Everything an action handler needs to do its job. Handlers receive this
/// instead of touching globals — execution goes through the `AppExecuting`
/// seam (ground rule 4: only AppExecutor spawns processes).
struct ActionContext {
    let rule: Rule
    let scope: ResolvedScope
    let executor: AppExecuting
    let chrome: ChromeProfiles
    let now: Date
}

/// What an undo would relaunch, if the executed action closed something.
/// The engine turns this into a concrete relaunch closure + UndoBar entry.
enum UndoPlan: Equatable {
    case reopenApp(bundleId: String)
    case relaunchIsolatedProfile(name: String)
}

struct ActionResult {
    enum Kind: String { case executed, skipped, failed }

    let kind: Kind
    let reason: String    // machine token: "closed", "already-open", "blocked-by-dialog", ...
    let detail: String    // human-readable sentence for the audit log
    let undo: UndoPlan?   // non-nil for successful closes → engine offers 60 s undo
}

/// One dispatchable action. Registered by string key, never switched on.
/// `perform` must not block the main thread; it calls its completion there
/// exactly once, possibly synchronously.
struct ActionHandler {
    let action: String
    let perform: (ActionContext, @escaping (ActionResult) -> Void) -> Void
}

/// Resolves scope strings to typed scopes. Registered per-prefix; unknown
/// prefixes resolve to `.unknown(raw)`.
struct ScopeResolver {
    let prefix: String
    let resolve: (_ raw: String) -> ResolvedScope?
}

final class ActionRegistry {
    private(set) var actions: [String: ActionHandler] = [:]
    private(set) var scopeResolvers: [ScopeResolver] = []

    // MARK: registration

    func register(_ handler: ActionHandler) {
        actions[handler.action] = handler
    }

    func registerScope(_ resolver: ScopeResolver) {
        scopeResolvers.append(resolver)
    }

    // MARK: lookup

    func handler(for action: String) -> ActionHandler? {
        actions[action]
    }

    func resolveScope(_ raw: String) -> ResolvedScope {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == "wholeApp" {
            return .wholeApp
        }
        for resolver in scopeResolvers {
            if trimmed.hasPrefix(resolver.prefix),
               let resolved = resolver.resolve(trimmed) {
                return resolved
            }
        }
        return .unknown(raw: raw)
    }

    // MARK: default v1 registry

    /// The v1 registry: actions "open" / "close" and the "chromeProfile"
    /// scope resolver. Execution happens inside the handlers via the
    /// executor seam — Chrome profile scopes use mechanism A (isolated
    /// instances); mechanism B is detection-only beta (see ChromeProfiles).
    static func makeDefault() -> ActionRegistry {
        let registry = ActionRegistry()

        registry.register(ActionHandler(action: "open") { ctx, done in
            done(openHandler(ctx))
        })

        registry.register(ActionHandler(action: "close") { ctx, done in
            closeHandler(ctx, done)
        })

        registry.registerScope(ScopeResolver(prefix: "chromeProfile") { raw in
            // Canonical form from Settings.swift: "chromeProfile:<name>".
            // Also accept the wireframes.md §5 notation "chromeProfile(<name>)".
            if raw.hasPrefix("chromeProfile:") {
                let name = String(raw.dropFirst("chromeProfile:".count))
                return name.isEmpty ? nil : .chromeProfile(name: name)
            }
            if raw.hasPrefix("chromeProfile("), raw.hasSuffix(")") {
                let name = String(raw.dropFirst("chromeProfile(".count).dropLast())
                return name.isEmpty ? nil : .chromeProfile(name: name)
            }
            return nil
        })

        return registry
    }
}

// MARK: - Default handlers (registry-internal; the engine stays switch-free)

private func openHandler(_ ctx: ActionContext) -> ActionResult {
    switch ctx.scope {
    case .wholeApp:
        let result = ctx.executor.open(bundleId: ctx.rule.bundleId)
        switch result {
        case .opened:
            return ActionResult(kind: .executed, reason: "launched",
                                detail: "launched \(ctx.rule.displayName)", undo: nil)
        case .alreadyRunning:
            return ActionResult(kind: .skipped, reason: "already-open",
                                detail: "\(ctx.rule.displayName) was already open", undo: nil)
        case .failed(let reason):
            return ActionResult(kind: .failed, reason: reason,
                                detail: "open failed: \(reason)", undo: nil)
        }
    case .chromeProfile(let name):
        let result = ctx.chrome.launchIsolated(profile: name, using: ctx.executor)
        switch result {
        case .opened:
            return ActionResult(kind: .executed, reason: "launched-isolated",
                                detail: "launched isolated instance for profile \(name)", undo: nil)
        case .alreadyRunning:
            return ActionResult(kind: .skipped, reason: "already-open",
                                detail: "profile \(name) isolated instance was already open", undo: nil)
        case .failed(let reason):
            return ActionResult(kind: .failed, reason: reason,
                                detail: "profile launch failed: \(reason)", undo: nil)
        }
    case .unknown(let raw):
        return ActionResult(kind: .skipped, reason: "unknown-scope",
                            detail: "scope \"\(raw)\" is not supported", undo: nil)
    }
}

private func closeHandler(_ ctx: ActionContext, _ done: @escaping (ActionResult) -> Void) {
    switch ctx.scope {
    case .wholeApp:
        ctx.executor.close(bundleId: ctx.rule.bundleId, pid: nil, force: ctx.rule.force) { result in
            done(closeResult(result, ctx))
        }
    case .chromeProfile(let name):
        ctx.chrome.closeIsolated(profile: name, force: ctx.rule.force, using: ctx.executor) { result in
            done(profileCloseResult(result, name))
        }
    case .unknown(let raw):
        done(ActionResult(kind: .skipped, reason: "unknown-scope",
                          detail: "scope \"\(raw)\" is not supported", undo: nil))
    }
}

private func closeResult(_ result: AppExecutor.CloseResult, _ ctx: ActionContext) -> ActionResult {
    switch result {
    case .closed:
        return ActionResult(kind: .executed, reason: "closed",
                            detail: "closed \(ctx.rule.displayName) gracefully",
                            undo: .reopenApp(bundleId: ctx.rule.bundleId))
    case .forceKilled:
        return ActionResult(kind: .executed, reason: "force-killed",
                            detail: "closed \(ctx.rule.displayName) after force kill (rule opted in)",
                            undo: .reopenApp(bundleId: ctx.rule.bundleId))
    case .deferredBlockedByDialog:
        return ActionResult(kind: .skipped, reason: "blocked-by-dialog",
                            detail: "\(ctx.rule.displayName) blocked by a dialog; close deferred, never killed",
                            undo: nil)
    case .notRunning:
        return ActionResult(kind: .skipped, reason: "not-running",
                            detail: "\(ctx.rule.displayName) was not running", undo: nil)
    case .refusedProtected:
        return ActionResult(kind: .skipped, reason: "protected",
                            detail: "\(ctx.rule.bundleId) refused close (protection list, defense in depth)",
                            undo: nil)
    case .failed(let reason):
        return ActionResult(kind: .failed, reason: reason,
                            detail: "close failed: \(reason)", undo: nil)
    }
}

private func profileCloseResult(_ result: AppExecutor.CloseResult, _ name: String) -> ActionResult {
    switch result {
    case .closed:
        return ActionResult(kind: .executed, reason: "closed",
                            detail: "closed isolated instance for profile \(name)",
                            undo: .relaunchIsolatedProfile(name: name))
    case .forceKilled:
        return ActionResult(kind: .executed, reason: "force-killed",
                            detail: "force-killed isolated instance for profile \(name)",
                            undo: .relaunchIsolatedProfile(name: name))
    case .deferredBlockedByDialog:
        return ActionResult(kind: .skipped, reason: "blocked-by-dialog",
                            detail: "profile \(name) instance blocked by a dialog; close deferred, never killed",
                            undo: nil)
    case .notRunning:
        return ActionResult(kind: .skipped, reason: "not-running",
                            detail: "profile \(name) isolated instance was not running", undo: nil)
    case .refusedProtected:
        return ActionResult(kind: .skipped, reason: "protected",
                            detail: "profile \(name) refused close (protection list)", undo: nil)
    case .failed(let reason):
        return ActionResult(kind: .failed, reason: reason,
                            detail: "profile close failed: \(reason)", undo: nil)
    }
}
