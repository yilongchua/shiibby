import AppKit
import ApplicationServices

/// REQ-BEH-09 position source — **opt-in Accessibility** (operator's choice,
/// 2026-12-11). Reads Finder desktop-icon frames through the Accessibility API
/// so the pet can perch on icon tops.
///
/// Privacy contract: shiibby **never** prompts without a user click (the
/// Setup tab, REQ-SYS-07). This reader only checks
/// `AXIsProcessTrusted()` (no prompt option) and, when the user has not granted
/// Accessibility in System Settings ▸ Privacy & Security ▸ Accessibility — or
/// Finder is absent, or the tree yields nothing — returns an empty list, so the
/// feature stays inert and floor/Dock-only behaviour (v0) is unchanged. The user
/// opts in from Settings ▸ Setup or System Settings.
enum DesktopIconReader {
    /// True only once the user has granted Accessibility to this app. Never prompts.
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Best-effort Finder desktop-icon frames in GLOBAL Cocoa coordinates
    /// (bottom-left origin, y-up). Empty when not trusted / Finder missing /
    /// nothing found. Cross-process AX calls are slow — call OFF the main thread
    /// (see `DesktopIconCache`) and cache the result.
    static func iconFramesGlobalCocoa() -> [CGRect] {
        guard isTrusted else { return [] }
        guard let finder = NSWorkspace.shared.runningApplications
                .first(where: { $0.bundleIdentifier == "com.apple.finder" }),
              !finder.isTerminated else { return [] }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        // Cap per-message wait so a busy Finder can't stall the refresh.
        AXUIElementSetMessagingTimeout(app, 1.0)
        let flip = primaryHeight()
        var out: [CGRect] = []
        var visited = 0
        collect(app, depth: 0, flip: flip, visited: &visited, into: &out)
        return out
    }

    /// Pure, unit-testable conversion: GLOBAL Cocoa icon rects → FSM screen-local
    /// `Platform`s for a screen whose floor sits `floorOffset` above its bottom.
    /// Keeps only icons on this screen whose top edge is above the floor; the
    /// platform spans the icon width inset slightly toward centre; `topY` is the
    /// icon's top edge expressed as a height above the floor (feet rest there).
    static func platforms(from frames: [CGRect], screen: CGRect,
                          floorOffset: CGFloat,
                          minTopAboveFloor: CGFloat = 40,
                          minWidth: CGFloat = 28) -> [Platform] {
        var result: [Platform] = []
        for r in frames {
            // Must overlap this screen both horizontally and vertically.
            guard r.maxX > screen.minX, r.minX < screen.maxX,
                  r.midY > screen.minY, r.midY < screen.maxY else { continue }
            let topY = r.maxY - screen.minY - floorOffset       // y-up top edge above floor
            guard topY >= minTopAboveFloor else { continue }     // ignore the Dock/floor band
            let inset = min(14, r.width * 0.2)
            let minX = r.minX - screen.minX + inset
            let maxX = r.maxX - screen.minX - inset
            guard maxX - minX >= minWidth else { continue }
            result.append(Platform(minX: minX, maxX: maxX, topY: topY))
        }
        return result
    }

    // MARK: - AX tree walk

    private static func collect(_ el: AXUIElement, depth: Int, flip: CGFloat,
                                visited: inout Int, into out: inout [CGRect]) {
        if depth > 16 || visited > 6000 { return }
        visited += 1
        let role = stringAttr(el, kAXRoleAttribute as String)
        // Don't descend into TITLED Finder windows — their icon-view contents are
        // file-browser icons, not the desktop. An untitled window may be the
        // desktop container, so we still descend into those.
        if role == (kAXWindowRole as String) {
            if let t = stringAttr(el, kAXTitleAttribute as String), !t.isEmpty { return }
        }
        if let rect = iconRect(el, role: role, flip: flip) {
            out.append(rect)
            return                       // an icon has no perchable children
        }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for c in children {
                collect(c, depth: depth + 1, flip: flip, visited: &visited, into: &out)
            }
        }
    }

    /// A desktop icon: an `AXImage` (or filename-bearing) element with a plausible
    /// icon size, converted from AX top-left-origin global coords to Cocoa
    /// bottom-left-origin global coords.
    private static func iconRect(_ el: AXUIElement, role: String?, flip: CGFloat) -> CGRect? {
        let looksLikeIcon = (role == (kAXImageRole as String)) || hasAttr(el, "AXFilename")
        guard looksLikeIcon else { return nil }
        guard let pos = pointAttr(el, kAXPositionAttribute as String),
              let size = sizeAttr(el, kAXSizeAttribute as String) else { return nil }
        guard size.width >= 24, size.width <= 320,
              size.height >= 24, size.height <= 320 else { return nil }
        // AX position is top-left origin (y-down) in the global display space;
        // flip to Cocoa bottom-left origin using the primary display height.
        return CGRect(x: pos.x, y: flip - (pos.y + size.height),
                      width: size.width, height: size.height)
    }

    // MARK: - attribute helpers

    /// Flip constant for AX(top-left) → Cocoa(bottom-left): the primary
    /// (menu-bar / zero-origin) display's height. Shared with DockPanelReader.
    static func primaryHeight() -> CGFloat {
        (NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first)?
            .frame.height ?? 0
    }

    private static func stringAttr(_ el: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private static func hasAttr(_ el: AXUIElement, _ attr: String) -> Bool {
        var ref: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success && ref != nil
    }

    static func pointAttr(_ el: AXUIElement, _ attr: String) -> CGPoint? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success,
              let v = ref, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        guard AXValueGetValue(v as! AXValue, .cgPoint, &p) else { return nil }
        return p
    }

    static func sizeAttr(_ el: AXUIElement, _ attr: String) -> CGSize? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success,
              let v = ref, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        guard AXValueGetValue(v as! AXValue, .cgSize, &s) else { return nil }
        return s
    }
}

/// Caches desktop-icon frames off the main thread so the per-tick platform
/// provider stays cheap (REQ-BEH-09). Refreshes every `interval` seconds on a
/// utility queue; `framesGlobalCocoa()` returns the last snapshot instantly.
final class DesktopIconCache {
    private let interval: TimeInterval
    private var timer: Timer?
    private let queue = DispatchQueue(label: "shiibby.desktopicons", qos: .utility)
    private let lock = NSLock()
    private var cached: [CGRect] = []
    private var didLogFirstRead = false

    init(interval: TimeInterval = 5) { self.interval = interval }

    func start() {
        guard timer == nil else { return }   // idempotent — safe to call on every Save
        refreshAsync()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshAsync()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lock.lock(); cached = []; lock.unlock()   // drop stale frames so the pet leaves the icons
    }

    /// Latest desktop-icon frames in global Cocoa coords. Instant (no AX call).
    func framesGlobalCocoa() -> [CGRect] {
        lock.lock(); defer { lock.unlock() }
        return cached
    }

    private func refreshAsync() {
        queue.async { [weak self] in
            guard let self else { return }
            let frames = DesktopIconReader.iconFramesGlobalCocoa()
            self.lock.lock(); self.cached = frames; self.lock.unlock()
            if !self.didLogFirstRead {
                self.didLogFirstRead = true
                // One-time diagnostic: after the user grants Accessibility and
                // relaunches, Console shows whether the read works + icon count.
                NSLog("shiibby: desktop-icon reader — trusted=\(DesktopIconReader.isTrusted), icons=\(frames.count)")
            }
        }
    }
}
