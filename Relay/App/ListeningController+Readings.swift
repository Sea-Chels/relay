import Foundation
import RelayCore

/// Reading one finished sentence: the audio-only steps `resolve` runs beside or instead of Apple's
/// recognizers (Whisper's vote and fallback, Cohere, the pitch curve).
extension ListeningController {
    @concurrent
    static func finalRise(of samples: [Float]) async -> [Intonation.Frame] {
        Intonation.contour(samples, sampleRate: SpokenLanguageDetector.sampleRate)
    }

    #if DEBUG
    /// The pitch curve of the sentence's last voiced second and a half, for tuning: Hz per frame,
    /// "·" for unvoiced, "_" for too quiet. Numbers only, never words.
    static func logContour(_ frames: [Intonation.Frame]) {
        guard let loudest = frames.map(\.decibels).max() else { return }
        let settings = Intonation.Settings()
        let audible = frames.lastIndex { $0.decibels >= loudest + settings.quietDecibels } ?? frames.count - 1
        let shown = frames.prefix(audible + 1).suffix(Int(1.5 / settings.hopSeconds))
        let curve = shown.map { frame in
            if frame.decibels < loudest + settings.quietDecibels { return "_" }
            return frame.hz.map { String(Int($0.rounded())) } ?? "·"
        }.joined(separator: " ")
        Diagnostics.speech.info("pitch curve: \(curve, privacy: .public)")
    }
    #endif

    static func spokenVote(
        _ detectorLoad: Task<SpokenLanguageDetector?, Never>?, samples: [Float], languages: [LanguageID]
    ) async -> [LanguageID: Double]? {
        guard !samples.isEmpty, let detector = await detectorLoad?.value else { return nil }
        do {
            return try await detector.probabilities(of: samples, among: languages)
        } catch {
            Diagnostics.speech.error("spoken vote failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Cohere's reading of the whole sentence, told the language Whisper heard (see `CohereReading`).
    /// It reports no confidence, so its messages never get a "may be misheard" marker.
    static func accurateReading(
        _ load: Task<AccurateTranscriber?, Never>, samples: [Float], languages: [LanguageID],
        vote: [LanguageID: Double]?
    ) async -> Hypothesis? {
        guard !samples.isEmpty, let transcriber = await load.value else { return nil }
        let prompt = CohereReading.prompt(vote: vote, seated: languages)
        let began = ContinuousClock.now
        do {
            let text = try await transcriber.transcribe(samples, language: prompt)
            let language = CohereReading.language(of: text, prompted: prompt, seated: languages)
            Diagnostics.speech.info("""
                higher accuracy: chars \(text.count), told \(prompt?.rawValue ?? "nothing", privacy: .public), \
                read as \(language?.rawValue ?? "none", privacy: .public), \(Diagnostics.milliseconds(since: began)) ms
                """)
            guard let language, TranscriptText.hasWords(text) else { return nil }
            return Hypothesis(language: language, text: text, confidence: nil)
        } catch {
            Diagnostics.speech.error("higher accuracy failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// The sound was clearly `language` but its recognizer wrote nothing or a fragment: ask Whisper for the words.
    static func whisperReading(
        _ detectorLoad: Task<SpokenLanguageDetector?, Never>?, samples: [Float], language: LanguageID,
        speechSeconds: TimeInterval
    ) async -> String? {
        guard let detector = await detectorLoad?.value,
              let reading = try? await detector.transcribe(samples, as: language)
        else { return nil }
        let text = WhisperFallback.accept(reading, speechSeconds: speechSeconds)
        Diagnostics.speech.info("""
            whisper fallback in \(language.rawValue): \(text == nil ? "rejected" : "\(text?.count ?? 0) chars"), \
            no-speech \(reading.noSpeechProbability, format: .fixed(precision: 2)), \
            log-prob \(reading.averageLogProbability, format: .fixed(precision: 2))
            """)
        return text
    }
}
