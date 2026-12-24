import AppKit

/// Private Apple functions, looked up at run time so a missing one can't stop the
/// app from launching.
private func symbol<T>(_ framework: String, _ name: String, as type: T.Type) -> T? {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/\(framework).framework/\(framework)", RTLD_NOW),
          let address = dlsym(handle, name) else { return nil }
    return unsafeBitCast(address, to: type)
}

enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias AutoGet = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32
    private typealias AutoSet = @convention(c) (CGDirectDisplayID, Bool) -> Int32
    private static let getter = symbol("DisplayServices", "DisplayServicesGetBrightness", as: Get.self)
    private static let setter = symbol("DisplayServices", "DisplayServicesSetBrightness", as: Set.self)
    private static let autoGetter = symbol("DisplayServices", "DisplayServicesAmbientLightCompensationEnabled", as: AutoGet.self)
    private static let autoSetter = symbol("DisplayServices", "DisplayServicesEnableAmbientLightCompensation", as: AutoSet.self)

    /// nil for displays macOS can't dim, such as most external monitors.
    static func get(_ id: CGDirectDisplayID) -> Float? {
        var value: Float = -1
        guard let getter, getter(id, &value) == 0, value >= 0 else { return nil }
        return value
    }

    @discardableResult
    static func set(_ id: CGDirectDisplayID, _ value: Float) -> Bool { setter.map { $0(id, value) == 0 } ?? false }

    static func autoEnabled(_ id: CGDirectDisplayID) -> Bool? {
        var on = false
        guard let autoGetter, autoGetter(id, &on) == 0 else { return nil }
        return on
    }

    static func setAuto(_ id: CGDirectDisplayID, _ on: Bool) { _ = autoSetter?(id, on) }
}

enum Displays {
    static func active() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// Blacks out what reaches the panel without touching what apps draw, so
    /// screenshots stay normal. macOS undoes this by itself if we exit.
    static func setBlackout(_ on: Bool) {
        guard on else { CGDisplayRestoreColorSyncSettings(); return }
        for id in active() { CGSetDisplayTransferByFormula(id, 0, 0, 1, 0, 0, 1, 0, 0, 1) }
    }
}

enum AppleLock {
    private typealias Lock = @convention(c) () -> Void

    static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Puts Apple's lock up and waits until macOS says it is on. If the direct call
    /// doesn't work, turning the display off also locks on most Macs.
    @discardableResult
    static func lockAndConfirm(within seconds: Double) -> Bool {
        let start = Date()
        var usedFallback = false
        symbol("login", "SACLockScreenImmediate", as: Lock.self)?()
        while !isLocked, Date().timeIntervalSince(start) < seconds {
            if !usedFallback, Date().timeIntervalSince(start) > 1.5 { usedFallback = true; displayOff() }
            usleep(50_000)
        }
        return isLocked
    }

    static func displayOff() {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        try? p.run()
    }
}
