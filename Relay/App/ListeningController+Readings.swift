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

    /// Cohere's reading of the whole sentence: one pass, or one per seated language when it's short or
    /// Whisper isn't sure (see `CohereReading`), then listed words put back (see `WordList.correct`).
    static func accurateReading(
        _ load: Task<AccurateTranscriber?, Never>, samples: [Float], languages: [LanguageID],
        vote: [LanguageID: Double]?, speechSeconds: TimeInterval, words: [String]
    ) async -> Hypothesis? {
        guard !samples.isEmpty, let transcriber = await load.value else { return nil }
        let began = ContinuousClock.now
        var passes: [CohereReading.Pass] = []
        for language in CohereReading.passes(vote: vote, seated: languages, speechSeconds: speechSeconds) {
            do {
                let reading = try await transcriber.transcribe(samples, language: language)
                passes.append(CohereReading.Pass(
                    told: language, text: reading.text.trimmingCharacters(in: .whitespacesAndNewlines),
                    confidence: reading.confidence
                ))
            } catch {
                Diagnostics.speech.error("higher accuracy failed in \(language.rawValue, privacy: .public): \(error.localizedDescription)")
            }
        }
        guard var picked = CohereReading.pick(passes, seated: languages) else { return nil }
        var replaced = 0
        if picked.language.info.wordListUsesDictation, !words.isEmpty {
            let corrected = WordList.correct(picked.text, words: words)
            replaced = corrected.replaced
            picked = Hypothesis(language: picked.language, text: corrected.text, confidence: picked.confidence)
        }
        Diagnostics.speech.info("""
            higher accuracy: \(passes.count) passes, read as \(picked.language.rawValue, privacy: .public), \
            chars \(picked.text.count), confidence \(picked.confidence ?? -1, format: .fixed(precision: 2)), \
            listed words put back \(replaced), \(Diagnostics.milliseconds(since: began)) ms
            """)
        return picked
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
