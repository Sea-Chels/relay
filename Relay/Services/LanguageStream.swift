@preconcurrency import AVFoundation
import CoreMedia
import RelayCore
@preconcurrency import Speech

enum TranscriptionError: Error {
    case unsupportedLanguage(LanguageID)
    case noAudioFormat
}

/// One long-lived on-device recognizer for one language, alive for a whole listening session.
/// Audio arrives with timestamps; each utterance is read back by finalizing through its end time.
/// iOS caps how many recognizers an app may hold, so there is exactly one of these per seated language.
@MainActor
final class LanguageStream {
    let language: LanguageID
    let audioFormat: AVAudioFormat
    let input: AsyncStream<AnalyzerInput>.Continuation

    private struct Piece {
        let start: TimeInterval
        let text: AttributedString
    }

    private let analyzer: SpeechAnalyzer
    private var finals: [Piece] = []
    private var finalizedThrough: TimeInterval = 0
    private var lastResultAt = ContinuousClock.now
    private var results: Task<Void, Never>?

    /// After `finalize(through:)` returns, results may still be in flight on the stream. The wait ends as soon
    /// as the recognizer reports it has finalized through the utterance's end. A recognizer that heard nothing
    /// in its language never reports that, so the wait also ends once results stop arriving for `resultQuietPeriod`.
    /// The timeout is only a safety net.
    private static let resultArrivalTimeout: Duration = .seconds(2)
    private static let resultQuietPeriod: Duration = .milliseconds(250)
    private static let resultArrivalPoll: Duration = .milliseconds(10)
    nonisolated static let timescale: CMTimeScale = 48_000

    private init(
        language: LanguageID, audioFormat: AVAudioFormat,
        input: AsyncStream<AnalyzerInput>.Continuation, analyzer: SpeechAnalyzer
    ) {
        self.language = language
        self.audioFormat = audioFormat
        self.input = input
        self.analyzer = analyzer
    }

    static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [],
            reportingOptions: [], attributeOptions: [.transcriptionConfidence]
        )
    }

    static func start(_ language: LanguageID) async throws -> LanguageStream {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.info.speechLocale) else {
            throw TranscriptionError.unsupportedLanguage(language)
        }
        let transcriber = transcriber(for: locale)
        let analyzer = SpeechAnalyzer(
            modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionError.noAudioFormat
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)

        let languageStream = LanguageStream(language: language, audioFormat: format, input: continuation, analyzer: analyzer)
        languageStream.results = Task { [weak languageStream] in
            do {
                for try await result in transcriber.results {
                    languageStream?.receive(result)
                }
            } catch {
                // The stream ends with an error when the analyzer is cancelled; nothing to recover.
            }
        }
        return languageStream
    }

    /// Finalizes everything up to `end` and returns this language's reading of the utterance that began at `start`.
    func reading(from start: TimeInterval, through end: TimeInterval) async throws -> Hypothesis {
        try await analyzer.finalize(through: CMTime(seconds: end, preferredTimescale: Self.timescale))
        let finalized = ContinuousClock.now
        let deadline = finalized + Self.resultArrivalTimeout
        while finalizedThrough < end, ContinuousClock.now < deadline,
              ContinuousClock.now - max(finalized, lastResultAt) < Self.resultQuietPeriod {
            try? await Task.sleep(for: Self.resultArrivalPoll)
        }
        // Every unread piece up to `end` belongs here, including one that began before `start`: that only
        // happens when it arrived after the previous reading gave up waiting, and dropping it would lose words.
        let pieces = finals.filter { $0.start < end }
        let late = pieces.filter { $0.start < start }.count
        let timedOut = ContinuousClock.now >= deadline
        Diagnostics.speech.info("""
            \(self.language.rawValue) reading \(start, format: .fixed(precision: 2))s-\(end, format: .fixed(precision: 2))s: \
            \(pieces.count) pieces (\(late) late), finalized-through \(self.finalizedThrough, format: .fixed(precision: 2))s\
            \(timedOut ? " — TIMED OUT" : "")
            """)
        finals.removeAll { $0.start < end }
        let text = pieces.reduce(into: AttributedString()) { $0 += $1.text }
        return Hypothesis(
            language: language, text: TranscriptText.tidy(String(text.characters)), confidence: Self.meanConfidence(of: text)
        )
    }

    func stop() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        results?.cancel()
    }

    private func receive(_ result: SpeechTranscriber.Result) {
        Diagnostics.speech.debug("""
            \(self.language.rawValue) \(result.isFinal ? "final" : "partial") \
            range \(result.range.start.seconds, format: .fixed(precision: 2))s+\(result.range.duration.seconds, format: .fixed(precision: 2))s \
            finalized-through \(result.resultsFinalizationTime.seconds, format: .fixed(precision: 2))s \
            chars \(result.text.characters.count)
            """)
        lastResultAt = .now
        finalizedThrough = max(finalizedThrough, result.resultsFinalizationTime.seconds)
        if result.isFinal {
            finals.append(Piece(start: result.range.start.seconds, text: result.text))
        }
    }

    /// Character-weighted mean of the per-run confidence the recognizer attaches to its text.
    private static func meanConfidence(of text: AttributedString) -> Double? {
        var weighted = 0.0
        var characters = 0
        for run in text.runs {
            guard let confidence = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else { continue }
            let count = text[run.range].characters.count
            weighted += confidence * Double(count)
            characters += count
        }
        return characters > 0 ? weighted / Double(characters) : nil
    }
}
