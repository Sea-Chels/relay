@preconcurrency import AVFoundation
import RelayCore
@preconcurrency import Speech

enum TranscriptionError: Error {
    case unsupportedLanguage(LanguageID)
    case noAudioFormat
}

/// One utterance of on-device recognition, locked to a single language.
/// Prepared ahead of time so pressing "talk" only has to open the mic.
@MainActor
final class TranscriptionSession {
    let language: LanguageID
    let audioFormat: AVAudioFormat
    let input: AsyncStream<AnalyzerInput>.Continuation
    /// Called with finalized + in-progress text as the person speaks.
    var onLiveText: ((String) -> Void)?

    private let analyzer: SpeechAnalyzer
    private var results: Task<String, Error>?

    private init(
        language: LanguageID, audioFormat: AVAudioFormat,
        input: AsyncStream<AnalyzerInput>.Continuation, analyzer: SpeechAnalyzer
    ) {
        self.language = language
        self.audioFormat = audioFormat
        self.input = input
        self.analyzer = analyzer
    }

    static func prepare(_ language: LanguageID) async throws -> TranscriptionSession {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.info.speechLocale) else {
            throw TranscriptionError.unsupportedLanguage(language)
        }
        let transcriber = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: []
        )
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionError.noAudioFormat
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)

        let session = TranscriptionSession(language: language, audioFormat: format, input: continuation, analyzer: analyzer)
        session.results = Task { [weak session] in
            var finalized = ""
            for try await result in transcriber.results {
                let piece = String(result.text.characters)
                if result.isFinal {
                    finalized += piece
                    session?.onLiveText?(finalized)
                } else {
                    session?.onLiveText?(finalized + piece)
                }
            }
            return finalized
        }
        return session
    }

    /// Ends input and waits for the final transcript.
    func finish() async throws -> String {
        input.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await must(results, "transcription results task").value
    }

    func cancel() async {
        input.finish()
        results?.cancel()
        await analyzer.cancelAndFinishNow()
    }
}
