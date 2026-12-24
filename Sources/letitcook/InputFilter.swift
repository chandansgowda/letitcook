import AppKit
import LetItCookCore
import Foundation

/// Drops physical keyboard, mouse and trackpad input before any app sees it.
/// Runs on its own thread so a busy main thread can't make macOS disable it.
final class InputFilter {
    /// Called on the filter thread for every blocked hardware event.
    var onBlocked: ((CGEventType, CGEvent) -> Void)?
    /// Called on the filter thread for every program event let through.
    var onPassed: ((CGEventType, Int64) -> Void)?

    /// Called on the filter thread for system events let through, like the power button.
    var onSystemEvent: ((Int16, Int) -> Void)?

    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var paths: [Int64: (path: String?, at: CFAbsoluteTime)] = [:]
    private let paused = Flag()

    /// Clicks, keys, moves, scrolls, plus event types without public names:
    /// 14 media and brightness keys, 18-20 and 29-34 trackpad gestures, 37-38 touch.
    private static let mask: CGEventMask = {
        let types: [UInt64] = [1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 14, 18, 19, 20, 22, 23, 24, 25, 26, 27, 29, 30, 31, 32, 33, 34, 37, 38]
        return types.reduce(0) { $0 | (1 << $1) }
    }()

    /// Returns false when macOS refuses, which means Accessibility isn't granted.
    func start() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<InputFilter>.fromOpaque(info!).takeUnretainedValue()
            return me.handle(type, event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: Self.mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        self.tap = tap

        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return CGEvent.tapIsEnabled(tap: tap)
    }

    /// Lets everything through, for when Apple's own lock screen has taken over.
    func pause() { paused.set(true) }
    func resume() { paused.set(false) }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoop { CFRunLoopStop(runLoop) }
        tap = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if paused.get() { return Unmanaged.passUnretained(event) }

        let pid = event.getIntegerValueField(.eventSourceUnixProcessID)
        switch InputPolicy.verdict(sourcePID: pid, sourcePath: pid > 0 ? path(of: pid) : nil) {
        case .block:
            if type.rawValue == 14, let system = NSEvent(cgEvent: event),
               InputPolicy.isPowerButton(subtype: system.subtype.rawValue, data1: system.data1) {
                onSystemEvent?(system.subtype.rawValue, system.data1)
                return Unmanaged.passUnretained(event)
            }
            onBlocked?(type, event)
            return nil
        case .pass:
            onPassed?(type, pid)
            return Unmanaged.passUnretained(event)
        }
    }

    private func path(of pid: Int64) -> String? {
        let now = CFAbsoluteTimeGetCurrent()
        if let hit = paths[pid], now - hit.at < 5 { return hit.path }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid_t(pid), &buffer, UInt32(buffer.count))
        let path = length > 0 ? String(cString: buffer) : nil
        if paths.count > 256 { paths.removeAll() }
        paths[pid] = (path, now)
        return path
    }
}

final class Flag {
    private let lock = NSLock()
    private var value = false
    func set(_ v: Bool) { lock.withLock { value = v } }
    func get() -> Bool { lock.withLock { value } }
}
