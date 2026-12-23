import AppKit
import Foundation

// MARK: - Chrome profile targeting (REQ-SCH-04)

/// Chrome runs as ONE browser process; profiles are windows inside it, and
/// Chrome's AppleScript dictionary exposes no per-profile window property.
/// Two mechanisms exist (wireframes.md §5):
///
/// - **Mechanism A — isolated instances (recommended, reliable):** shiibby
///   launches the managed profile as its own Chrome instance with a dedicated
///   `--user-data-dir` under `~/Library/Application Support/shiibby/chrome/
///   <profile>`. Separate process → graceful terminate() closes exactly that
///   profile. Cost: first-run logins per managed profile (no sync with main
///   Chrome).
/// - **Mechanism B — window sweep (best-effort, labeled beta):** enumerate
///   windows (CGWindowListCopyWindowInfo) and match user-configured title
///   patterns. Unreliable — window titles don't carry profile identity.
///   Phase 3 ships B as **detection only**; closing another process's
///   windows would need Accessibility/Automation (TCC) permission, which
///   shiibby does not request.
///
/// Safety invariant: shiibby only ever terminates a Chrome process **it
/// launched itself**. PID, process start time and `--user-data-dir` must all
/// match what was recorded at launch, checked again right before every close
/// (the PID may have been reused, even by the user's main Chrome). Any doubt
/// means it is left alone. The record survives a shiibby restart.
final class ChromeProfiles {
    static let chromeBundleId = "com.google.Chrome"
    static let chromeDisplayName = "Google Chrome"

    enum Mechanism: String {
        case isolatedInstance = "A"
        case windowSweepBeta = "B"
    }

    /// Profile names become directory names; only path-unsafe characters are
    /// replaced (human-readable names like "Profile 2" are preserved).
    static func sanitizeProfileName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_."))
        var out = String()
        for scalar in name.unicodeScalars {
            out.append(allowed.contains(scalar) ? Character(scalar) : "-")
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed == "." || trimmed == ".." ? "profile" : trimmed
    }

    /// `<app support>/chrome/<profile>`
    func resolveProfileDirectory(name: String) -> URL {
        appSupportDir.appendingPathComponent("chrome", isDirectory: true)
            .appendingPathComponent(ChromeProfiles.sanitizeProfileName(name), isDirectory: true)
    }

    private let appSupportDir: URL
    private let inspector: ProcessInspecting
    private var stateURL: URL { appSupportDir.appendingPathComponent("chrome-instances.json") }

    /// Tests must pass a temporary folder and a fake inspector.
    init(appSupportDir: URL = Settings.appSupportDir,
         inspector: ProcessInspecting = SystemProcessInspector()) {
        self.appSupportDir = appSupportDir
        self.inspector = inspector
        // Unreadable → nothing is tracked, so nothing can be closed.
        if let data = try? Data(contentsOf: stateURL),
           let saved = try? JSONDecoder().decode([String: Instance].self, from: data) {
            instances = saved
        }
    }

    /// Which mechanism is usable — shown in the rule editor and used to pick
    /// the execution path ("shiibby detects at rule-creation time which
    /// mechanism is usable and says so").
    static func detectMechanism(chromeInstalled: Bool) -> Mechanism {
        chromeInstalled ? .isolatedInstance : .windowSweepBeta
    }

    static func mechanismLabel(_ mechanism: Mechanism) -> String {
        switch mechanism {
        case .isolatedInstance: return "mechanism A (isolated instance)"
        case .windowSweepBeta: return "mechanism B (window sweep — beta)"
        }
    }

    // MARK: mechanism A state — instances shiibby launched

    private struct Instance: Codable, Equatable {
        let pid: pid_t
        let startTime: Int64
        let userDataDir: String
    }

    /// profile name → the instance shiibby launched, persisted in `stateURL`.
    private var instances: [String: Instance] = [:]

    private enum Check { case ours(pid_t), gone, unverified }

    /// Is the recorded process still the one shiibby launched?
    private func check(_ instance: Instance, profile: String, using executor: AppExecuting) -> Check {
        guard executor.isPIDAlive(instance.pid) else { return .gone }
        guard let identity = inspector.identity(of: instance.pid) else { return .unverified }
        // Another start time means another process: ours has exited.
        guard identity.startTime == instance.startTime else { return .gone }
        let dir = resolveProfileDirectory(name: profile).path
        guard instance.userDataDir == dir,
              Self.userDataDirs(in: identity.arguments) == [dir] else { return .unverified }
        return .ours(instance.pid)
    }

    private static let userDataDirFlag = "--user-data-dir="
    private static func userDataDirs(in arguments: [String]) -> [String] {
        arguments.filter { $0.hasPrefix(userDataDirFlag) }.map { String($0.dropFirst(userDataDirFlag.count)) }
    }

    private func setInstance(_ instance: Instance?, profile: String) {
        guard instances[profile] != instance else { return }
        instances[profile] = instance
        do {
            try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
            try JSONEncoder().encode(instances).write(to: stateURL, options: [.atomic])
        } catch {
            // Safe either way: a stale record never passes `check`.
            NSLog("shiibby: could not save Chrome tracking: \(error.localizedDescription)")
        }
    }

    func trackedPID(profile: String) -> pid_t? {
        instances[profile]?.pid
    }

    func isolatedInstanceRunning(profile: String, using executor: AppExecuting) -> Bool {
        guard let instance = instances[profile],
              case .ours = check(instance, profile: profile, using: executor) else { return false }
        return true
    }

    // MARK: mechanism A — launch / close

    /// Launch the managed profile as its own Chrome instance (mechanism A).
    /// The dedicated user-data-dir guarantees a separate process; the PID is
    /// tracked when the system reports it (async completion).
    @discardableResult
    func launchIsolated(profile: String, using executor: AppExecuting,
                        completion: ((pid_t?) -> Void)? = nil) -> AppExecutor.OpenResult {
        let dir = resolveProfileDirectory(name: profile)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // wireframes.md §5 mechanism A command line, expressed through
        // NSWorkspace.OpenConfiguration.arguments (no shell-out):
        //   --user-data-dir="<app support>/chrome/<profile>" --profile-directory="<profile>"
        let arguments = [
            Self.userDataDirFlag + dir.path,
            "--profile-directory=\(profile)",
        ]

        return executor.openInstance(
            bundleId: ChromeProfiles.chromeBundleId,
            arguments: arguments,
            newInstance: true
        ) { [weak self] pid, _ in
            if let self, let pid {
                // Record it only if it really is the instance we asked for.
                if let identity = self.inspector.identity(of: pid),
                   Self.userDataDirs(in: identity.arguments) == [dir.path] {
                    self.setInstance(Instance(pid: pid, startTime: identity.startTime,
                                              userDataDir: dir.path), profile: profile)
                } else {
                    NSLog("shiibby: launched Chrome (pid \(pid)) could not be verified; it won't be closed")
                }
            }
            completion?(pid)
        }
    }

    /// Terminate exactly the isolated instance shiibby launched for this
    /// profile (mechanism A). Refuses when no PID is tracked — never touches
    /// the user's main Chrome or any untracked process.
    func closeIsolated(profile: String, force: Bool, using executor: AppExecuting,
                       completion: @escaping (AppExecutor.CloseResult) -> Void) {
        guard let instance = instances[profile] else {
            return completion(.failed("no-tracked-pid: shiibby has not launched this profile's isolated instance "
                + "(safety: never terminate a Chrome process shiibby did not launch)"))
        }
        let pid: pid_t
        switch check(instance, profile: profile, using: executor) {
        case .ours(let verified):
            pid = verified
        case .gone:
            setInstance(nil, profile: profile)
            return completion(.notRunning)
        case .unverified:
            return completion(.failed("identity-unverified: process \(instance.pid) could not be confirmed as the "
                + "Chrome instance shiibby launched, so it was left open"))
        }
        executor.close(bundleId: ChromeProfiles.chromeBundleId, pid: pid, force: force) { [weak self] result in
            switch result {
            case .closed, .forceKilled, .notRunning:
                // The profile may have been relaunched while we waited.
                if self?.instances[profile] == instance { self?.setInstance(nil, profile: profile) }
            case .deferredBlockedByDialog, .refusedProtected, .failed:
                break
            }
            completion(result)
        }
    }

    /// Forget a tracked PID (e.g. the instance was closed externally).
    func untrack(profile: String) {
        setInstance(nil, profile: profile)
    }

    // MARK: mechanism B — window sweep (beta, detection only)

    struct WindowMatch: Equatable {
        let windowID: Int
        let ownerPID: pid_t
        let title: String
    }

    /// Enumerate Chrome windows whose titles contain any of `titlePatterns`
    /// (empty patterns = all Chrome windows). Read-only detection — window
    /// titles require Screen Recording permission on modern macOS and don't
    /// carry profile identity, which is why B is beta.
    static func sweepWindows(ownerPID: pid_t? = nil, titlePatterns: [String]) -> [WindowMatch] {
        guard let infoList = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var out: [WindowMatch] = []
        for info in infoList {
            // Dictionary keys are the documented CGWindow.h constant values;
            // string literals avoid CFString-bridging ambiguity.
            guard let ownerName = info["kCGWindowOwnerName"] as? String,
                  ownerName == chromeDisplayName else { continue }
            let infoPID = (info["kCGWindowOwnerPID"] as? NSNumber)?.int32Value ?? 0
            if let ownerPID = ownerPID, pid_t(ownerPID) != ownerPID { continue }
            let title = info["kCGWindowName"] as? String ?? ""
            if !titlePatterns.isEmpty,
               !titlePatterns.contains(where: { title.localizedCaseInsensitiveContains($0) }) {
                continue
            }
            let windowID = (info["kCGWindowNumber"] as? NSNumber)?.intValue ?? 0
            out.append(WindowMatch(windowID: windowID, ownerPID: pid_t(infoPID), title: title))
        }
        return out
    }
}