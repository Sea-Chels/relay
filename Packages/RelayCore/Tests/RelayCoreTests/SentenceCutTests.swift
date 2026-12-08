import Foundation
import Testing
@testable import RelayCore

/// People who never pause for long still get translated sentence by sentence (see
/// `VoiceActivityDetector.Settings.sentence`).
@Suite struct SentenceCutTests {
    private let step = 0.02

    private func feed(_ vad: inout VoiceActivityDetector, _ level: Float, for seconds: Double) -> [(Double, VoiceActivityDetector.Event)] {
        (0..<Int((seconds / step).rounded())).compactMap { _ in vad.process(level: level, duration: step).map { (0, $0) } }
    }

    /// Times, in seconds from the first buffer, at which each event happened.
    private func timeline(_ pattern: [(Float, Double)], settings: VoiceActivityDetector.Settings = .init()) -> [(Double, VoiceActivityDetector.Event)] {
        var vad = VoiceActivityDetector(settings: settings)
        var clock = 0.0
        var events: [(Double, VoiceActivityDetector.Event)] = []
        for (level, seconds) in pattern {
            for _ in 0..<Int((seconds / step).rounded()) {
                clock += step
                if let event = vad.process(level: level, duration: step) { events.append((clock, event)) }
            }
        }
        return events
    }

    @Test func endingRules() {
        let settings = VoiceActivityDetector.Settings()
        #expect(settings.shouldEnd(speaking: 2, quiet: 0.3) == nil, "a breath early in a sentence carries on")
        #expect(settings.shouldEnd(speaking: 2, quiet: 1.2) == .pause)
        #expect(settings.shouldEnd(speaking: 6, quiet: 0.3) == .breath)
        #expect(settings.shouldEnd(speaking: 6, quiet: 0.1) == nil)
        #expect(settings.shouldEnd(speaking: 10, quiet: 0) == .tooLong)
    }

    /// Syllables with breaths between phrases, never a pause as long as the hangover: the case where
    /// nothing used to be translated until fifteen seconds in.
    @Test func talkingWithoutPausesIsTranslatedEveryFewSeconds() {
        var pattern: [(Float, Double)] = [(-65, 1)]
        for _ in 0..<12 {
            for _ in 0..<5 { pattern += [(-25, 0.25), (-60, 0.08)] }
            pattern.append((-60, 0.35))
        }
        let events = timeline(pattern)
        let ends = events.filter { $0.1 == .ended }.map(\.0)
        #expect(ends.count >= 3)
        let first = try? #require(ends.first)
        #expect((first ?? 99) < 1 + 7, "the first sentence ends within seven seconds of starting")
        #expect(zip(ends, ends.dropFirst()).allSatisfy { $1 - $0 < 8 })
    }

    @Test func talkingWithoutEvenABreathIsCutAndCarriesStraightOn() {
        var pattern: [(Float, Double)] = [(-65, 1)]
        for _ in 0..<80 { pattern += [(-25, 0.25), (-60, 0.06)] }
        let events = timeline(pattern)
        #expect(events.map(\.1) == [.started, .ended, .started, .ended, .started])
        let cut = events[1].0, resumed = events[2].0
        #expect(abs(cut - 11) < 0.05, "cut ten seconds after the talking began")
        #expect(resumed - cut < 0.3, "the next sentence starts with the next syllable")
    }

    /// The floor starts far below an ordinary room. Without learning the room first, its hum opened an
    /// utterance at once that ran for seconds.
    @Test func aRoomsHumDoesNotStartSpeech() {
        #expect(timeline([(-45, 4)]).isEmpty)
        #expect(timeline([(-45, 2), (-25, 1)]).map(\.1) == [.started])
    }

    @Test func theClosingQuietIsReported() {
        var vad = VoiceActivityDetector()
        _ = feed(&vad, -65, for: 1)
        _ = feed(&vad, -25, for: 2)
        _ = feed(&vad, -65, for: 1.5)
        #expect(abs(vad.closingQuiet - 1.2) < 0.03)
        _ = feed(&vad, -25, for: 11)
        #expect(vad.closingQuiet == 0, "cut for running long, with no quiet at all")
    }

    @Test func aLongHoldIsSplitAtABreath() {
        var gate = SpeechGate()
        func run(_ level: Float, _ seconds: Double) -> [VoiceActivityDetector.Event] {
            (0..<Int((seconds / step).rounded())).compactMap { _ in gate.process(level: level, duration: step) }
        }
        _ = run(-65, 1)
        gate.hold()
        var events = run(-25, 3) + run(-65, 0.4)
        #expect(events == [.started], "a breath early on doesn't split it")
        events = run(-25, 3) + run(-65, 0.4)
        #expect(events == [.ended, .started], "one after five seconds does, and the hold carries on as a new message")
        #expect(abs(gate.closingQuiet - 0.3) < 0.03)
        #expect(run(-25, 1).isEmpty)
        #expect(gate.release() == .ended)
    }

    @Test func aSilentHoldIsNeverSplit() {
        var gate = SpeechGate()
        gate.hold()
        let events = (0..<Int(8 / step)).compactMap { _ in gate.process(level: -65, duration: step) }
        #expect(events == [.started])
    }
}

@Suite struct LiveDraftTests {
    private func reading(_ language: LanguageID, _ text: String, _ confidence: Double = 0.9) -> Hypothesis {
        Hypothesis(language: language, text: text, confidence: confidence)
    }

    @Test func picksTheReadingInTheRightScript() {
        let picked = DraftPicker.pick(
            [reading(.english, "and young ha say"), reading(.korean, "안녕하세요 만나서")], speechSeconds: 1.5, current: nil
        )
        #expect(picked?.language == .korean)
    }

    @Test func keepsItsLanguageUnlessAnotherIsClearlyAhead() {
        let close = [reading(.english, "I think so", 0.8), reading(.spanish, "a ti en so", 0.85)]
        #expect(DraftPicker.pick(close, speechSeconds: 1, current: .english)?.language == .english)
        let clear = [reading(.english, "and young ha say", 0.3), reading(.korean, "안녕하세요 만나서", 0.9)]
        #expect(DraftPicker.pick(clear, speechSeconds: 1.5, current: .english)?.language == .korean)
    }

    @Test func tooLittleToShowIsNothing() {
        #expect(DraftPicker.pick([reading(.english, "a"), reading(.korean, "")], speechSeconds: 0.5, current: nil) == nil)
    }

    @Test func eachSeatReadsItInItsLanguage() {
        var draft = LiveDraft(language: .english, text: "Nice to", translations: [.korean: "반가"])
        #expect(draft.text(in: .english) == "Nice to")
        #expect(draft.text(in: .korean) == "반가")
        #expect(draft.text(in: .spanish) == nil)
        draft.update(language: .english, text: "Nice to meet you")
        #expect(draft.text(in: .korean) == "반가", "the older translation stays until the new one arrives")
        draft.update(language: .korean, text: "안녕하세요")
        #expect(draft.translations.isEmpty, "a translation from another language is dropped")
    }
}

@Suite struct CarryOnTests {
    /// Talking that goes on past a breath cut is picked up at once, not after the floor has crept up
    /// toward the voice (which lost almost four seconds on the phone).
    @Test func speechAfterABreathCutIsTakenUpAgainAtOnce() {
        var vad = VoiceActivityDetector()
        let step = 0.02
        var clock = 0.0
        var events: [(Double, VoiceActivityDetector.Event)] = []
        func run(_ level: Float, _ seconds: Double) {
            for _ in 0..<Int((seconds / step).rounded()) {
                clock += step
                if let event = vad.process(level: level, duration: step) { events.append((clock, event)) }
            }
        }
        run(-65, 1)
        for _ in 0..<20 { run(-25, 0.25); run(-40, 0.06) }
        run(-40, 0.35)
        // Softer syllables after the breath: about 9 dB over the floor (near -44 here), under the onset margin.
        for _ in 0..<10 { run(-35, 0.25); run(-40, 0.06) }
        let kinds = events.map(\.1)
        #expect(kinds.prefix(3) == [.started, .ended, .started])
        if events.count >= 3 {
            #expect(events[2].0 - events[1].0 < 0.5)
        }
    }
}
