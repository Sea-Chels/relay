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

    static func sampleIndex(_ seconds: TimeInterval) -> Int {
        max(0, Int(seconds * SpokenLanguageDetector.sampleRate))
    }

    /// Where to start Whisper's clip after a change of speaker: the quiet moment between the voices near
    /// `change.at` (see `LanguageSwitch.Settings.handoverBefore`), or the change itself when there's no audio there.
    static func handover(_ change: LanguageSwitch.Change, start: TimeInterval, samples: [Float]) -> Int {
        let settings = LanguageSwitch.Settings(), at = change.at - start
        return AudioMath.quietestMoment(
            in: samples, sampleRate: SpokenLanguageDetector.sampleRate,
            from: at - settings.handoverBefore, to: at + settings.handoverAfter
        ) ?? sampleIndex(at)
    }

    /// The words after a change of speaker (see `LanguageSwitch`): nil unless the language ID hears another
    /// seated language there. Its recognizer's words when it caught them, otherwise Whisper's; a confirmed
    /// change whose words neither caught still ends the first person's message at the change.
    static func afterChange(
        _ change: LanguageSwitch.Change, start: TimeInterval, samples: [Float], readings: [LanguageID: [TimedWord]],
        languages: [LanguageID], detectorLoad: Task<SpokenLanguageDetector?, Never>?
    ) async -> Hypothesis?? {
        let cut = sampleIndex(change.at - start)
        let head = Array(samples.prefix(cut)), tail = Array(samples.dropFirst(cut))
        let seconds = Double(tail.count) / SpokenLanguageDetector.sampleRate
        guard seconds >= LanguageSwitch.Settings().minimumSeconds,
              let before = await spokenVote(detectorLoad, samples: head, languages: languages),
              let after = await spokenVote(detectorLoad, samples: tail, languages: languages)
        else { return nil }
        let leaders = [before, after].map { SpokenLanguage.leader(of: $0) }.map {
            "\($0?.language.rawValue ?? "none") \(String(format: "%.2f", $0?.probability ?? 0))"
        }
        Diagnostics.speech.info("""
            \(change.before.language.rawValue) recognizer lost track \(change.at - start, format: .fixed(precision: 2))s in; \
            vote before: \(leaders[0]), after: \(leaders[1])
            """)
        guard let language = LanguageSwitch.confirmed(before: before, after: after, change: change) else { return nil }
        if let heard = LanguageSwitch.tail(readings[language] ?? [], after: change.at, language: language) {
            Diagnostics.speech.info("words after the change from the \(language.rawValue) recognizer")
            return .some(heard)
        }
        let quiet = Array(samples.dropFirst(handover(change, start: start, samples: samples)))
        var whispered = await whisperReading(
            detectorLoad, samples: quiet, language: language,
            speechSeconds: Double(quiet.count) / SpokenLanguageDetector.sampleRate
        )
        if whispered == nil, quiet.count != tail.count {
            whispered = await whisperReading(detectorLoad, samples: tail, language: language, speechSeconds: seconds)
        }
        return .some(whispered.map { Hypothesis(language: language, text: $0, confidence: nil) })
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
        let untagged = TranscriptText.withoutSoundTags(reading.text)
        let shape = """
            raw \(reading.text.count) chars\(TranscriptText.hasWords(untagged) ? "" : ", no words outside sound tags")\
            \(TranscriptText.loops(untagged) ? ", loops" : "")
            """
        Diagnostics.speech.info("""
            whisper fallback in \(language.rawValue): \(text == nil ? "rejected" : "\(text?.count ?? 0) chars"), \(shape), \
            no-speech \(reading.noSpeechProbability, format: .fixed(precision: 2)), \
            log-prob \(reading.averageLogProbability, format: .fixed(precision: 2))
            """)
        return text
    }
}
