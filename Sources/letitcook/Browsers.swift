import AppKit
import LetItCookCore

/// Browsers pause pages in windows that others fully cover. This makes sure the one
/// used last can be seen, even though the panel is dark.
enum Browsers {
    private static let known: Set<String> = [
        "com.google.Chrome", "com.brave.Browser", "com.apple.Safari", "org.mozilla.firefox", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "org.chromium.Chromium", "com.google.Chrome.for.testing",
    ]

    /// The browser used last, and whether it's out of sight: behind other windows, or on
    /// another desktop, which is where it is when the terminal or editor is full screen.
    static func latest() -> (app: NSRunningApplication, hidden: Bool)? {
        let here = windows([.optionOnScreenOnly, .excludeDesktopElements])
        if let i = here.firstIndex(where: { browser($0.pid) != nil }), let app = browser(here[i].pid) {
            let screens = Displays.active().map { CGDisplayBounds($0) }
            return (app, WindowCover.isHidden(here[i].frame, behind: here[..<i].map(\.frame), screens: screens))
        }
        let elsewhere = windows([.optionAll, .excludeDesktopElements]).lazy.compactMap { browser($0.pid) }.first { !$0.isHidden }
        return elsewhere.map { ($0, true) }
    }

    private static func browser(_ pid: pid_t) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid).flatMap { known.contains($0.bundleIdentifier ?? "") ? $0 : nil }
    }

    private static func windows(_ options: CGWindowListOption) -> [(pid: pid_t, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 200, frame.height > 200 else { return nil }
            return (pid, frame)
        }
    }

    /// Hides the terminal if it's in the way, then brings the browser forward if that
    /// wasn't enough. Returns what puts things back.
    static func uncover(terminal: NSRunningApplication?) -> (() -> Void)? {
        guard let browser = latest(), browser.hidden else { return nil }
        let front = NSWorkspace.shared.frontmostApplication
        let didHide = terminal.map { $0 != browser.app && $0.hide() } ?? false
        waitUntilVisible()
        if latest()?.hidden == true {
            bringForward(browser.app)
            waitUntilVisible()
        }
        Store.log("\(browser.app.localizedName ?? "browser") was out of sight, now \(latest()?.hidden == true ? "STILL OUT OF SIGHT" : "in view")\(didHide ? ", terminal hidden" : "")")
        return {
            if didHide { terminal?.unhide() }
            if let front { bringForward(front) }
        }
    }

    /// Goes through Accessibility because macOS ignores activation requests from
    /// background apps. This also switches to the desktop the app is on.
    private static func bringForward(_ app: NSRunningApplication) {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    private static func waitUntilVisible() {
        for _ in 0..<10 where latest()?.hidden == true { usleep(100_000) }
    }

    /// The app this command was typed in: Terminal, iTerm, an editor and so on.
    static func terminal() -> NSRunningApplication? {
        var pid = getppid()
        for _ in 0..<20 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app }
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }
}
