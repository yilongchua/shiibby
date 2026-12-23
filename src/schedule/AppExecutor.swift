import AppKit
import Foundation

// MARK: - Executor seam (protocol)

/// The injectable seam over AppExecutor: schedule code (SafetyRails,
/// ActionRegistry, ChromeProfiles, ScheduleEngine) talks to this protocol,
/// tests inject fakes, production injects the real `AppExecutor`.
protocol AppExecuting {
    /// Never-close protection predicate (rail 2 defense in depth), merged
    /// list supplied by the engine from Settings.protectedBundleIds +
    /// SafetyRails.builtInProtectedBundleIds.
    var protectionCheck: (String) -> Bool { get set }

    func open(bundleId: String) -> AppExecutor.OpenResult

    /// Launch a NEW instance with command-line arguments — Chrome mechanism A
    /// (`--user-data-dir=…` isolated instance). `completion` delivers the
    /// launched process's PID once the system reports it (async on the main
    /// queue); the synchronous return value only says whether the request
    /// was accepted.
    func openInstance(bundleId: String, arguments: [String], newInstance: Bool,
                      completion: @escaping (pid_t?, AppExecutor.OpenResult) -> Void) -> AppExecutor.OpenResult

    /// Close by bundleId, or by exact PID when given (Chrome isolated
    /// instance — mechanism A: that exact process only, never any other
    /// Chrome process). Graceful `terminate()` first; `SIGKILL` only when
    /// `force` is true AND the app survived the grace period.
    /// Must not block; `completion` arrives on the main thread exactly once,
    /// possibly synchronously.
    func close(bundleId: String, pid: pid_t?, force: Bool,
               completion: @escaping (AppExecutor.CloseResult) -> Void)

    func isRunning(bundleId: String) -> Bool
    func isPIDAlive(_ pid: pid_t) -> Bool
}

// MARK: - App executor (the ONLY module that opens/closes apps)

final class AppExecutor: AppExecuting {
    /// Grace period before a force kill is considered (seconds).
    static let gracePeriodSeconds: TimeInterval = 10

    enum CloseResult: Equatable {
        case closed                      // graceful terminate succeeded (or app already gone)
        case forceKilled                 // force: true + survived grace → SIGKILL
        case deferredBlockedByDialog     // grace expired, app still alive, force: false → defer
        case notRunning                  // nothing to close
        case refusedProtected            // protection list (defense in depth)
        case failed(String)              // could not even send the terminate request
    }

    enum OpenResult: Equatable {
        case opened
        case alreadyRunning
        case failed(String)
    }

    /// Injectable protection check (SafetyRails supplies the merged list:
    /// Settings.protectedBundleIds + built-in defaults). Tests inject fakes.
    var protectionCheck: (String) -> Bool = { _ in false }

    private let workspace: NSWorkspace

    init(workspace: NSWorkspace = .shared) {
        self.workspace = workspace
    }

    // MARK: open

    /// Launch an app by bundleId. Idempotent: if it is already running, the
    /// existing instance is reported (`alreadyRunning`) and nothing is spawned.
    func open(bundleId: String) -> OpenResult {
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundleId) else {
            return .failed("app-not-found:\(bundleId)")
        }
        if let running = workspace.runningApplications.first(where: { $0.bundleIdentifier == bundleId }),
           !running.isTerminated {
            return .alreadyRunning
        }
        var error: (any Error)?
        workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: { _, err in
            error = err
        })
        // openApplication's completion is async on the main queue; for the
        // synchronous contract we treat "no immediate error" as opened and
        // let the catalog's isRunning be the source of truth afterwards.
        if let error = error {
            return .failed("open-failed:\(error.localizedDescription)")
        }
        return .opened
    }

    func openInstance(bundleId: String, arguments: [String], newInstance: Bool,
                      completion: @escaping (pid_t?, AppExecutor.OpenResult) -> Void) -> AppExecutor.OpenResult {
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundleId) else {
            let result = AppExecutor.OpenResult.failed("app-not-found:\(bundleId)")
            completion(nil, result)
            return result
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = newInstance
        config.arguments = arguments
        var error: (any Error)?
        workspace.openApplication(at: url, configuration: config, completionHandler: { app, err in
            error = err
            // AppKit calls back on a background queue; callers expect main.
            DispatchQueue.main.async {
                completion(app?.processIdentifier, err == nil ? .opened : .failed("open-instance-failed:\(err?.localizedDescription ?? "unknown")"))
            }
        })
        if let error = error {
            return .failed("open-instance-failed:\(error.localizedDescription)")
        }
        return .opened
    }

    // MARK: running state

    func isRunning(bundleId: String) -> Bool {
        workspace.runningApplications.contains { $0.bundleIdentifier == bundleId && !$0.isTerminated }
    }

    func isPIDAlive(_ pid: pid_t) -> Bool {
        // POSIX ground truth: NSWorkspace's list refreshes via main-queue
        // notifications and can lag behind an actual exit (live-spike
        // finding 2026-12-11), so never trust it alone for "is this PID
        // still running".
        AppExecutor.processExists(pid)
    }

    // MARK: close

    /// Close an app by bundleId.
    ///
    /// Order of operations (REQ-SCH-03, rail 3):
    /// 1. protection list → refuse (defense in depth; rail 2 already blocked)
    /// 2. not running → `.notRunning`
    /// 3. `terminate()` (graceful quit request; app may show a save dialog)
    /// 4. poll up to `gracePeriodSeconds`; gone → `.closed`
    /// 5. still alive + `force: true` → `SIGKILL` → `.forceKilled`
    /// 6. still alive + `force: false` → `.deferredBlockedByDialog` (never kill)
    ///
    /// - Parameter pid: optional specific process (Chrome isolated instance,
    ///   mechanism A). When given, that exact process is terminated — never
    ///   any other Chrome process.
    ///
    /// Never blocks: the grace period is polled from a main-runloop timer, so
    /// the pet and menus keep running. Call on the main thread; `completion`
    /// arrives there exactly once (synchronously when there is nothing to
    /// wait for).
    func close(bundleId: String, pid: pid_t? = nil, force: Bool = false,
               completion: @escaping (CloseResult) -> Void) {
        if protectionCheck(bundleId) {
            return completion(.refusedProtected)
        }

        let target: NSRunningApplication?
        if let pid = pid {
            // Only ever terminate a process we were explicitly pointed at.
            target = workspace.runningApplications.first {
                $0.processIdentifier == pid && $0.bundleIdentifier == bundleId
            }
        } else {
            target = workspace.runningApplications.first { $0.bundleIdentifier == bundleId && !$0.isTerminated }
        }

        guard let app = target, !app.isTerminated else {
            return completion(.notRunning)
        }

        // SIGKILL the exact process we pointed at (rule opted in).
        let forceKill = {
            kill(app.processIdentifier, SIGKILL)
            AppExecutor.waitForExit(app: app, seconds: 2) { _ in completion(.forceKilled) }
        }

        // Graceful first: a polite quit request. The app can save documents,
        // show "unsaved changes", or refuse.
        guard app.terminate() else {
            // terminate() rejected: the app may already be gone or mid-quit.
            if !AppExecutor.processExists(app.processIdentifier) { return completion(.closed) }
            if force { return forceKill() }
            return completion(.failed("terminate-request-rejected:\(bundleId)"))
        }

        AppExecutor.waitForExit(app: app, seconds: Self.gracePeriodSeconds) { exited in
            if exited { return completion(.closed) }
            // Grace expired and the app is still alive (likely a dialog).
            if force { return forceKill() }
            completion(.deferredBlockedByDialog)
        }
    }

    /// Poll from the main runloop until the process is gone (true) or
    /// `seconds` pass (false).
    ///
    /// `kill(pid, 0)` is the ground truth: `isTerminated` can lag behind an
    /// actual exit (live-spike finding 2026-12-11), so it is only a fast path.
    /// Uptime, not wall clock: time asleep must not use up the grace period.
    private static func waitForExit(app: NSRunningApplication, seconds: TimeInterval,
                                    completion: @escaping (Bool) -> Void) {
        let pid = app.processIdentifier
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        let timer = Timer(timeInterval: 0.25, repeats: true) { t in
            let exited = app.isTerminated || !processExists(pid)
            guard exited || ProcessInfo.processInfo.systemUptime >= deadline else { return }
            t.invalidate()
            completion(exited)
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// POSIX process existence — runloop-independent ground truth.
    /// ESRCH → gone; EPERM → exists but not signalable by us (still alive).
    static func processExists(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }
}