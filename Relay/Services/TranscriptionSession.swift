@preconcurrency import AVFoundation
import RelayCore
@preconcurrency import Speech

enum TranscriptionError: Error {
    case unsupportedLanguage(LanguageID)
    case noAudioFormat
}

/// One utterance of on-device recognition, locked to a single language.
/// Prepared ahead of time so speech can be routed to it the moment it starts.
@MainActor
final class TranscriptionSession {
    let id = UUID()
    let language: LanguageID
    let audioFormat: AVAudioFormat
    let input: AsyncStream<AnalyzerInput>.Continuation
    /// Called with finalized + in-progress text as the person speaks.
    var onLiveText: ((String) -> Void)?

    private let analyzer: SpeechAnalyzer
    private var results: Task<Hypothesis, Error>?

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

    static func prepare(_ language: LanguageID) async throws -> TranscriptionSession {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.info.speechLocale) else {
            throw TranscriptionError.unsupportedLanguage(language)
        }
        let transcriber = transcriber(for: locale)
        // Keeping the model loaded for the app's lifetime makes each new utterance start instantly.
        let analyzer = SpeechAnalyzer(
            modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionError.noAudioFormat
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)

        let session = TranscriptionSession(language: language, audioFormat: format, input: continuation, analyzer: analyzer)
        session.results = Task { [weak session] in
            var finalized = AttributedString()
            for try await result in transcriber.results {
                if result.isFinal {
                    finalized += result.text
                    session?.onLiveText?(String(finalized.characters))
                } else {
                    session?.onLiveText?(String((finalized + result.text).characters))
                }
            }
            return Hypothesis(
                language: language, text: String(finalized.characters), confidence: meanConfidence(of: finalized)
            )
        }
        return session
    }

    /// Ends input and waits for the final reading.
    func finish() async throws -> Hypothesis {
        input.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await must(results, "transcription results task").value
    }

    func cancel() async {
        input.finish()
        results?.cancel()
        await analyzer.cancelAndFinishNow()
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
