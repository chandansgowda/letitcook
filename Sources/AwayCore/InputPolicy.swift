import Foundation

/// Decides what happens to one input event while the Mac is locked.
///
/// macOS stamps events from real hardware with source process ID 0. Events a
/// program posts carry that program's ID. We drop the first kind and let the
/// second through, so agents keep working. The same approach is used by LockIt
/// (https://github.com/kucing007/LockIt, MIT).
public enum InputPolicy {
    public enum Verdict: Equatable { case pass, block }

    public static func verdict(sourcePID: Int64, sourcePath: String?) -> Verdict {
        guard sourcePID > 0 else { return .block }
        // The process has already exited, or its path can't be read. Agents often
        // post from short-lived helpers, so this has to pass.
        guard let sourcePath else { return .pass }
        return isRemapper(path: sourcePath) ? .block : .pass
    }

    /// Media, volume and brightness keys arrive as system events, and so does the Touch ID
    /// or power button. That button only ever leads to Apple's lock, so it must get through.
    public static func isPowerButton(subtype: Int16, data1: Int) -> Bool {
        let auxiliaryMouseButtons: Int16 = 7, mediaKeys: Int16 = 8, powerKey = 6
        if subtype == auxiliaryMouseButtons { return false }
        return subtype != mediaKeys || (data1 >> 16) & 0xFFFF == powerKey
    }

    /// Tools that re-send what a person physically typed or clicked. Their events
    /// look like program input, so they must be blocked by name.
    public static func isRemapper(path: String) -> Bool {
        let p = path.lowercased()
        return remapperMarkers.contains { p.contains($0) }
    }

    static let remapperMarkers = [
        "karabiner", "bettertouchtool", "bettermouse", "logioptionsplus", "logi options",
        "logipluginservice", "logimgr", "lghub", "steermouse", "usb overdrive", "linearmouse",
        "mac mouse fix", "macmousefix", "mos.app", "scroll reverser", "kanata", "kmonad",
        "hyperkey", "superkey", "multitouch.app", "swish.app",
    ]
}

/// Maps physical key positions to PIN pad input, independent of keyboard layout.
public enum PinKey: Equatable {
    case digit(Int), delete, cancel
    /// L, for the Mac password.
    case appleLock

    public init?(keyCode: Int64) {
        switch keyCode {
        case 29, 82: self = .digit(0)
        case 18, 83: self = .digit(1)
        case 19, 84: self = .digit(2)
        case 20, 85: self = .digit(3)
        case 21, 86: self = .digit(4)
        case 23, 87: self = .digit(5)
        case 22, 88: self = .digit(6)
        case 26, 89: self = .digit(7)
        case 28, 91: self = .digit(8)
        case 25, 92: self = .digit(9)
        case 51: self = .delete
        case 53: self = .cancel
        case 37: self = .appleLock
        default: return nil
        }
    }
}
