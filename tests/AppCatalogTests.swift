import AppKit
import Foundation

// MARK: - AppCatalog tests (REQ-SCH-14): live enumeration, dedupe, sort,
// rescan-on-demand (an app installed after launch must appear). The catalog
// seams (enumerator / runningProvider) keep tests off the real disk except
// for the final real-machine smoke checks.

private func catExpect(_ cond: Bool, _ msg: String, _ failures: inout [String]) {
    if !cond { failures.append(msg) }
}

private final class CatAppBox {
    var apps: [(url: URL, name: String)] = []
}

private func catMakeFakeApp(in dir: URL, name: String, bundleId: String) -> URL {
    let appURL = dir.appendingPathComponent(name + ".app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>CFBundleIdentifier</key><string>\(bundleId)</string>
        <key>CFBundleName</key><string>\(name)</string>
        <key>CFBundleExecutable</key><string>\(name)</string>
        <key>CFBundlePackageType</key><string>APPL</string>
    </dict>
    </plist>
    """
    try? plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
    return appURL
}

public func runAppCatalogTests() -> [String] {
    var failures: [String] = []

    // 1. Scan-directory contract (folder-structure / REQ-SCH-14).
    catExpect(AppCatalog.scanDirectories
        == ["/Applications", "/System/Applications", "/Applications/Utilities",
            NSHomeDirectory() + "/Applications"],
        "scanDirectories covers the four standard locations, got \(AppCatalog.scanDirectories)", &failures)

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("shiibby-catalogtests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let box = CatAppBox()
    let catalog = AppCatalog()
    catalog.enumerator = { box.apps }
    catalog.runningProvider = { [] }

    // 2. Enumeration: bundleId + path resolve, sorted by displayName.
    let zebra = catMakeFakeApp(in: tempDir, name: "Zebra", bundleId: "com.test.zebra")
    let apple = catMakeFakeApp(in: tempDir, name: "Apple", bundleId: "com.test.apple")
    box.apps = [(url: zebra, name: "Zebra"), (url: apple, name: "Apple")]
    catalog.rescan()
    catExpect(catalog.apps.count == 2, "two apps enumerated, got \(catalog.apps.count)", &failures)
    catExpect(catalog.apps.map { $0.bundleId } == ["com.test.apple", "com.test.zebra"],
              "apps sorted by displayName (Apple < Zebra), got \(catalog.apps.map { $0.bundleId })", &failures)
    catExpect(catalog.isInstalled(bundleId: "com.test.apple") && catalog.isInstalled(bundleId: "com.test.zebra"),
              "isInstalled true for enumerated apps", &failures)
    catExpect(!catalog.isInstalled(bundleId: "com.test.missing"), "isInstalled false for unknown bundle", &failures)
    catExpect(catalog.app(bundleId: "com.test.nope") == nil, "app() nil for unknown bundle", &failures)
    if let resolved = catalog.resolve(bundleId: "com.test.zebra") {
        catExpect(resolved.path?.hasSuffix("Zebra.app") == true,
                  "resolve carries the bundle path, got \(resolved.path ?? "nil")", &failures)
        catExpect(!resolved.displayName.isEmpty, "displayName populated", &failures)
    } else {
        catExpect(false, "resolve(bundleId:) returns the AppInfo", &failures)
    }
    catExpect(catalog.apps.allSatisfy { !$0.isRunning }, "runningProvider [] → nothing marked running", &failures)
    catExpect(!catalog.isRunning(bundleId: "com.test.apple"), "isRunning false with empty running set", &failures)
    catExpect(catalog.runningApplication(bundleId: "com.test.apple") == nil,
              "runningApplication nil with empty running set", &failures)

    // 3. Dedupe by bundleId (same app visible via two paths → one entry).
    let appleDup = catMakeFakeApp(in: tempDir, name: "Apple Copy", bundleId: "com.test.apple")
    box.apps.append((url: appleDup, name: "Apple Copy"))
    catalog.rescan()
    catExpect(catalog.apps.count == 2, "duplicate bundleId collapses to one entry, got \(catalog.apps.count)", &failures)

    // 4. Malformed entries are skipped without crashing.
    let junkApp = tempDir.appendingPathComponent("Junk.app", isDirectory: true)
    try? FileManager.default.createDirectory(at: junkApp, withIntermediateDirectories: true) // no Info.plist
    box.apps.append((url: junkApp, name: "Junk"))
    box.apps.append((url: tempDir.appendingPathComponent("readme.txt"), name: "readme"))
    catalog.rescan()
    catExpect(catalog.apps.count == 2, "bundleless/junk entries skipped, got \(catalog.apps.count)", &failures)

    // 5. REQ-SCH-14: an app installed AFTER launch appears on rescan.
    box.apps = [(url: apple, name: "Apple")]
    catalog.rescan()
    catExpect(!catalog.isInstalled(bundleId: "com.test.late"), "late app absent before install", &failures)
    let late = catMakeFakeApp(in: tempDir, name: "Late", bundleId: "com.test.late")
    box.apps.append((url: late, name: "Late"))
    catalog.rescan()
    catExpect(catalog.isInstalled(bundleId: "com.test.late"),
              "app installed after launch appears after rescan (REQ-SCH-14)", &failures)

    // 6. Real-machine smoke (read-only): the default catalog finds apps on
    //    this machine and resolves real bundle identifiers.
    let real = AppCatalog()
    catExpect(!real.apps.isEmpty, "default scan finds installed apps on this machine", &failures)
    let scanned = AppCatalog.scanInstalledApps()
    catExpect(!scanned.isEmpty, "scanInstalledApps non-empty", &failures)
    catExpect(scanned.allSatisfy { $0.url.pathExtension == "app" },
              "every scanned entry is a .app bundle", &failures)
    if FileManager.default.fileExists(atPath: "/System/Applications/Calculator.app") {
        catExpect(real.isInstalled(bundleId: "com.apple.calculator"),
                  "Calculator resolves via the default catalog", &failures)
    }
    if FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app") {
        catExpect(real.isInstalled(bundleId: "com.google.Chrome"),
                  "Chrome (installed on this machine) resolves via the default catalog", &failures)
    }

    return failures
}