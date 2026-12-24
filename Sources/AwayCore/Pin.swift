import CommonCrypto
import Foundation

/// A stored PIN. Four digits can be guessed by anyone who can read this file, so
/// it only has to be slow and private: whoever reads it is already in the account.
public struct PinRecord: Codable, Equatable {
    public let salt: Data
    public let hash: Data
    public let rounds: UInt32

    public static func isValid(_ pin: String) -> Bool {
        pin.utf8.count == 4 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    public init?(pin: String, rounds: UInt32 = 600_000) {
        guard Self.isValid(pin) else { return nil }
        var salt = Data(count: 16)
        let ok = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard ok == errSecSuccess, let hash = Self.derive(pin, salt, rounds) else { return nil }
        self.salt = salt
        self.hash = hash
        self.rounds = rounds
    }

    public func matches(_ pin: String) -> Bool {
        guard Self.isValid(pin), let other = Self.derive(pin, salt, rounds), other.count == hash.count else { return false }
        return zip(other, hash).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func derive(_ pin: String, _ salt: Data, _ rounds: UInt32) -> Data? {
        var out = Data(count: 32)
        let status = out.withUnsafeMutableBytes { o in
            salt.withUnsafeBytes { s in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), pin, pin.utf8.count,
                    s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                    o.bindMemory(to: UInt8.self).baseAddress, 32)
            }
        }
        return status == Int32(kCCSuccess) ? out : nil
    }
}

/// Counts wrong PINs: a growing delay after five, Apple's lock at ten.
public struct PinAttempts: Equatable {
    public enum Outcome: Equatable { case retry, wait(TimeInterval), handOverToAppleLock }

    public private(set) var failures = 0
    public private(set) var blockedUntil: Date?

    public init() {}

    public func isBlocked(at now: Date) -> Bool { blockedUntil.map { now < $0 } ?? false }

    public mutating func recordFailure(at now: Date) -> Outcome {
        failures += 1
        if failures >= 10 { return .handOverToAppleLock }
        guard failures >= 5 else { return .retry }
        let delay = 30 * pow(2, Double(failures - 5))
        blockedUntil = now.addingTimeInterval(delay)
        return .wait(delay)
    }
}
