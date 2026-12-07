@preconcurrency import AVFoundation
import RelayCore
import Synchronization

/// Reads text aloud with the voices already on the phone, which run on-device, through the mic's own
/// engine (`VoiceOutput`) so echo cancellation can remove it. Reports when it starts and when the last
/// of it has actually played, so listening can skip Relay's own voice.
@MainActor
final class Speaker: NSObject {
    /// Room echo still reaches the mic a moment after the speaker goes quiet.
    private static let echoTail: Duration = .milliseconds(300)

    var onSpeakingChanged: ((Bool) -> Void)?
    /// Where to play right now; nil (nothing is read) when not listening with echo cancellation.
    var output: (() -> VoiceOutput?)?

    private let synthesizer = AVSpeechSynthesizer()
    /// Readings handed over and not yet heard to the end, by utterance.
    private var readings: [ObjectIdentifier: Playback] = [:]
    /// Bumped by `stop`, so callbacks from readings it cut short change nothing.
    private var generation = 0
    private var echo: Task<Void, Never>?
    private var began = ContinuousClock.now

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// What to tell someone turning read-aloud on for a language this iPhone has no voice for; nil when it has one.
    static func missingVoiceNotice(for language: LanguageID) -> String? {
        guard voice(for: language) == nil else { return nil }
        return "This iPhone has no \(language.info.englishName) voice. Add one in Settings → Accessibility → Spoken Content → Voices."
    }

    /// The best-sounding installed voice for the language; nil when the phone has none.
    static func voice(for language: LanguageID) -> AVSpeechSynthesisVoice? {
        let locale = language.info.speechLocaleID
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == locale }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: locale)
    }

    func speak(_ text: String, in language: LanguageID) {
        guard let voice = Self.voice(for: language), let output = output?() else {
            Diagnostics.speech.error("can't read aloud in \(language.rawValue, privacy: .public): no voice or no output")
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let playback = Playback()
        let generation = generation
        let id = ObjectIdentifier(utterance)
        echo?.cancel()
        if readings.isEmpty { began = .now }
        readings[id] = playback
        Diagnostics.speech.info("reading aloud in \(language.rawValue, privacy: .public)")
        onSpeakingChanged?(true)
        let heard: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.finished(id, of: generation) }
        }
        synthesizer.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                if playback.end() { heard() }
                return
            }
            playback.schedule()
            let scheduled = output.play(pcm) { if playback.play() { heard() } }
            if !scheduled, playback.play() { heard() }
        }
    }

    func stop() {
        guard !readings.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        output?()?.stop()
        generation += 1
        echo?.cancel()
        readings = [:]
        onSpeakingChanged?(false)
    }

    private func finished(_ id: ObjectIdentifier, of generation: Int) {
        guard generation == self.generation, readings.removeValue(forKey: id) != nil,
              readings.isEmpty
        else { return }
        Diagnostics.speech.info("finished reading aloud after \(Diagnostics.milliseconds(since: self.began)) ms")
        echo = Task {
            try? await Task.sleep(for: Self.echoTail)
            guard !Task.isCancelled else { return }
            onSpeakingChanged?(false)
        }
    }
}

extension Speaker: AVSpeechSynthesizerDelegate {
    /// Backs up the empty buffer that normally marks the end of a reading, so it can't stay open forever.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let playback = self.readings[id], playback.end() else { return }
            self.finished(id, of: self.generation)
        }
    }
}

/// One reading's progress, updated from the synthesizer's and the audio engine's threads. Done once
/// the synthesizer has handed over its last audio and every piece has played; each mutation reports
/// whether it was the one that finished it, so exactly one does.
private final class Playback: Sendable {
    private struct Counts {
        var scheduled = 0
        var played = 0
        var ended = false
        var done = false
    }

    private let counts = Mutex(Counts())

    func schedule() {
        counts.withLock { $0.scheduled += 1 }
    }

    func play() -> Bool {
        counts.withLock { counts in
            counts.played += 1
            return Self.finish(&counts)
        }
    }

    func end() -> Bool {
        counts.withLock { counts in
            counts.ended = true
            return Self.finish(&counts)
        }
    }

    private static func finish(_ counts: inout Counts) -> Bool {
        guard !counts.done, counts.ended, counts.played >= counts.scheduled else { return false }
        counts.done = true
        return true
    }
}
