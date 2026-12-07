import Testing
@testable import RelayCore

@Suite struct TalkStateTests {
    @Test func holdThenReleaseRunsFullTurn() {
        var state = TalkState.idle
        var effects: [TalkEffect] = []
        for event in [TalkEvent.start(.near), .captureReady, .stop(.near), .finished] {
            let (next, effect) = state.reduce(event)
            state = next
            if let effect { effects.append(effect) }
        }
        #expect(state == .idle)
        #expect(effects == [.beginCapture(.near), .endCapture(.near)])
    }

    @Test func releaseWhileStartingStopsAsSoonAsCaptureIsReady() {
        let (starting, _) = TalkState.idle.reduce(.start(.far))
        let (stopRequested, noEffect) = starting.reduce(.stop(.far))
        let (finishing, effect) = stopRequested.reduce(.captureReady)

        #expect(noEffect == nil)
        #expect(finishing == .finishing(.far))
        #expect(effect == .endCapture(.far))
    }

    @Test func otherSeatCannotInterruptActiveTurn() {
        let listening = TalkState.listening(.near)
        #expect(listening.reduce(.start(.far)) == (.listening(.near), nil))
        #expect(listening.reduce(.stop(.far)) == (.listening(.near), nil))
    }

    @Test func failuresAndInterruptionsReturnToIdle() {
        #expect(TalkState.starting(.near, stopRequested: false).reduce(.captureFailed).state == .idle)
        #expect(TalkState.listening(.near).reduce(.captureFailed).state == .idle)
        #expect(TalkState.listening(.far).reduce(.interrupted).state == .idle)
        #expect(TalkState.finishing(.far).reduce(.interrupted).state == .idle)
    }

    @Test func staleFinishIsIgnoredWhenIdle() {
        #expect(TalkState.idle.reduce(.finished) == (.idle, nil))
        #expect(TalkState.idle.reduce(.captureReady) == (.idle, nil))
    }
}

@Suite struct HoldToTalkTests {
    @Test func pressStartsOrStopsDependingOnActiveSeat() {
        #expect(HoldToTalk.pressEvent(for: .near, in: .idle) == .start(.near))
        #expect(HoldToTalk.pressEvent(for: .near, in: .listening(.near)) == .stop(.near))
        #expect(HoldToTalk.pressEvent(for: .far, in: .listening(.near)) == .start(.far))
    }

    @Test func quickTapLatchesAndLongHoldStops() {
        let tap = HoldToTalk.releaseEvent(for: .near, pressStartedTalking: true, heldFor: .milliseconds(120))
        let hold = HoldToTalk.releaseEvent(for: .near, pressStartedTalking: true, heldFor: .seconds(2))
        let stoppingPress = HoldToTalk.releaseEvent(for: .near, pressStartedTalking: false, heldFor: .seconds(2))

        #expect(tap == nil)
        #expect(hold == .stop(.near))
        #expect(stoppingPress == nil)
    }
}
