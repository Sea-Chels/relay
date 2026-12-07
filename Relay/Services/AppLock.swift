import Foundation
import Observation
import RelayCore

/// The optional app PIN and its kill switches (see `PinLock`), kept in the Keychain and locked whenever
/// Relay leaves the screen. Erasing is the app's job, through `onErase`. Nothing here is logged, so the
/// phone's logs never show that a kill switch was used.
@MainActor
@Observable
final class AppLock {
    enum Answer: Equatable {
        case unlocked
        case wrong(remaining: Int?)
        case mustWait(until: Date)
        /// The Keychain can't be read yet, so the PIN can't be checked.
        case unreadable
    }

    private(set) var isLocked: Bool
    private(set) var state: PinLock
    /// Erases every conversation. Awaited before the lock answers, so nothing old shows after unlocking.
    @ObservationIgnored var onErase: (() async -> Void)?

    private static let item = KeychainItem(service: "com.seachels.relay.app-lock")
    /// The Keychain is unreadable until the phone is first unlocked after a restart; until it's read, the
    /// app stays locked rather than guess that there's no PIN.
    @ObservationIgnored private var loaded: Bool
    /// One guess at a time: a guess finishes, failure counted, before the next is looked at.
    @ObservationIgnored private var checking = false

    init() {
        let stored = Self.load()
        loaded = stored != nil
        state = stored ?? PinLock()
        isLocked = stored?.isOn ?? true
    }

    var isOn: Bool { state.isOn }

    /// When the current wait for another guess ends, or nil when a guess can be made now.
    var waitEnd: Date? { state.waitEnd(at: .current) }

    func lock() {
        if state.isOn || !loaded { isLocked = true }
    }

    /// Picks up the stored lock if the Keychain couldn't be read at launch.
    func reloadIfNeeded() {
        guard !loaded, let stored = Self.load() else { return }
        loaded = true
        state = stored
        isLocked = stored.isOn
    }

    /// Nil while a previous guess is still being checked.
    func unlock(with code: String) async -> Answer? {
        reloadIfNeeded()
        guard loaded else { return .unreadable }
        guard !checking else { return nil }
        checking = true
        defer { checking = false }
        let now = PinLock.Instant.current
        save(state.charged(at: now))
        let (next, outcome) = await Self.attempt(state, code: code, at: now)
        state = next
        save()
        switch outcome {
        case .unlocked:
            isLocked = false
            return .unlocked
        case .erase(let thenUnlock):
            await onErase?()
            isLocked = !thenUnlock
            return thenUnlock ? .unlocked : .wrong(remaining: nil)
        case .wrong(let remaining):
            return .wrong(remaining: remaining)
        case .mustWait(let until):
            return .mustWait(until: until)
        }
    }

    func setPin(_ code: String) async {
        state = await Self.withPin(state, code)
        save()
    }

    func isPin(_ code: String) async -> Bool {
        await Self.isPin(code, in: state)
    }

    func removePin() {
        state.removePin()
        save()
    }

    /// False when the code is the PIN.
    func setEraseCode(_ code: String) async -> Bool {
        guard let next = await Self.withEraseCode(state, code) else { return false }
        state = next
        save()
        return true
    }

    func removeEraseCode() {
        state.removeEraseCode()
        save()
    }

    func setEraseAfterFailures(_ on: Bool) {
        state.eraseAfterFailures = on
        save()
    }

    private func save() {
        save(state)
    }

    private func save(_ lock: PinLock) {
        do {
            if lock == PinLock() {
                try Self.item.delete()
            } else {
                try Self.item.write(JSONEncoder().encode(lock))
            }
        } catch {
            Diagnostics.storage.error("couldn't save the app lock: \(error.localizedDescription)")
        }
    }

    /// Nil when the Keychain can't be read; a missing item means no PIN.
    private static func load() -> PinLock? {
        do {
            guard let data = try item.read() else { return PinLock() }
            return try JSONDecoder().decode(PinLock.self, from: data)
        } catch {
            Diagnostics.storage.error("couldn't read the app lock: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    // Hashing a PIN takes a noticeable fraction of a second; these keep it off the main actor.

    @concurrent
    private static func attempt(_ lock: PinLock, code: String, at now: PinLock.Instant) async -> (PinLock, PinLock.Outcome) {
        var next = lock
        let outcome = next.attempt(code, at: now)
        return (next, outcome)
    }

    @concurrent
    private static func withPin(_ lock: PinLock, _ code: String) async -> PinLock {
        var next = lock
        next.setPin(code)
        return next
    }

    /// Nil when the code is the PIN.
    @concurrent
    private static func withEraseCode(_ lock: PinLock, _ code: String) async -> PinLock? {
        var next = lock
        return next.setEraseCode(code) ? next : nil
    }

    @concurrent
    private static func isPin(_ code: String, in lock: PinLock) async -> Bool {
        lock.isPin(code)
    }
}

extension PinLock.Instant {
    static var current: PinLock.Instant {
        // CLOCK_MONOTONIC counts sleep on Apple platforms, so a wait keeps running while the phone is locked.
        let uptime = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
        return PinLock.Instant(.now, uptime: uptime)
    }
}
