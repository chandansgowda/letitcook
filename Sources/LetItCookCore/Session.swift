import CoreGraphics
import Foundation

/// Everything needed to put the Mac back the way it was. Written to disk before
/// anything is changed, so a crash can always be undone.
public struct Session: Codable, Equatable {
    public enum Mode: String, Codable { case pin, appleLock }

    public var pid: Int32
    public var mode: Mode
    public var since: Date
    public var brightness: [UInt32: Float] = [:]
    public var autoBrightness: [UInt32: Bool] = [:]
    /// Audio devices we muted, by ID. Ones that were already muted are left out.
    public var muted: [String] = []
    /// Previous volume of devices that have no mute switch.
    public var volumes: [String: Float] = [:]

    public init(pid: Int32, mode: Mode, since: Date) {
        self.pid = pid
        self.mode = mode
        self.since = since
    }
}

/// Collects typed digits. Reports a PIN once four are in.
public struct PinEntry: Equatable {
    public private(set) var digits = ""
    public init() {}

    public mutating func press(_ key: PinKey) -> String? {
        switch key {
        case .digit(let n): digits += String(n)
        case .delete: _ = digits.popLast()
        case .cancel, .appleLock: digits = ""
        }
        guard digits.count == 4 else { return nil }
        defer { digits = "" }
        return digits
    }
}

/// While a password field is active macOS hides typing from input filters, so real
/// keys reach the app. macOS still counts them. If its count rises by more than the
/// program keys we let through, a person is typing past the filter.
public struct SecureInputGuard: Equatable {
    private var start: (mac: UInt32, passed: UInt32)?
    public init() {}

    public mutating func isLeaking(secureInput: Bool, macKeys: UInt32, passedKeys: UInt32) -> Bool {
        guard secureInput else { start = nil; return false }
        guard let start else { self.start = (macKeys, passedKeys); return false }
        return macKeys &- start.mac > passedKeys &- start.passed
    }

    public static func == (a: Self, b: Self) -> Bool { a.start?.mac == b.start?.mac && a.start?.passed == b.start?.passed }
}

public enum WindowCover {
    /// True when nothing of `window` shows. Browsers pause pages in such windows.
    /// Checks a grid of points, which is plenty for ordinary window layouts.
    public static func isHidden(_ window: CGRect, behind others: [CGRect], screens: [CGRect]) -> Bool {
        let steps = 12
        for i in 0..<steps {
            for j in 0..<steps {
                let p = CGPoint(x: window.minX + window.width * (Double(i) + 0.5) / Double(steps),
                                y: window.minY + window.height * (Double(j) + 0.5) / Double(steps))
                if screens.contains(where: { $0.contains(p) }), !others.contains(where: { $0.contains(p) }) { return false }
            }
        }
        return true
    }
}
