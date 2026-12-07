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
    /// The mic picked by hand on the mic orb; wins over `prefersWornMic` while it's connected.
    public var picked: Port?

    public init(readsAloud: Bool = false, prefersWornMic: Bool = false, picked: Port? = nil) {
        self.readsAloud = readsAloud
        self.prefersWornMic = prefersWornMic
        self.picked = picked
    }

    /// Whether a worn mic may be used, which on Bluetooth means the call-quality (HFP) connection.
    public var allowsWornMic: Bool { prefersWornMic || picked == .worn }

    /// Linked, each phone is its owner's: a worn mic hears them rather than the others nearby, and the
    /// translations it reads into their ears don't reach the other phones' mics. Alone, iOS's own choice
    /// stands (see `input(among:)`).
    public static func choose(readAloud: Set<Seat>, linked: Bool, picked: Port? = nil) -> MicSetup {
        MicSetup(readsAloud: !ReadAloud.seats(readAloud, linked: linked).isEmpty, prefersWornMic: linked, picked: picked)
    }

    /// The mics worth offering: the phone's, and a worn one when headphones are connected. A Bluetooth
    /// headset's mic only shows up as an input once HFP is allowed, so its output stands in for it.
    public static func options(inputs: [Port], output: [Output]) -> [Port] {
        let worn = inputs.contains(.worn) || output.contains(.headphones)
        return worn ? [.builtIn, .worn] : [.builtIn]
    }

    /// The mic a swipe switches to: the next one offered after the one in use.
    public static func next(after current: Port?, among options: [Port]) -> Port? {
        guard options.count > 1 else { return nil }
        let index = current.flatMap(options.firstIndex) ?? options.count - 1
        return options[(index + 1) % options.count]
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
        if picked == .worn, inputs.contains(.worn) { return .worn }
        if picked == .builtIn, prefersWornMic, inputs.contains(.builtIn) { return .builtIn }
        guard prefersWornMic else { return nil }
        return [.worn, .builtIn].first(where: inputs.contains)
    }
}
