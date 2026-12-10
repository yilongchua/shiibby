import AppKit
import Foundation

// MARK: - App catalog (REQ-SCH-14: live enumeration, apps are data)

/// Live catalog of installed + running apps. The rule editor's picker and the
/// engine's fire-time resolution both read from here, so **any app installed
/// on the machine is targetable the day it is installed — no code change**
/// (REQ-SCH-14, ground rule 6: apps are data, not code).
///
/// Enumeration scans the standard app locations; `Bundle(url:)` resolves
/// `bundleIdentifier` + `localizedName`; `NSWorkspace.runningApplications`
/// marks what is currently running. Rescan is on demand (and cheap), so an
/// app installed after shiibby launched appears without a restart.
final class AppCatalog {
    /// Directories scanned for installed apps (deduplicated by bundleId).
    static let scanDirectories: [String] = [
        "/Applications",
        "/System/Applications",
        "/Applications/Utilities",
        NSHomeDirectory() + "/Applications",
    ]

    private(set) var apps: [AppInfo] = []

    /// Injectable for tests (fake enumeration without touching the disk).
    /// Returns (bundleURL, localizedName) pairs.
    var enumerator: () -> [(url: URL, name: String)] = { AppCatalog.scanInstalledApps() }

    /// Injectable for tests (fake running set).
    var runningProvider: () -> [NSRunningApplication] = { NSWorkspace.shared.runningApplications }

    init() { rescan() }

    // MARK: scan

    /// Re-enumerate installed + running apps. Called on demand; safe to call
    /// repeatedly (an app installed after launch shows up on the next scan).
    func rescan() {
        var byBundleId: [String: AppInfo] = [:]
        let runningIds = Set(runningProvider().compactMap { $0.bundleIdentifier })

        for (url, _) in enumerator() {
            guard let bundle = Bundle(url: url),
                  let bundleId = bundle.bundleIdentifier, !bundleId.isEmpty else { continue }
            // Prefer the on-disk bundle's localized display name.
            let displayName = FileManager.default.displayName(atPath: url.path)
            byBundleId[bundleId] = AppInfo(
                bundleId: bundleId,
                displayName: displayName,
                isRunning: runningIds.contains(bundleId),
                path: url.path)
        }
        apps = byBundleId.values.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Default enumerator: walk the standard directories one level deep.
    static func scanInstalledApps() -> [(url: URL, name: String)] {
        var out: [(URL, String)] = []
        let fm = FileManager.default
        for dir in scanDirectories {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(entry)
                out.append((url, (entry as NSString).deletingPathExtension))
            }
        }
        return out
    }

    // MARK: lookup

    func app(bundleId: String) -> AppInfo? { apps.first { $0.bundleId == bundleId } }

    /// Resolve a rule's target at fire time. nil → the engine pauses the rule
    /// with audit `app-not-found` and auto-resumes when the app reappears.
    func resolve(bundleId: String) -> AppInfo? { app(bundleId: bundleId) }

    func isInstalled(bundleId: String) -> Bool { app(bundleId: bundleId) != nil }

    /// Running app for a bundleId, or nil.
    func runningApplication(bundleId: String) -> NSRunningApplication? {
        runningProvider().first { $0.bundleIdentifier == bundleId }
    }

    func isRunning(bundleId: String) -> Bool {
        runningApplication(bundleId: bundleId) != nil
    }
}