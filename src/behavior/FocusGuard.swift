import AppKit

/// Focus-guard signals (REQ-BEH-04/05): the pet hides instantly while the
/// user is typing, a fullscreen app is frontmost, or a media app is active.
/// Pure signal aggregation — the FSM consumes `shouldHide`.
///
/// v0 detection sources:
///  - typing: recent keyDown events observed via a local monitor (the pet is
///    a non-activating panel, so we watch global events too where permitted;
///    without Accessibility permission the local monitor still covers keys
///    typed while shiibby has focus — degradation is documented, not fatal).
///  - fullscreen: frontmost window frame covers ≥ settings.fullscreenRatio of
///    its screen (CGWindowListCopyWindowInfo, no special permission needed).
///  - media: frontmost app bundle id ∈ settings.mediaAppBundleIds.
final class FocusGuard {
    private var lastKeyTime: CFTimeInterval = -.greatestFiniteMagnitude
    private var fullscreenRatio: CGFloat = 0.98
    private var typingWindow: CFTimeInterval = 3.0
    private var mediaBundleIds: Set<String> = []
    private var fullscreenEnabled = true
    private var typingEnabled = true
    private var mediaEnabled = true

    /// Set by the controller when the pet window itself receives a key event.
    func noteLocalKey() {
        lastKeyTime = CACurrentMediaTime()
    }

    func configure(fullscreenRatio: CGFloat, typingWindow: CFTimeInterval, mediaBundleIds: [String],
                   typingEnabled: Bool = true) {
        self.typingEnabled = typingEnabled
        self.fullscreenRatio = fullscreenRatio
        self.typingWindow = typingWindow
        self.mediaBundleIds = Set(mediaBundleIds)
    }

    var isTyping: Bool {
        guard typingEnabled else { return false }
        return CACurrentMediaTime() - lastKeyTime < typingWindow
    }

    /// Fullscreen detection via the window list: a layer-0 window of the
    /// frontmost app covering ≥ ratio of its screen counts. Result cached for
    /// `cacheTTL` seconds — the FSM asks every tick (60 Hz) and
    /// CGWindowListCopyWindowInfo is not free.
    private var fullscreenCache: (time: CFTimeInterval, value: Bool)?
    private let cacheTTL: CFTimeInterval = 0.5

    func isFullscreenFrontmost() -> Bool {
        guard fullscreenEnabled else { return false }
        let now = CACurrentMediaTime()
        if let cache = fullscreenCache, now - cache.time < cacheTTL {
            return cache.value
        }
        let value = computeFullscreen()
        fullscreenCache = (now, value)
        return value
    }

    private func computeFullscreen() -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return false }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let screens = NSScreen.screens
        for w in info {
            guard let ownerPID = w[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == frontApp.processIdentifier,
                  let layer = w[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = boundsDict["X"], let y = boundsDict["Y"],
                  let wid = boundsDict["Width"], let hei = boundsDict["Height"] else { continue }
            let rect = CGRect(x: x, y: y, width: wid, height: hei)
            for screen in screens where screen.frame.intersects(rect) {
                let inter = rect.intersection(screen.frame)
                let cover = (inter.width * inter.height) / max(1, screen.frame.width * screen.frame.height)
                if cover >= fullscreenRatio { return true }
            }
        }
        return false
    }

    /// Cached like the fullscreen check: asking for the front app's id is a
    /// round trip to another process.
    private var frontAppCache: (time: CFTimeInterval, id: String?)?

    func isMediaFrontmost() -> Bool {
        guard mediaEnabled, !mediaBundleIds.isEmpty else { return false }
        let now = CACurrentMediaTime()
        if frontAppCache.map({ now - $0.time >= cacheTTL }) ?? true {
            frontAppCache = (now, NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        }
        guard let bid = frontAppCache?.id else { return false }
        return mediaBundleIds.contains(bid)
    }

    /// The aggregated hide signal fed to the FSM.
    var shouldHide: Bool {
        isTyping || isFullscreenFrontmost() || isMediaFrontmost()
    }

    /// Which signal is active (for settings UI / debugging).
    var activeSignals: [String] {
        var out: [String] = []
        if isTyping { out.append("typing") }
        if isFullscreenFrontmost() { out.append("fullscreen") }
        if isMediaFrontmost() { out.append("media") }
        return out
    }
}
