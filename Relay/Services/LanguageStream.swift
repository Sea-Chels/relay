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
    /// Called with the current utterance's finalized + in-progress text as the person speaks.
    var onLiveText: ((String) -> Void)?
    /// Start of the utterance being spoken; live text only includes results from here on.
    var utteranceStart: TimeInterval = 0

    private struct Piece {
        let start: TimeInterval
        let text: AttributedString
    }

    private let analyzer: SpeechAnalyzer
    private var finals: [Piece] = []
    private var volatile: Piece?
    private var finalizedThrough: TimeInterval = 0
    private var results: Task<Void, Never>?

    /// After `finalize(through:)` returns, results may still be in flight on the stream; wait this long at most.
    private static let resultArrivalTimeout: Duration = .milliseconds(600)
    private static let resultArrivalPoll: Duration = .milliseconds(20)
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
            reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence]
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
        let deadline = ContinuousClock.now + Self.resultArrivalTimeout
        while finalizedThrough < end, ContinuousClock.now < deadline {
            try? await Task.sleep(for: Self.resultArrivalPoll)
        }
        let pieces = finals.filter { $0.start >= start && $0.start < end }
        finals.removeAll { $0.start < end }
        let text = pieces.reduce(into: AttributedString()) { $0 += $1.text }
        return Hypothesis(language: language, text: String(text.characters), confidence: Self.meanConfidence(of: text))
    }

    func stop() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        results?.cancel()
    }

    private func receive(_ result: SpeechTranscriber.Result) {
        finalizedThrough = max(finalizedThrough, result.resultsFinalizationTime.seconds)
        let piece = Piece(start: result.range.start.seconds, text: result.text)
        if result.isFinal {
            finals.append(piece)
            volatile = nil
        } else {
            volatile = piece
        }
        let current = finals.filter { $0.start >= utteranceStart }.map(\.text) + [volatile?.text].compactMap { $0 }
        onLiveText?(String(current.reduce(into: AttributedString()) { $0 += $1 }.characters))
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
