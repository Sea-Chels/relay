import Testing
import RelayCore

@Suite struct HoldToTalkTests {
    private let buffer = 0.1

    private func loud(_ gate: inout SpeechGate, for seconds: Double) -> [VoiceActivityDetector.Event] {
        stride(from: 0, to: seconds, by: buffer).compactMap { _ in gate.process(level: -20, duration: buffer) }
    }

    private func quiet(_ gate: inout SpeechGate, for seconds: Double) -> [VoiceActivityDetector.Event] {
        stride(from: 0, to: seconds, by: buffer).compactMap { _ in gate.process(level: -70, duration: buffer) }
    }

    @Test func holdingMakesEverythingSpeechUntilLetGo() {
        var gate = SpeechGate()
        _ = quiet(&gate, for: 1)
        gate.hold()
        let opened = quiet(&gate, for: 5)
        #expect(opened == [.started])
        #expect(gate.isSpeaking)
        let duringHold = loud(&gate, for: 1)
        #expect(duringHold.isEmpty)
        let released = gate.release()
        #expect(released == .ended)
        #expect(!gate.isSpeaking)
    }

    @Test func aHeldUtteranceWaitsForAudio() {
        var gate = SpeechGate()
        gate.hold()
        #expect(!gate.isSpeaking)
        let released = gate.release()
        #expect(released == nil)
        gate.hold()
        let cut = gate.cutOff()
        #expect(!cut)
    }

    @Test func holdingDuringDetectedSpeechCarriesItOn() {
        var gate = SpeechGate()
        _ = quiet(&gate, for: 1)
        let heard = loud(&gate, for: 0.5)
        #expect(heard == [.started])
        gate.hold()
        #expect(gate.isSpeaking)
        let pause = quiet(&gate, for: 3)
        #expect(pause.isEmpty)
        let released = gate.release()
        #expect(released == .ended)
        let after = quiet(&gate, for: 3)
        #expect(after.isEmpty)
    }

    @Test func theDetectorWorksAgainAfterLettingGo() {
        var gate = SpeechGate()
        _ = quiet(&gate, for: 1)
        gate.hold()
        _ = quiet(&gate, for: 1)
        _ = gate.release()
        let heard = loud(&gate, for: 0.5)
        #expect(heard == [.started])
        let ended = quiet(&gate, for: 2)
        #expect(ended == [.ended])
    }

    @Test func letGoOnlyCountsOnce() {
        var gate = SpeechGate()
        gate.hold()
        _ = quiet(&gate, for: 0.5)
        let first = gate.release()
        let second = gate.release()
        #expect(first == .ended && second == nil)
    }

    @Test func cuttingOffEndsAHold() {
        var gate = SpeechGate()
        let idle = gate.cutOff()
        #expect(!idle)
        gate.hold()
        _ = quiet(&gate, for: 0.5)
        let cut = gate.cutOff()
        #expect(cut)
        #expect(!gate.isHeld && !gate.isSpeaking)
    }

    @Test func aQuickTapToggles() {
        var press = MicPress()
        let first = press.pressed()
        let again = press.pressed()
        #expect(first && !again)
        let released = press.released()
        let releasedAgain = press.released()
        #expect(released == .toggle && releasedAgain == nil)
    }

    @Test func aLongPressTalksUntilLetGo() {
        var press = MicPress()
        _ = press.pressed()
        let held = press.heldLongEnough()
        let heldAgain = press.heldLongEnough()
        #expect(held == .startHold && heldAgain == nil)
        let released = press.released()
        let afterwards = press.heldLongEnough()
        #expect(released == .endHold && afterwards == nil)
    }
}
