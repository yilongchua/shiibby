import AppKit
import ApplicationServices

/// REQ-BEH-08 (revised true-floor model): the Dock's *visible panel* frame,
/// read via the Accessibility API (opt-in grant — the same one as REQ-BEH-09;
/// shiibby never prompts without a user click). This is the only source that reports the real
/// panel: the Dock's CGWindowList bounds are the full-screen container window,
/// and `NSScreen.visibleFrame` reserves the band across the whole width. The
/// Dock process exposes an `AXList` child whose frame IS the visible pill
/// (verified on this Mac: AX pos=(203,915) size=(1106×57) on a 1512×982
/// display → Cocoa global rect (203, 10, 1106×57)).
///
/// Returns GLOBAL Cocoa coords (bottom-left origin), or nil when Accessibility
/// is not granted, the Dock is not running, the Dock is auto-hidden /
/// side-docked, or the read yields nothing — in which case the pet gets no
/// Dock platform and simply walks the true screen floor (it never floats).
enum DockPanelReader {
    static func panelFrameGlobalCocoa() -> CGRect? {
        guard DesktopIconReader.isTrusted else { return nil }
        guard let dock = NSWorkspace.shared.runningApplications
                .first(where: { $0.bundleIdentifier == "com.apple.dock" }),
              !dock.isTerminated else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        // Cap per-message wait so a busy Dock can't stall the refresh.
        AXUIElementSetMessagingTimeout(app, 1.0)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString,
                                            &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }
        let flip = DesktopIconReader.primaryHeight()
        for el in children {
            guard let pos = DesktopIconReader.pointAttr(el, kAXPositionAttribute as String),
                  let size = DesktopIconReader.sizeAttr(el, kAXSizeAttribute as String) else { continue }
            // The bottom-docked panel is wide and short. A tall child means a
            // side-docked Dock (whose screen floor is untouched anyway —
            // visibleFrame reports no bottom inset) — reject it.
            guard size.width >= 40, size.height >= 16, size.width > size.height else { continue }
            // AX position is top-left origin (y-down) in global display space;
            // flip to Cocoa bottom-left origin using the primary display height
            // (same convention as the desktop-icon reader).
            return CGRect(x: pos.x, y: flip - (pos.y + size.height),
                          width: size.width, height: size.height)
        }
        return nil
    }
}

/// Caches the Dock panel frame off the main thread (same pattern as
/// `DesktopIconCache`): the per-tick platform lookup stays an instant memory
/// read. Refreshes every `interval` seconds on a utility queue. Unlike icon
/// perching this is NOT gated by the Behavior-tab toggle — standing on the
/// Dock is floor geometry (REQ-BEH-08), and it degrades to floor-only on its
/// own whenever the read is unavailable.
final class DockPanelCache {
    private let interval: TimeInterval
    private var timer: Timer?
    private let queue = DispatchQueue(label: "shiibby.dockpanel", qos: .utility)
    private let lock = NSLock()
    private var cached: CGRect?
    private var didLogFirstRead = false

    init(interval: TimeInterval = 5) { self.interval = interval }

    func start() {
        guard timer == nil else { return }   // idempotent — safe to call again
        refreshAsync()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshAsync()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lock.lock(); cached = nil; lock.unlock()   // no stale Dock → pet leaves it
    }

    /// Latest Dock panel frame in global Cocoa coords, or nil. Instant (no AX call).
    func frameGlobalCocoa() -> CGRect? {
        lock.lock(); defer { lock.unlock() }
        return cached
    }

    private func refreshAsync() {
        queue.async { [weak self] in
            guard let self else { return }
            let frame = DockPanelReader.panelFrameGlobalCocoa()
            self.lock.lock(); self.cached = frame; self.lock.unlock()
            if !self.didLogFirstRead {
                self.didLogFirstRead = true
                // One-time diagnostic: after launch, Console shows whether the
                // panel read works (trusted + frame) or degrades to floor-only.
                if let f = frame {
                    NSLog("shiibby: dock panel reader — trusted=\(DesktopIconReader.isTrusted), panel=(\(Int(f.minX)), \(Int(f.minY)) \(Int(f.width))x\(Int(f.height)))")
                } else {
                    NSLog("shiibby: dock panel reader — trusted=\(DesktopIconReader.isTrusted), panel=nil (floor-only)")
                }
            }
        }
    }
}