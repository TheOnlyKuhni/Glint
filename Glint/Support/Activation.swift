import AppKit

extension NSApplication {
    /// Brings Glint in front of the app the user is in. `activate()` alone is only a request on macOS 14 and later,
    /// and macOS often turns it down for a menu bar app (no Dock icon, started from a shortcut or a panel), so
    /// Glint's windows opened behind the other app's. Every Glint window is opened by something the user just did,
    /// so taking the front is what they expect.
    ///
    /// Activating an app brings all its windows forward: Settings or an editor left behind other apps would pop up
    /// with the capture overlay or a new editor. They stay behind the app that was in front (`BackgroundWindows`).
    func bringToFront() {
        let wasActive = isActive
        if !wasActive { BackgroundWindows.hold() }
        activate(ignoringOtherApps: true)
        if !wasActive { BackgroundWindows.apply() }
    }
}

/// Glint's windows that were behind another app when Glint activated itself for something else (a capture overlay,
/// a new editor, an alert): they go back below that app's front window, now and once the activation is through.
/// One the caller brings forward itself (it's the key window by then) stays in front.
enum BackgroundWindows {
    private static var held: [NSWindow] = []
    private static var front: Int?
    private static var observer: NSObjectProtocol?

    static func hold() {
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current,
              let window = frontWindow(of: app.processIdentifier) else { return }
        // Front to back, as they were.
        held = NSApp.orderedWindows.filter { $0.isVisible && !$0.isMiniaturized && !($0 is NSPanel) && $0.styleMask.contains(.titled) }
        guard !held.isEmpty else { return }
        front = window
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                          queue: .main) { _ in MainActor.assumeIsolated { finish() } }
        // macOS may take a moment, or turn the activation down.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { finish() }
    }

    static func apply() {
        guard let front else { return }
        for window in held.reversed() where window.isVisible && !window.isKeyWindow {
            window.order(.below, relativeTo: front)
        }
    }

    private static func finish() {
        apply()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        held = []
        front = nil
    }

    /// The frontmost normal window of an app.
    private static func frontWindow(of pid: pid_t) -> Int? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.first { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowNumber as String] as? Int
    }
}

/// Glint's Dock icon and its place in ⌘-Tab: there while any of its windows is open (Settings, an editor, the
/// library, Who Can See…), gone when the last one closes. Panels (Quick Access, pins, Capture History, the capture
/// overlay) don't count. Settings › General › "Show in the Dock while a window is open" turns it off.
enum DockPresence {
    private static var scheduled = false

    static func start() {
        let center = NotificationCenter.default
        let names = [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.willCloseNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                     NSWindow.didChangeOcclusionStateNotification, UserDefaults.didChangeNotification]
        for name in names {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { update() } }
        }
        update()
    }

    /// A window is about to open: the icon comes first, so macOS lets Glint in front.
    static func windowWillOpen() {
        if Defaults[Prefs.showDockIconWithWindows], NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    /// Checks again on the next turn of the run loop (a closing window is still visible while it says so).
    static func update() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async {
            scheduled = false
            apply()
        }
    }

    private static func apply() {
        let wanted = Defaults[Prefs.showDockIconWithWindows] && NSApp.windows.contains { counts($0) }
        let policy: NSApplication.ActivationPolicy = wanted ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }

    private static func counts(_ window: NSWindow) -> Bool {
        guard !(window is NSPanel), window.styleMask.contains(.titled), window.canBecomeMain else { return false }
        return window.isVisible || window.isMiniaturized || CaptureHistory.shared.isHiding(window)
    }
}

/// A weak reference that can travel into `@Sendable` closures (a `[weak self]` capture is a var there, which Swift 6
/// rejects). Read `value` on the owner's actor.
nonisolated final class Weak<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T) { self.value = value }
}
