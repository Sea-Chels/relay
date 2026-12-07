/// How the mic is set up for listening: reading aloud and echo cancellation, and which mic.
public struct MicSetup: Equatable, Sendable {
    /// What kind of mic an input is.
    public enum Port: Sendable, Equatable {
        case builtIn
        /// AirPods and other Bluetooth headsets, and wired headsets with a mic: worn by one person.
        case worn
        case other
    }

    /// Where sound goes.
    public enum Output: Sendable, Equatable {
        /// AirPods, other Bluetooth headphones, wired headphones: only the wearer hears it.
        case headphones
        /// The phone's speaker or anything else a room can hear.
        case room
    }

    /// Something is read aloud, so Relay's voice plays through the mic's audio engine.
    public var readsAloud: Bool
    /// Listen with a mic the owner wears rather than the phone's own.
    public var prefersWornMic: Bool

    public init(readsAloud: Bool = false, prefersWornMic: Bool = false) {
        self.readsAloud = readsAloud
        self.prefersWornMic = prefersWornMic
    }

    /// Linked, each phone is its owner's: a worn mic hears them rather than the others nearby, and the
    /// translations it reads into their ears don't reach the other phones' mics. Alone, iOS's own choice
    /// stands (see `input(among:)`).
    public static func choose(readAloud: Set<Seat>, linked: Bool) -> MicSetup {
        MicSetup(readsAloud: !ReadAloud.seats(readAloud, linked: linked).isEmpty, prefersWornMic: linked)
    }

    /// Echo cancellation keeps the mic from hearing Relay's voice from the speaker. In headphones the mic
    /// can't hear it, and Apple's echo cancellation would move the sound to the speaker anyway: it can't
    /// run with AirPods' music-quality (A2DP) connection.
    public func cancelsEcho(output: [Output]) -> Bool {
        readsAloud && !(!output.isEmpty && output.allSatisfy { $0 == .headphones })
    }

    /// The input to listen with; nil leaves iOS's choice. Alone, that's always nil: choosing the
    /// phone's mic while AirPods are connected also moves the sound from the AirPods to the phone, and
    /// iOS already keeps listening on the phone's mic with AirPods playing.
    public func input(among inputs: [Port]) -> Port? {
        guard prefersWornMic else { return nil }
        return [.worn, .builtIn].first(where: inputs.contains)
    }
}
