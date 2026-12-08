#if DEBUG
import AVFoundation
import Foundation
import FoundationModels
import RelayCore

extension AppModel {
    /// Launch switches for testing with no taps, on a phone or the simulator.
    ///
    /// Sharing: `-debugHost` starts sharing and logs the code; `-debugAutoAllow` lets every joiner in;
    /// `-debugJoin CODE` joins it. `-debugSay TEXT` adds TEXT as this phone's message (once linked, when
    /// joining), because the simulator can't recognize speech. `-debugCorrect TEXT` then corrects it to
    /// TEXT at once, while its first translation is still running, and logs what the message ended with.
    /// `-debugConfidence VALUE` gives that message the recognizer confidence VALUE (0...1), to show the
    /// "may be misheard" marker.
    /// `-debugKoreanLevel LEVEL` (formal, polite or casual) sets the Korean speech level first, and after
    /// `-debugSay` logs which engine made the Korean translation and the level each sentence ended in.
    ///
    /// `-debugPeople COLOR` opens a conversation between "Mina" (teal, the far seat) and this phone's owner
    /// in COLOR (blue, teal, green, violet, rose or orange), to show names and colors without a link.
    /// `-debugColorTheme THEME` (dusk, harbor, meadow or highContrast) switches the color theme two
    /// seconds after launch, to check every screen redraws in place.
    /// `-debugSpeechEngine ENGINE` (standard or higherAccuracy) chooses the speech engine before any
    /// listening flag runs; it stays chosen afterward.
    ///
    /// App lock: `-debugSetPin CODE` and `-debugSetEraseCode CODE` set them and lock the app;
    /// `-debugGuess CODE` (repeatable) enters a code on the lock screen and logs the answer.
    ///
    /// Words: `-debugListenFor WORDS` (comma-separated) sets the words to listen for before anything else
    /// and puts the earlier list back after `-debugAccuracy`.
    ///
    /// Audio: `-debugListen` turns the mic on; `-debugInterrupt` then posts the notice iOS sends when a
    /// call or Siri takes the mic, and logs the listening state after. `-debugSwitchMic` then switches
    /// the mic as a swipe on the orb does and logs which mics were offered. `-debugAfter SECONDS` waits
    /// that long first, so either can land in the middle of a sentence.
    ///
    /// Start requests: `-debugRequestListen` asks to listen the way Siri and Shortcuts do (before any
    /// `-debugGuess`, so a PIN makes it wait); the listening state is logged after the guesses.
    /// `-debugRemovePin` turns the PIN off at the end.
    ///
    /// Read aloud: with `-debugListen`, `-debugReadAloud TEXT` adds TEXT as this phone's message with
    /// read-aloud on for the far seat, then logs how many messages the mic heard while its translation
    /// was read. `-debugNoDeafen` lets the mic hear Relay's voice, to show what the deafening prevents.
    /// `-debugEcho` sets up the mic as for read-aloud without reading (echo cancellation when sound goes
    /// to the speaker; see `MicSetup`). `-debugAccuracy SECONDS -debugExpect
    /// TEXT` waits while something plays TEXT aloud nearby, then logs the word error rate of what was
    /// heard (the rate only; never the words). `-debugHold SECONDS -debugExpect TEXT` instead holds the
    /// mic orb that long with the mic off, lets go, and logs the same plus whether the mic went off again.
    ///
    /// Screens: `-debugFinishWelcome` marks the first-launch welcome done. Elsewhere, `-debugShowShare`
    /// opens sharing, `-debugShowCard` the newest message as a "Show them" card, `-debugShowEdit` for editing, `-debugWelcomeDownloads` the welcome's second screen, and `-debugOpenLink URL`
    /// opens a link as the Camera app would.
    /// Word-level edit distance over the expected word count; case and punctuation ignored.
    private static func wordErrorRate(heard: String, expected: String) -> Double {
        func words(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
        }
        let (a, b) = (words(heard), words(expected))
        guard !b.isEmpty else { return a.isEmpty ? 0 : 1 }
        var row = Array(0...b.count)
        for (i, word) in a.enumerated() {
            var next = [i + 1] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                next[j] = min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (word == b[j - 1] ? 0 : 1))
            }
            row = next
        }
        return Double(row[b.count]) / Double(b.count)
    }

    func runDebugHooks(arguments: [String]) async {
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        func values(after flag: String) -> [String] {
            arguments.indices.filter { arguments[$0] == flag && arguments.indices.contains($0 + 1) }.map { arguments[$0 + 1] }
        }
        let listenForBefore = settings.listenFor
        if let words = value(after: "-debugListenFor") {
            setListenFor(words)
        }
        if arguments.contains("-debugAutoAllow") {
            link.onJoinRequest = { [weak self] person in self?.link.allow(person.phone) }
        }
        if arguments.contains("-debugHost") {
            await hostSharedConversation()
            if case .hosting(let code) = link.role {
                Diagnostics.link.info("debug host code \(code, privacy: .public)")
            }
        }
        if let code = value(after: "-debugJoin") {
            joinSharedConversation(code: code)
            for _ in 0..<60 where !link.isLinked {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard link.isLinked else { return }
            try? await Task.sleep(for: .seconds(1))
        }
        if let color = value(after: "-debugPeople").flatMap(PersonColor.init(rawValue:)) {
            setPersonColor(color)
            var shown = Conversation(createdAt: .now)
            shown.append(Utterance(
                seat: .far, sourceLanguage: seatLanguages.far, sourceText: "Is the station far from here?",
                spokenAt: .now.addingTimeInterval(-20), speakerName: "Mina", speakerColor: .teal
            ))
            shown.append(Utterance(
                seat: .near, sourceLanguage: seatLanguages.near, sourceText: "About ten minutes on foot.",
                spokenAt: .now.addingTimeInterval(-10), speakerName: "Aaron", speakerColor: color
            ))
            replaceConversation(with: shown)
        }
        if let theme = value(after: "-debugColorTheme").flatMap(ColorTheme.init(rawValue:)) {
            Task {
                try? await Task.sleep(for: .seconds(2))
                settingsStore.setColorTheme(theme)
            }
        }
        if let level = value(after: "-debugKoreanLevel").flatMap(HonorificLevel.init(rawValue:)) {
            setKoreanLevel(level)
            Diagnostics.translation.info("""
                debug korean: polishing \(self.canPolishKorean), model \(String(describing: SystemLanguageModel.default.availability), privacy: .public)
                """)
        }
        if let text = value(after: "-debugSay") {
            let end = Date.now
            heard(ListeningController.Heard(
                number: nil,
                hypothesis: Hypothesis(
                    language: seatLanguages.near, text: text, confidence: value(after: "-debugConfidence").flatMap(Double.init)
                ),
                start: end.addingTimeInterval(-2), end: end, level: -25
            ))
            await flushSaves()
            if arguments.contains("-debugKoreanLevel"), let said = conversation.utterances.last {
                try? await Task.sleep(for: .seconds(8))
                let korean = conversation.utterances.first { $0.id == said.id }?.translations[.korean]
                let levels = HonorificLevel.sentences(of: korean?.text ?? "").map { HonorificLevel.of(sentence: $0)?.rawValue ?? "none" }
                Diagnostics.translation.info("""
                    debug korean: \(korean?.engine.rawValue ?? "missing", privacy: .public) \
                    \(korean?.quality.rawValue ?? "", privacy: .public), sentence levels \(levels, privacy: .public)
                    """)
            }
        }
        if let text = value(after: "-debugCorrect"), let said = conversation.utterances.last {
            correct(said.id, to: text)
            try? await Task.sleep(for: .seconds(6))
            let fixed = conversation.utterances.first { $0.id == said.id }
            Diagnostics.translation.info(
                "debug correction: text replaced \(fixed?.sourceText == text), translations \(fixed?.translations.count ?? 0)"
            )
        }
        if let pin = value(after: "-debugSetPin") {
            await lock.setPin(pin)
        }
        if let code = value(after: "-debugSetEraseCode") {
            let accepted = await lock.setEraseCode(code)
            Diagnostics.storage.info("debug erase code accepted: \(accepted)")
        }
        if arguments.contains("-debugSetPin") || arguments.contains("-debugSetEraseCode") {
            lock.lock()
        }
        if let engine = value(after: "-debugSpeechEngine").flatMap(SpeechEngine.init(rawValue:)) {
            setSpeechEngine(engine)
        }
        // Read-aloud would speak the translations of what's played; it's off for the run, then restored.
        let readAloudBefore = settings.readAloud
        if arguments.contains("-debugAccuracy") {
            for seat in Seat.allCases { setReadAloud(false, for: seat) }
        }
        if arguments.contains("-debugEcho") {
            listener.update(mic: MicSetup(readsAloud: true, prefersWornMic: listener.mic.prefersWornMic))
        }
        if arguments.contains("-debugListen") {
            toggleListening()
            for _ in 0..<40 where listener.state != .listening {
                try? await Task.sleep(for: .milliseconds(250))
            }
            let report = readiness.report
            let missing = report.requirements.filter { report.status(of: $0) != .ready }.map { String(describing: $0) }
            Diagnostics.speech.info("""
                debug listening state \(String(describing: self.listener.state), privacy: .public); \
                not ready: \(missing.joined(separator: ", "), privacy: .public)
                """)
        }
        if let seconds = value(after: "-debugAfter").flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(seconds))
        }
        if arguments.contains("-debugSwitchMic") {
            Diagnostics.speech.info("debug mics offered \(String(describing: self.listener.micOptions), privacy: .public)")
            listener.switchMic()
        }
        if arguments.contains("-debugRequestListen") {
            requestListening()
            Diagnostics.speech.info("debug requested listening; state \(String(describing: self.listener.state), privacy: .public)")
        }
        if let text = value(after: "-debugReadAloud") {
            if arguments.contains("-debugNoDeafen") { narrator.speaker.onSpeakingChanged = nil }
            let before = settings.readAloud
            setReadAloud(false, for: .near)
            setReadAloud(true, for: .far)
            // Turning read-aloud on restarts the mic with echo cancellation.
            try? await Task.sleep(for: .seconds(1))
            for _ in 0..<40 where listener.state != .listening {
                try? await Task.sleep(for: .milliseconds(250))
            }
            let count = conversation.utterances.count
            let end = Date.now
            heard(ListeningController.Heard(
                number: nil,
                hypothesis: Hypothesis(language: seatLanguages.near, text: text, confidence: nil),
                start: end.addingTimeInterval(-2), end: end, level: -25
            ))
            try? await Task.sleep(for: .seconds(15))
            let echoed = conversation.utterances.count - count - 1
            Diagnostics.speech.info("debug read-aloud: \(echoed) messages heard while reading")
            for seat in Seat.allCases { setReadAloud(before.contains(seat), for: seat) }
        }
        if let seconds = value(after: "-debugAccuracy").flatMap(Double.init), let expected = value(after: "-debugExpect") {
            let count = conversation.utterances.count
            try? await Task.sleep(for: .seconds(seconds))
            let heard = conversation.utterances.dropFirst(count).map(\.sourceText).joined(separator: " ")
            let rate = Self.wordErrorRate(heard: heard, expected: expected)
            let echo = listener.cancelsEcho ? "on" : "off"
            for seat in Seat.allCases { setReadAloud(readAloudBefore.contains(seat), for: seat) }
            if arguments.contains("-debugListenFor") { setListenFor(WordList.text(of: listenForBefore)) }
            Diagnostics.speech.info("debug accuracy, echo cancellation \(echo, privacy: .public): \(self.conversation.utterances.count - count) messages, word error rate \(Int((rate * 100).rounded()))%")
        }
        if let seconds = value(after: "-debugHold").flatMap(Double.init), let expected = value(after: "-debugExpect") {
            let count = conversation.utterances.count
            holdToTalk(true)
            try? await Task.sleep(for: .seconds(seconds))
            holdToTalk(false)
            try? await Task.sleep(for: .seconds(5))
            let heard = conversation.utterances.dropFirst(count).map(\.sourceText).joined(separator: " ")
            let rate = Self.wordErrorRate(heard: heard, expected: expected)
            Diagnostics.speech.info("""
                debug hold: \(self.conversation.utterances.count - count) messages, word error rate \
                \(Int((rate * 100).rounded()))%, mic after letting go \(String(describing: self.listener.state), privacy: .public)
                """)
        }
        if arguments.contains("-debugInterrupt") {
            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )
            try? await Task.sleep(for: .seconds(1))
            Diagnostics.speech.info("debug after interruption: \(String(describing: self.listener.state), privacy: .public), notice \(self.notice ?? "none", privacy: .public)")
        }
        for guess in values(after: "-debugGuess") {
            let answer = await lock.unlock(with: guess)
            Diagnostics.storage.info("debug guess answered \(String(describing: answer), privacy: .public)")
        }
        if arguments.contains("-debugRequestListen") {
            try? await Task.sleep(for: .seconds(3))
            Diagnostics.speech.info("debug after the request: \(String(describing: self.listener.state), privacy: .public)")
        }
        if arguments.contains("-debugFinishWelcome") {
            welcome.finish()
        }
        if arguments.contains("-debugRemovePin") {
            lock.removePin()
        }
    }
}
#endif
