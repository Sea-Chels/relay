import CommonCrypto
import Foundation

/// The optional app PIN and its kill switches: an erase code that wipes every conversation and then opens
/// Relay as if nothing happened, and wiping after too many wrong PINs. Pure rules; the app stores this
/// in the Keychain and does the erasing.
public struct PinLock: Codable, Equatable, Sendable {
    /// A code stored only as a slow salted hash, so reading the Keychain item doesn't reveal it quickly.
    public struct Secret: Codable, Equatable, Sendable {
        let salt: Data
        let hash: Data
        let rounds: Int
    }

    public enum Outcome: Equatable, Sendable {
        case unlocked
        /// The erase code, or one wrong PIN too many with erasing turned on: wipe everything.
        case erase(thenUnlock: Bool)
        /// `remaining` counts down to erasing, when that's on.
        case wrong(remaining: Int?)
        case mustWait(until: Date)
    }

    public static let length = 6
    /// Wrong PINs before erasing, when `eraseAfterFailures` is on.
    public static let failureLimit = 10
    /// PBKDF2-SHA256 rounds: a fraction of a second on a phone per guess.
    public static let rounds = 300_000

    public private(set) var pin: Secret?
    public private(set) var eraseCode: Secret?
    public var eraseAfterFailures = false
    public private(set) var failures = 0
    public private(set) var waitUntil: Date?

    public init() {}

    public var isOn: Bool { pin != nil }

    public static func isWellFormed(_ code: String) -> Bool {
        code.count == length && code.allSatisfy(\.isASCII) && code.allSatisfy(\.isNumber)
    }

    /// The wait before the next guess: none for the first few, then longer and longer.
    public static func delay(afterFailures failures: Int) -> TimeInterval {
        switch failures {
        case ..<5: 0
        case 5: 30
        case 6: 60
        case 7: 5 * 60
        default: 15 * 60
        }
    }

    public mutating func setPin(_ code: String, rounds: Int = Self.rounds) {
        precondition(Self.isWellFormed(code), "PIN must be \(Self.length) digits")
        pin = Self.seal(code, rounds: rounds)
        failures = 0
        waitUntil = nil
    }

    /// Turning the PIN off turns off everything that depends on it.
    public mutating func removePin() {
        self = PinLock()
    }

    /// False when there's no PIN yet, or the code matches it: the erase code must differ from the PIN.
    public mutating func setEraseCode(_ code: String, rounds: Int = Self.rounds) -> Bool {
        guard Self.isWellFormed(code), let pin, !Self.matches(code, pin) else { return false }
        eraseCode = Self.seal(code, rounds: rounds)
        return true
    }

    public mutating func removeEraseCode() {
        eraseCode = nil
    }

    /// Checks the PIN only, for confirming changes in Settings; never counts as a failure or erases.
    public func isPin(_ code: String) -> Bool {
        pin.map { Self.matches(code, $0) } ?? false
    }

    /// The lock as it should be stored while a guess made at `now` is checked: already charged as wrong,
    /// wait included, so quitting the app mid-check can't skip counting it. Storing `attempt`'s result
    /// afterward refunds it when the guess was right.
    public func charged(at now: Date) -> PinLock {
        guard pin != nil else { return self }
        if let waitUntil, now < waitUntil { return self }
        var charged = self
        charged.failures += 1
        let delay = Self.delay(afterFailures: charged.failures)
        charged.waitUntil = delay > 0 ? now.addingTimeInterval(delay) : nil
        return charged
    }

    public mutating func attempt(_ code: String, at now: Date) -> Outcome {
        guard let pin else { return .unlocked }
        if let waitUntil, now < waitUntil { return .mustWait(until: waitUntil) }
        if Self.matches(code, pin) {
            failures = 0
            waitUntil = nil
            return .unlocked
        }
        if let eraseCode, Self.matches(code, eraseCode) {
            // Used once, then gone, so nothing in Settings shows there was one.
            self.eraseCode = nil
            failures = 0
            waitUntil = nil
            return .erase(thenUnlock: true)
        }
        failures += 1
        if eraseAfterFailures && failures >= Self.failureLimit {
            failures = 0
            waitUntil = nil
            return .erase(thenUnlock: false)
        }
        let delay = Self.delay(afterFailures: failures)
        waitUntil = delay > 0 ? now.addingTimeInterval(delay) : nil
        return .wrong(remaining: eraseAfterFailures ? Self.failureLimit - failures : nil)
    }

    static func seal(_ code: String, rounds: Int) -> Secret {
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        return Secret(salt: salt, hash: derive(code, salt: salt, rounds: rounds), rounds: rounds)
    }

    static func matches(_ code: String, _ secret: Secret) -> Bool {
        let candidate = derive(code, salt: secret.salt, rounds: secret.rounds)
        // Constant time: how much of the hash matched never shows in how long the check took.
        guard candidate.count == secret.hash.count else { return false }
        return zip(candidate, secret.hash).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func derive(_ code: String, salt: Data, rounds: Int) -> Data {
        let password = Array(code.utf8)
        var derived = Data(count: 32)
        let status = derived.withUnsafeMutableBytes { output in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    password.map { CChar(bitPattern: $0) }, password.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds),
                    output.bindMemory(to: UInt8.self).baseAddress, 32
                )
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed")
        return derived
    }
}
