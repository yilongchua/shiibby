import AppKit

// shiibby — entry point. Menu-bar-only agent (LSUIElement): no Dock icon,
// no key window; all real work happens in AppDelegate. The `delegate` binding
// keeps the delegate alive for the process lifetime (top-level code owns it).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
