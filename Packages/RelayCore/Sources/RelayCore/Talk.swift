/// Lifecycle of a single tap/hold-to-talk turn. Only one seat can talk at a time.
public enum TalkState: Equatable, Sendable {
    case idle
    /// Waiting for the recognizer and mic; a release during this window is remembered.
    case starting(Seat, stopRequested: Bool)
    case listening(Seat)
    case finishing(Seat)

    public var activeSeat: Seat? {
        switch self {
        case .idle: nil
        case .starting(let seat, _), .listening(let seat), .finishing(let seat): seat
        }
    }
}

public enum TalkEvent: Equatable, Sendable {
    case start(Seat)
    case stop(Seat)
    case captureReady
    case captureFailed
    case finished
    /// The app left the foreground or audio was taken away; drop the turn.
    case interrupted
}

public enum TalkEffect: Equatable, Sendable {
    case beginCapture(Seat)
    case endCapture(Seat)
}

extension TalkState {
    public func reduce(_ event: TalkEvent) -> (state: TalkState, effect: TalkEffect?) {
        switch (self, event) {
        case (.idle, .start(let seat)):
            return (.starting(seat, stopRequested: false), .beginCapture(seat))
        case (.starting(let active, _), .stop(let seat)) where active == seat:
            return (.starting(active, stopRequested: true), nil)
        case (.starting(let seat, let stopRequested), .captureReady):
            return stopRequested ? (.finishing(seat), .endCapture(seat)) : (.listening(seat), nil)
        case (.listening(let active), .stop(let seat)) where active == seat:
            return (.finishing(active), .endCapture(active))
        case (.starting, .captureFailed), (.listening, .captureFailed),
             (.finishing, .captureFailed), (.finishing, .finished), (_, .interrupted):
            return (.idle, nil)
        default:
            return (self, nil)
        }
    }
}

/// Maps a button's press/release to talk events: a quick tap latches listening on
/// (tap again to stop); a longer hold stops on release.
public enum HoldToTalk {
    public static let latchThreshold: Duration = .milliseconds(350)

    public static func pressEvent(for seat: Seat, in state: TalkState) -> TalkEvent {
        state.activeSeat == seat ? .stop(seat) : .start(seat)
    }

    public static func releaseEvent(
        for seat: Seat, pressStartedTalking: Bool, heldFor: Duration,
        threshold: Duration = latchThreshold
    ) -> TalkEvent? {
        pressStartedTalking && heldFor >= threshold ? .stop(seat) : nil
    }
}
