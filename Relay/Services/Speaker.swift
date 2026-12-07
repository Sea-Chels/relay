@preconcurrency import AVFoundation
import RelayCore

/// Reads text aloud with the voices already on the phone, which run on-device. Reports when it starts
/// and finishes, so listening can skip Relay's own voice.
@MainActor
final class Speaker: NSObject {
    /// The room's echo reaches the mic a moment after the voice stops.
    private static let echoTail: Duration = .milliseconds(400)

    var onSpeakingChanged: ((Bool) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var queued = 0
    private var echo: Task<Void, Never>?
    private var began = ContinuousClock.now

    override init() {
        super.init()
        synthesizer.delegate = self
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
        guard let voice = Self.voice(for: language) else {
            Diagnostics.speech.error("no \(language.rawValue, privacy: .public) voice to read aloud with")
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        echo?.cancel()
        if queued == 0 { began = .now }
        queued += 1
        Diagnostics.speech.info("reading aloud in \(language.rawValue, privacy: .public)")
        onSpeakingChanged?(true)
        synthesizer.speak(utterance)
    }

    func stop() {
        guard queued > 0 else { return }
        synthesizer.stopSpeaking(at: .immediate)
        echo?.cancel()
        queued = 0
        onSpeakingChanged?(false)
    }

    private func finishedOne() {
        guard queued > 0 else { return }
        queued -= 1
        guard queued == 0 else { return }
        Diagnostics.speech.info("finished reading aloud after \(Diagnostics.milliseconds(since: self.began)) ms")
        echo = Task {
            try? await Task.sleep(for: Self.echoTail)
            guard !Task.isCancelled else { return }
            onSpeakingChanged?(false)
        }
    }
}

extension Speaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finishedOne() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finishedOne() }
    }
}
