import Testing
@testable import RelayCore

/// Feeds a level for `seconds` in 20 ms buffers (about what a 1024-frame tap delivers at 48 kHz).
private func feed(
    _ vad: inout VoiceActivityDetector, level: Float, seconds: Double
) -> [VoiceActivityDetector.Event] {
    let step = 0.02
    return (0..<Int((seconds / step).rounded())).compactMap { _ in vad.process(level: level, duration: step) }
}

@Suite struct VoiceActivityDetectorTests {
    @Test func cuttingOffEndsSpeechButKeepsTheRoomsNoiseFloor() {
        var vad = VoiceActivityDetector()
        _ = feed(&vad, level: -50, seconds: 3)
        let floor = vad.noiseFloor
        #expect(feed(&vad, level: -20, seconds: 0.5) == [.started])
        let cut = vad.cutOff()
        #expect(cut && !vad.isSpeaking)
        #expect(abs(vad.noiseFloor - floor) < 3, "speech barely moves the floor, and cutting off doesn't reset it")
        let cutAgain = vad.cutOff()
        #expect(!cutAgain, "nothing left to cut off")
        #expect(feed(&vad, level: -50, seconds: 1).isEmpty, "the room's own noise doesn't start speech afterward")
        #expect(feed(&vad, level: -20, seconds: 0.5) == [.started])
    }

    @Test func speechOverQuietRoomIsOneUtterance() {
        var vad = VoiceActivityDetector()
        #expect(feed(&vad, level: -65, seconds: 1).isEmpty)
        #expect(feed(&vad, level: -30, seconds: 2) == [.started])
        #expect(feed(&vad, level: -65, seconds: 1.5) == [.ended])
    }

    /// A soft speaker in a moderately noisy room: 11 dB over the background, enough to count as speech.
    @Test func softSpeechOverModestNoiseStillStarts() {
        var vad = VoiceActivityDetector()
        _ = feed(&vad, level: -51, seconds: 5)
        #expect(feed(&vad, level: -40, seconds: 1) == [.started])
    }

    @Test func oneSecondThinkingPauseDoesNotSplitASentence() {
        var vad = VoiceActivityDetector()
        _ = feed(&vad, level: -65, seconds: 1)
        var events = feed(&vad, level: -30, seconds: 1.5)
        events += feed(&vad, level: -65, seconds: 1.0)
        events += feed(&vad, level: -30, seconds: 1.5)
        #expect(events == [.started])
    }

    @Test func shortPausesInsideASentenceDontSplitIt() {
        var vad = VoiceActivityDetector()
        _ = feed(&vad, level: -65, seconds: 1)
        var events = feed(&vad, level: -30, seconds: 1)
        events += feed(&vad, level: -65, seconds: 0.3)
        events += feed(&vad, level: -30, seconds: 1)
        #expect(events == [.started])
    }

    @Test func clicksShorterThanOnsetAreIgnored() {
        var vad = VoiceActivityDetector()
        _ = feed(&vad, level: -65, seconds: 1)
        #expect(feed(&vad, level: -20, seconds: 0.06).isEmpty)
        #expect(feed(&vad, level: -65, seconds: 1).isEmpty)
    }

    @Test func steadyBackgroundNoiseBecomesTheFloor() {
        var vad = VoiceActivityDetector()
        let cafe: Float = -38
        let events = feed(&vad, level: cafe, seconds: 20)
        #expect(events.count <= 2)
        #expect(!vad.isSpeaking)
        #expect(abs(vad.noiseFloor - cafe) < 1)
        #expect(feed(&vad, level: cafe + 15, seconds: 1) == [.started])
    }

    @Test func longMonologueIsCutAtMaxUtterance() {
        var vad = VoiceActivityDetector()
        _ = feed(&vad, level: -65, seconds: 1)
        var events: [VoiceActivityDetector.Event] = []
        // Syllables with short dips between them, as in real continuous speech.
        for _ in 0..<40 {
            events += feed(&vad, level: -25, seconds: 0.3)
            events += feed(&vad, level: -60, seconds: 0.1)
        }
        #expect(events == [.started, .ended, .started], "dips this short aren't breaths, so it runs to the limit")
    }

    @Test func ignoresUnusableInput() {
        var vad = VoiceActivityDetector()
        #expect(vad.process(level: .nan, duration: 0.02) == nil)
        #expect(vad.process(level: -10, duration: 0) == nil)
    }
}

@Suite struct LanguageResolverTests {
    private let noPlausibility: (String, LanguageID) -> Double = { _, _ in 0 }

    @Test func confidentHangulBeatsUnsureEnglishGuess() {
        let korean = Hypothesis(language: .korean, text: "안녕하세요 만나서 반가워요", confidence: 0.9)
        let english = Hypothesis(language: .english, text: "Anyone has a yo", confidence: 0.35)
        #expect(LanguageResolver.resolve([english, korean], speechSeconds: 1.5, plausibility: noPlausibility) == korean)
    }

    @Test func confidentEnglishBeatsUnsureKoreanGuess() {
        let english = Hypothesis(language: .english, text: "Where is the train station?", confidence: 0.92)
        let korean = Hypothesis(language: .korean, text: "웨얼 이즈 더", confidence: 0.3)
        #expect(LanguageResolver.resolve([korean, english], speechSeconds: 1.5, plausibility: noPlausibility) == english)
    }

    @Test func wrongScriptOutputLosesAtEqualConfidence() {
        let korean = Hypothesis(language: .korean, text: "OK", confidence: 0.6)
        let english = Hypothesis(language: .english, text: "OK", confidence: 0.6)
        #expect(LanguageResolver.resolve([korean, english], speechSeconds: 1.5, plausibility: noPlausibility) == english)
    }

    /// Readings captured on an iPhone 16 Pro: the English recognizer's confidence is what separates them.
    @Test func realDeviceReadingsResolveByConfidenceNotClassifier() {
        let hangulAlwaysLooksKorean: (String, LanguageID) -> Double = { _, language in language == .korean ? 1 : 0.5 }
        let englishSpoken = [
            Hypothesis(language: .korean, text: "헬로 하우 아유", confidence: 0.72),
            Hypothesis(language: .english, text: "Hello how are you", confidence: 0.88),
        ]
        let koreanSpoken = [
            Hypothesis(language: .english, text: "Anyone has a", confidence: 0.44),
            Hypothesis(language: .korean, text: "안녕하세요 반가워요", confidence: 0.61),
        ]
        #expect(LanguageResolver.resolve(englishSpoken, speechSeconds: 1.5, plausibility: hangulAlwaysLooksKorean)?.language == .english)
        #expect(LanguageResolver.resolve(koreanSpoken, speechSeconds: 1.5, plausibility: hangulAlwaysLooksKorean)?.language == .korean)
    }

    /// Also from the device: the Korean recognizer caught a 3-syllable fragment of an English sentence at 0.91.
    @Test func confidentFragmentLosesToFullTranscript() {
        let fragment = Hypothesis(language: .korean, text: "오케이", confidence: 0.91)
        let full = Hypothesis(language: .english, text: "Sounds good to me", confidence: 0.83)
        #expect(LanguageResolver.resolve([fragment, full], speechSeconds: 1.1)?.language == .english)
    }

    @Test func coverageComparesLettersToTypicalSpeakingRate() {
        let english = Hypothesis(language: .english, text: "Hello there", confidence: 0.8)
        #expect(LanguageResolver.coverage(of: english, speechSeconds: 1) == 10.0 / 11.0)
        #expect(LanguageResolver.coverage(of: english, speechSeconds: 0.1) == 1)
        #expect(LanguageResolver.coverage(of: english, speechSeconds: 0) == 0)
    }

    @Test func classifierBreaksTiesBetweenSameScriptLanguages() {
        let english = Hypothesis(language: .english, text: "Dónde está la estación", confidence: 0.7)
        let spanish = Hypothesis(language: .spanish, text: "Dónde está la estación", confidence: 0.68)
        let korean = Hypothesis(language: .korean, text: "돈데", confidence: 0.3)
        #expect(LanguageResolver.resolve([english, spanish, korean], speechSeconds: 1.5)?.language == .spanish)
    }

    @Test func emptyReadingsAreIgnored() {
        let english = Hypothesis(language: .english, text: "Thanks", confidence: 0.8)
        let korean = Hypothesis(language: .korean, text: "  ", confidence: 0.99)
        #expect(LanguageResolver.resolve([korean, english], speechSeconds: 1.5, plausibility: noPlausibility) == english)
    }

    @Test func lowScoringNoiseResolvesToNothing() {
        let english = Hypothesis(language: .english, text: "Hm", confidence: 0.1)
        let korean = Hypothesis(language: .korean, text: "음", confidence: 0.1)
        #expect(LanguageResolver.resolve([english, korean], speechSeconds: 1.5, plausibility: noPlausibility) == nil)
        #expect(LanguageResolver.resolve([], speechSeconds: 1.5, plausibility: noPlausibility) == nil)
    }

    @Test func plausibilityUsesOnDeviceTextClassifier() {
        let sentence = "I would like to order two coffees, please."
        #expect(LanguageResolver.plausibility(of: sentence, as: .english) > 0.8)
        #expect(LanguageResolver.plausibility(of: sentence, as: .korean) < 0.1)
        #expect(LanguageResolver.plausibility(of: "커피 두 잔 주세요", as: .korean) > 0.8)
    }

    @Test func scriptShareCountsOnlyLetters() {
        #expect(Script.hangul.share(in: "안녕! 123") == 1)
        #expect(Script.latin.share(in: "안녕 hi") == 0.5)
        #expect(Script.han.share(in: "你好") == 1)
        #expect(Script.latin.share(in: "123 !?") == 0)
    }
}

@Suite struct OpenMicSupportTests {
    @Test func rmsDecibelsOfKnownSignals() {
        #expect(AudioMath.rmsDecibels(of: [Float]()) == AudioMath.silenceDecibels)
        #expect(AudioMath.rmsDecibels(of: [Float](repeating: 0, count: 64)) == AudioMath.silenceDecibels)
        #expect(abs(AudioMath.rmsDecibels(of: [Float](repeating: 1, count: 64))) < 0.001)
        #expect(abs(AudioMath.rmsDecibels(of: [Float](repeating: 0.1, count: 64)) + 20) < 0.001)
    }

    @Test func utteranceLanguageMapsToItsSeat() {
        let seats = SeatLanguages(near: .english, far: .korean)
        #expect(seats.seat(for: .korean) == .far)
        #expect(seats.seat(for: .english) == .near)
        #expect(seats.seat(for: .spanish) == nil)
        #expect(SeatLanguages(near: .korean, far: .korean).seat(for: .korean) == .near)
    }

    @Test func missingDownloadsAndProgressPerLanguage() {
        var report = ReadinessReport(requirements: Requirement.all(for: [.english, .korean]))
        report.set(.ready, for: .microphone)
        report.set(.ready, for: .speech(.english))
        report.set(.working(progress: 0.5), for: .speech(.korean))
        report.set(.ready, for: .translation(from: .english, to: .korean))
        report.set(.needsAction, for: .translation(from: .korean, to: .english))

        let missing = report.missingDownloads(for: .korean)
        #expect(missing == [.speech(.korean), .translation(from: .korean, to: .english)])
        #expect(report.missingDownloads(for: .english) == [.translation(from: .korean, to: .english)])
        #expect(report.progress(of: missing) == 0.25)
        #expect(report.progress(of: []) == 1)
    }
}

@Suite struct RecognizerTimelineTests {
    @Test func backToBackBuffersCarryNoTimestamp() {
        var timeline = RecognizerTimeline()
        #expect(timeline.place(intendedStart: 0, duration: 0.0214) == nil)
        // Mic says the next buffer starts at 0.02133s; the resampled one ran slightly longer. Still contiguous.
        #expect(timeline.place(intendedStart: 0.021333, duration: 0.0214) == nil)
        #expect(abs(timeline.nextStart - 0.0428) < 1e-9)
    }

    @Test func gapAfterSilenceGetsExplicitStartThatNeverOverlaps() {
        var timeline = RecognizerTimeline()
        _ = timeline.place(intendedStart: 0, duration: 2)
        let start = timeline.place(intendedStart: 3.5, duration: 0.02)
        #expect(start == 3.5)
        #expect(start.map { $0 >= 2 } == true)
        #expect(abs(timeline.nextStart - 3.52) < 1e-9)
    }

    @Test func finalizeTimeStaysInsideAudioActuallySent() {
        var timeline = RecognizerTimeline()
        #expect(timeline.finalizableThrough == 0)
        _ = timeline.place(intendedStart: 0, duration: 1.4995)
        #expect(timeline.finalizableThrough < 1.4995)
        #expect(timeline.finalizableThrough > 1.49)
    }

    @Test func intendedStartBeforeTimelineEndNeverGoesBackwards() {
        var timeline = RecognizerTimeline()
        _ = timeline.place(intendedStart: 0, duration: 1.001)
        #expect(timeline.place(intendedStart: 1.0, duration: 0.5) == nil)
        #expect(abs(timeline.nextStart - 1.501) < 1e-9)
    }
}

@Suite struct TranscriptTextTests {
    @Test func removesEllipsesLeftByDroppedFillers() {
        #expect(TranscriptText.tidy("… I think so") == "I think so")
        #expect(TranscriptText.tidy("So... yeah, that works") == "So yeah, that works")
        #expect(TranscriptText.tidy("Well … okay") == "Well okay")
    }

    @Test func collapsesStrayCommas() {
        #expect(TranscriptText.tidy(", , that's funny") == "that's funny")
        #expect(TranscriptText.tidy("Right , , so then") == "Right, so then")
    }

    @Test func leavesCleanTextAlone() {
        #expect(TranscriptText.tidy("Where is the station?") == "Where is the station?")
        #expect(TranscriptText.tidy("커피 두 잔 주세요.") == "커피 두 잔 주세요.")
        #expect(TranscriptText.tidy("你好，我想要咖啡。") == "你好，我想要咖啡。")
    }

    @Test func laughterLeftoversHaveNoWords() {
        #expect(!TranscriptText.hasWords(TranscriptText.tidy("…")))
        #expect(!TranscriptText.hasWords(", ."))
        #expect(TranscriptText.hasWords("Oh"))
        #expect(TranscriptText.hasWords("네"))
    }

    @Test func resolverIgnoresLaughterOnlyReadings() {
        let laugh = Hypothesis(language: .korean, text: "…", confidence: 0.88)
        #expect(LanguageResolver.resolve([laugh], speechSeconds: 2.7) == nil)
    }
}
