// window top <x> <y>    prints the pid that owns the front window at that point
// window front <pid>    asks macOS to bring that process forward
import AppKit
let a = CommandLine.arguments
if a[1] == "front" {
    NSRunningApplication(processIdentifier: pid_t(a[2])!)?.activate(options: [.activateAllWindows])
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
} else {
    let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    // Layers above 24 are the menu bar, Dock and our own cover, which ignores clicks.
    let hit = windows.first { ($0[kCGWindowLayer as String] as! Int) < 20 && CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary)!.contains(p) }
    print(hit?[kCGWindowOwnerPID as String] ?? 0)
}
