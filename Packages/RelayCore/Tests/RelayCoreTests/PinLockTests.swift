import Foundation
import Testing
@testable import RelayCore

@Suite struct PinLockTests {
    /// Fast hashing for tests; the app uses `PinLock.rounds`.
    private let rounds = 1_000
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func lock(erasing: Bool = false, eraseCode: String? = nil) -> PinLock {
        var lock = PinLock()
        lock.setPin("123456", rounds: rounds)
        lock.eraseAfterFailures = erasing
        if let eraseCode {
            let accepted = lock.setEraseCode(eraseCode, rounds: rounds)
            #expect(accepted)
        }
        return lock
    }

    private func at(_ date: Date) -> PinLock.Instant { PinLock.Instant(date) }

    /// Runs guesses in order and returns every outcome (`#expect` can't call a mutating method itself).
    private func guesses(_ lock: inout PinLock, _ attempts: [(String, Date)]) -> [PinLock.Outcome] {
        attempts.map { lock.attempt($0.0, at: at($0.1)) }
    }

    /// Wrong guesses, each made as soon as the previous one's wait is over.
    private func wrongGuesses(_ lock: inout PinLock, count: Int) -> [PinLock.Outcome] {
        var now = start
        return (1...count).map { failure in
            let outcome = lock.attempt("000000", at: at(now))
            now = now.addingTimeInterval(PinLock.delay(afterFailures: failure))
            return outcome
        }
    }

    @Test func onlySixDigitsAreWellFormed() {
        #expect(PinLock.isWellFormed("012345"))
        #expect(!PinLock.isWellFormed("12345"))
        #expect(!PinLock.isWellFormed("1234567"))
        #expect(!PinLock.isWellFormed("12345a"))
        #expect(!PinLock.isWellFormed("１２３４５６"))
    }

    @Test func noPinMeansUnlocked() {
        var lock = PinLock()
        let outcomes = guesses(&lock, [("000000", start)])
        #expect(!lock.isOn)
        #expect(outcomes == [.unlocked])
    }

    @Test func rightPinUnlocksAndClearsFailures() {
        var lock = lock()
        let outcomes = guesses(&lock, [("111111", start), ("123456", start)])
        #expect(outcomes == [.wrong(remaining: nil), .unlocked])
        #expect(lock.failures == 0)
    }

    @Test func storesOnlyASaltedHash() throws {
        let first = lock(), second = lock()
        let json = String(decoding: try JSONEncoder().encode(first), as: UTF8.self)
        #expect(!json.contains("123456"))
        #expect(first.pin != second.pin, "each PIN gets its own salt")
    }

    @Test func waitsGrowAfterTheFifthWrongPin() {
        var lock = lock()
        let wrong = guesses(&lock, Array(repeating: ("000000", start), count: 5))
        #expect(wrong == Array(repeating: .wrong(remaining: nil), count: 5))
        let until = start.addingTimeInterval(30)
        let after = guesses(&lock, [("123456", start.addingTimeInterval(10)), ("123456", until)])
        #expect(after == [.mustWait(until: until), .unlocked])
        #expect(PinLock.delay(afterFailures: 4) == 0)
        #expect(PinLock.delay(afterFailures: 6) == 60)
        #expect(PinLock.delay(afterFailures: 7) == 300)
        #expect(PinLock.delay(afterFailures: 20) == 900)
    }

    @Test func waitingDoesNotCountAsAGuess() {
        var lock = lock()
        _ = guesses(&lock, Array(repeating: ("000000", start), count: 5) + [("000000", start.addingTimeInterval(1))])
        #expect(lock.failures == 5)
    }

    @Test func erasesOnTheTenthWrongPinWhenOn() {
        var lock = lock(erasing: true)
        let outcomes = wrongGuesses(&lock, count: PinLock.failureLimit)
        let countdown = (1..<PinLock.failureLimit).map { PinLock.Outcome.wrong(remaining: PinLock.failureLimit - $0) }
        #expect(outcomes == countdown + [.erase(thenUnlock: false)])
        #expect(lock.failures == 0 && lock.isOn, "the PIN stays; the count starts over")
    }

    @Test func neverErasesWhenOff() {
        var lock = lock()
        let outcomes = wrongGuesses(&lock, count: PinLock.failureLimit + 2)
        #expect(outcomes.allSatisfy { $0 == .wrong(remaining: nil) })
    }

    @Test func eraseCodeErasesThenUnlocksOnce() {
        var lock = lock(eraseCode: "999999")
        let outcomes = guesses(&lock, [("000000", start), ("999999", start), ("999999", start)])
        #expect(outcomes == [.wrong(remaining: nil), .erase(thenUnlock: true), .wrong(remaining: nil)])
        #expect(lock.eraseCode == nil && lock.isOn)
    }

    @Test func eraseCodeMustDifferFromThePin() {
        var lock = lock()
        let samePin = lock.setEraseCode("123456", rounds: rounds)
        let tooShort = lock.setEraseCode("12", rounds: rounds)
        var noPin = PinLock()
        let withoutPin = noPin.setEraseCode("999999", rounds: rounds)
        #expect(!samePin && !tooShort && !withoutPin)
        #expect(lock.eraseCode == nil)
    }

    @Test func aGuessIsChargedBeforeItIsChecked() {
        var lock = lock()
        var stored = lock
        for _ in 0..<5 {
            // The app quits after saving the charged copy but before the check finishes.
            stored = stored.charged(at: at(start))
        }
        #expect(stored.failures == 5)
        let afterQuitting = guesses(&stored, [("123456", start.addingTimeInterval(1))])
        #expect(afterQuitting == [.mustWait(until: start.addingTimeInterval(30))])
        // A guess that finishes stores its real outcome, refunding the charge when it was right.
        _ = lock.charged(at: at(start))
        let finished = guesses(&lock, [("123456", start)])
        #expect(finished == [.unlocked] && lock.failures == 0)
    }

    @Test func chargingWhileWaitingOrWithoutAPinChangesNothing() {
        var waiting = lock()
        _ = guesses(&waiting, Array(repeating: ("000000", start), count: 5))
        #expect(waiting.charged(at: at(start.addingTimeInterval(1))) == waiting)
        #expect(PinLock().charged(at: at(start)) == PinLock())
    }

    @Test func movingTheClockForwardDoesNotEndAWait() {
        var lock = lock()
        let boot = { (date: Date, uptime: TimeInterval) in PinLock.Instant(date, uptime: uptime) }
        for _ in 0..<5 { _ = lock.attempt("000000", at: boot(start, 100)) }
        // A day later by the wall clock, but only ten seconds since boot.
        let dayLater = start.addingTimeInterval(24 * 60 * 60)
        let skipped = lock.attempt("123456", at: boot(dayLater, 110))
        #expect(skipped == .mustWait(until: dayLater.addingTimeInterval(20)))
        let waited = lock.attempt("123456", at: boot(start, 130))
        #expect(waited == .unlocked)
    }

    @Test func afterARestartTheWallClockDecides() {
        var lock = lock()
        for _ in 0..<5 { _ = lock.attempt("000000", at: PinLock.Instant(start, uptime: 500)) }
        // Uptime below where the wait began: the phone restarted.
        let rebooted = { (date: Date) in PinLock.Instant(date, uptime: 5) }
        #expect(lock.waitEnd(at: rebooted(start.addingTimeInterval(10))) == start.addingTimeInterval(30))
        #expect(lock.waitEnd(at: rebooted(start.addingTimeInterval(30))) == nil)
    }

    @Test func checkingThePinForSettingsChangesNothing() {
        let lock = lock(erasing: true)
        #expect(lock.isPin("123456"))
        #expect(!lock.isPin("000000"))
        #expect(lock.failures == 0)
    }

    @Test func removingThePinRemovesTheKillSwitches() {
        var lock = lock(erasing: true, eraseCode: "999999")
        lock.removePin()
        #expect(lock == PinLock())
    }
}
