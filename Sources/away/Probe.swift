#if PROBE
import AppKit
import Carbon

/// Prototype for step 1: locks for a fixed time, then always unlocks by itself.
/// Three phases compare no cover, a see-through cover and a solid cover.
final class Probe: NSObject, NSApplicationDelegate {
    private let seconds: Double, log: FileHandle
    private let filter = InputFilter(), awake = KeepAwake(), counts = NSLock()
    private var blocked: [String: Int] = [:], passed: [String: Int] = [:]
    private var covers: [NSWindow] = [], saved: [CGDirectDisplayID: Float] = [:], auto: [CGDirectDisplayID: Bool] = [:]
    private var keysSeen = 0

    init(seconds: Double, log: FileHandle) { self.seconds = seconds; self.log = log }

    private func emit(_ event: String, _ extra: [String: Any] = [:]) {
        let line = extra.merging(["event": event, "t": Date().timeIntervalSince1970]) { a, _ in a }
        log.write(try! JSONSerialization.data(withJSONObject: line) + Data("\n".utf8))
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard AXIsProcessTrusted() else { emit("error", ["reason": "accessibility"]); exit(2) }
        // Independent of everything below: nothing may keep the Mac locked longer than this.
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds + 5) { [self] in restoreScreen(); exit(3) }

        filter.onBlocked = { [self] type, _ in counts.withLock {
            blocked["\(type.rawValue)", default: 0] += 1
            if type == .keyDown { keysSeen += 1 }
        } }
        filter.onPassed = { [self] type, pid in counts.withLock { passed["\(type.rawValue)/\(pid)", default: 0] += 1 } }
        awake.start(display: true)
        guard filter.start() else { emit("error", ["reason": "tap"]); exit(2) }
        for id in Displays.active() {
            if let b = Brightness.get(id) { saved[id] = b; auto[id] = Brightness.autoEnabled(id); Brightness.setAuto(id, false); Brightness.set(id, 0) }
        }
        Displays.setBlackout(true)
        emit("phase", ["name": "nocover", "brightness": Displays.active().map { Double(Brightness.get($0) ?? -1) }])
        after(seconds / 3) { [self] in cover(opaque: false); emit("phase", ["name": "seethrough"]) }
        after(seconds * 2 / 3) { [self] in cover(opaque: true); emit("phase", ["name": "solid"]) }
        after(seconds) { [self] in finish() }

        // Does macOS still count typing the filter can't see, while a password field is active?
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [self] _ in
            // Never block typing on Apple's own lock screen.
            if AppleLock.isLocked { filter.pause() } else { filter.resume() }
            emit("tick", ["secure": IsSecureEventInputEnabled(), "locked": AppleLock.isLocked, "keysSeen": counts.withLock { keysSeen },
                          "hidKeys": Int(CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown)),
                          "front": NSWorkspace.shared.frontmostApplication?.localizedName ?? ""])
        }
    }

    private func after(_ s: Double, _ body: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: body) }

    private func cover(opaque: Bool) {
        covers.forEach { $0.orderOut(nil) }
        covers = NSScreen.screens.map { screen in
            let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = NSWindow.Level(Int(CGShieldingWindowLevel()))
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.ignoresMouseEvents = true
            w.isOpaque = opaque
            w.backgroundColor = .black
            w.hidesOnDeactivate = false
            w.isReleasedWhenClosed = false
            w.orderFrontRegardless()
            return w
        }
    }

    private func restoreScreen() {
        Displays.setBlackout(false)
        for (id, b) in saved { Brightness.set(id, b) }
        for (id, on) in auto { Brightness.setAuto(id, on) }
    }

    private func finish() {
        covers.forEach { $0.orderOut(nil) }
        restoreScreen()
        filter.stop()
        awake.stop()
        counts.withLock { emit("done", ["blocked": blocked, "passed": passed, "brightness": saved.keys.map { Double(Brightness.get($0) ?? -1) }]) }
        exit(0)
    }
}

/// Clicks and types like an agent does, from a separate process.
func postAsAgent(x: Double, y: Double, text: String) {
    let at = CGPoint(x: x, y: y)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(40_000)
    }
    for ch in text.utf16 {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [ch])
            e?.post(tap: .cghidEventTap)
            usleep(8_000)
        }
    }
}
#endif
