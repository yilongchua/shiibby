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
/// launched itself** (tracked PID per profile). It never touches the user's
/// main Chrome or any process it did not spawn.
final class ChromeProfiles {
    static let chromeBundleId = "com.google.Chrome"
    static let chromeDisplayName = "Google Chrome"

    enum Mechanism: String {
        case isolatedInstance = "A"
        case windowSweepBeta = "B"
    }

    /// `~/Library/Application Support/shiibby/chrome/`
    static func profileRoot() -> URL {
        Settings.appSupportDir.appendingPathComponent("chrome", isDirectory: true)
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

    static func profileDirectory(name: String) -> URL {
        profileRoot().appendingPathComponent(sanitizeProfileName(name), isDirectory: true)
    }

    /// Injectable for tests: when set, isolated-instance directories resolve
    /// under this root instead of the real Application Support location.
    var profileRootOverride: URL? = nil

    func resolveProfileDirectory(name: String) -> URL {
        let root = profileRootOverride ?? ChromeProfiles.profileRoot()
        return root.appendingPathComponent(ChromeProfiles.sanitizeProfileName(name), isDirectory: true)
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

    // MARK: mechanism A state — profiles shiibby launched, and their PIDs

    /// profile name → PID of the isolated instance shiibby launched.
    /// In-memory for v1: after a shiibby restart the tracking is lost, and
    /// closeIsolated then refuses (safety: never terminate a Chrome process
    /// shiibby did not launch itself).
    private var isolatedPIDs: [String: pid_t] = [:]

    func trackedPID(profile: String) -> pid_t? {
        isolatedPIDs[profile]
    }

    func isolatedInstanceRunning(profile: String, using executor: AppExecuting) -> Bool {
        guard let pid = isolatedPIDs[profile] else { return false }
        return executor.isPIDAlive(pid)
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
        //   --user-data-dir="<profileRoot>/<profile>" --profile-directory="<profile>"
        let arguments = [
            "--user-data-dir=\(dir.path)",
            "--profile-directory=\(profile)",
        ]

        return executor.openInstance(
            bundleId: ChromeProfiles.chromeBundleId,
            arguments: arguments,
            newInstance: true
        ) { [weak self] pid, _ in
            if let pid = pid {
                self?.isolatedPIDs[profile] = pid
            }
            completion?(pid)
        }
    }

    /// Terminate exactly the isolated instance shiibby launched for this
    /// profile (mechanism A). Refuses when no PID is tracked — never touches
    /// the user's main Chrome or any untracked process.
    func closeIsolated(profile: String, force: Bool, using executor: AppExecuting,
                       completion: @escaping (AppExecutor.CloseResult) -> Void) {
        guard let pid = isolatedPIDs[profile] else {
            return completion(.failed("no-tracked-pid: shiibby has not launched this profile's isolated instance "
                + "(safety: never terminate a Chrome process shiibby did not launch)"))
        }
        guard executor.isPIDAlive(pid) else {
            isolatedPIDs.removeValue(forKey: profile)
            return completion(.notRunning)
        }
        executor.close(bundleId: ChromeProfiles.chromeBundleId, pid: pid, force: force) { [weak self] result in
            switch result {
            case .closed, .forceKilled, .notRunning:
                // The profile may have been relaunched while we waited.
                if self?.isolatedPIDs[profile] == pid { self?.isolatedPIDs.removeValue(forKey: profile) }
            case .deferredBlockedByDialog, .refusedProtected, .failed:
                break
            }
            completion(result)
        }
    }

    /// Forget a tracked PID (e.g. the instance was closed externally).
    func untrack(profile: String) {
        isolatedPIDs.removeValue(forKey: profile)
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