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
/// With words to listen for, in a language that uses it, Apple's dictation model hears the same audio
/// with the list and lends the listed words (see `WordList.merge`).
/// While a sentence is being spoken, `draft(from:)` shows what a second, faster recognizer has made of it
/// so far. Fast results come about five times a second instead of every four seconds, but are worse in
/// noise (Korean at 10 dB: 5.2% errors against 2.7%), so messages never use them. It shares the analyzer:
/// iOS refused a fourth one with two languages seated ("Maximum number of recognizers").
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
    private let words: [String]
    private let hasDictation: Bool
    private var finals: [Piece] = []
    private var finalizedThrough: TimeInterval = 0
    private var dictated: [Piece] = []
    private var dictatedThrough: TimeInterval = 0
    /// The fast reading: finished pieces, and its running guess at the words after them.
    private var drafted: [Piece] = []
    private var volatile: Piece?
    private var draftResults: Task<Void, Never>?
    /// Called when the draft may have changed.
    var onDraftChanged: (() -> Void)?
    private var lastResultAt = ContinuousClock.now
    private var results: Task<Void, Never>?
    private var dictationResults: Task<Void, Never>?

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
        input: AsyncStream<AnalyzerInput>.Continuation, analyzer: SpeechAnalyzer, words: [String], hasDictation: Bool
    ) {
        self.language = language
        self.audioFormat = audioFormat
        self.input = input
        self.analyzer = analyzer
        self.words = words
        self.hasDictation = hasDictation
    }

    static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [],
            reportingOptions: [], attributeOptions: [.transcriptionConfidence, .audioTimeRange]
        )
    }

    /// The dictation model for `words`, when the language uses one and it's installed. Its assets are
    /// fetched with the main recognizer's (see `ReadinessModel`); a phone without them goes without.
    private static func dictation(for language: LanguageID, words: [String]) async -> DictationTranscriber? {
        guard !words.isEmpty, language.info.wordListUsesDictation,
              let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.info.speechLocale),
              await DictationTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) })
        else { return nil }
        return dictationTranscriber(for: locale)
    }

    static func dictationTranscriber(for locale: Locale) -> DictationTranscriber {
        DictationTranscriber(
            locale: locale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [], attributeOptions: []
        )
    }

    static func start(_ language: LanguageID, words: [String]) async throws -> LanguageStream {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.info.speechLocale) else {
            throw TranscriptionError.unsupportedLanguage(language)
        }
        let transcriber = transcriber(for: locale)
        let drafter = SpeechTranscriber(
            locale: locale, transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.transcriptionConfidence]
        )
        let dictation = await dictation(for: language, words: words)
        let modules: [any SpeechModule] = [drafter, transcriber] + (dictation.map { [$0] } ?? [])
        let analyzer = SpeechAnalyzer(
            modules: modules, options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        if dictation != nil {
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try await analyzer.setContext(context)
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw TranscriptionError.noAudioFormat
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)

        let languageStream = LanguageStream(
            language: language, audioFormat: format, input: continuation, analyzer: analyzer,
            words: words, hasDictation: dictation != nil
        )
        languageStream.results = Task { [weak languageStream] in
            do {
                for try await result in transcriber.results {
                    languageStream?.receive(result)
                }
            } catch {
                // The stream ends with an error when the analyzer is cancelled; nothing to recover.
            }
        }
        languageStream.draftResults = Task { [weak languageStream] in
            do {
                for try await result in drafter.results {
                    languageStream?.receiveDraft(result)
                }
            } catch {
                // Ends with an error on cancel, as above.
            }
        }
        if let dictation {
            Diagnostics.speech.info("\(language.rawValue) listening for \(words.count) words with dictation")
            languageStream.dictationResults = Task { [weak languageStream] in
                do {
                    for try await result in dictation.results {
                        languageStream?.receiveDictation(result)
                    }
                } catch {
                    // Ends with an error on cancel, as above.
                }
            }
        }
        return languageStream
    }

    /// Finalizes everything up to `end` and returns this language's reading of the utterance that began at `start`,
    /// with its words timed (without dictation's corrections) so a change of speaker can be found.
    func reading(from start: TimeInterval, through end: TimeInterval) async throws -> (hypothesis: Hypothesis, words: [TimedWord]) {
        try await analyzer.finalize(through: CMTime(seconds: end, preferredTimescale: Self.timescale))
        let finalized = ContinuousClock.now
        let deadline = finalized + Self.resultArrivalTimeout
        while finalizedThrough < end || (hasDictation && dictatedThrough < end), ContinuousClock.now < deadline,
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
            \(timedOut ? " — TIMED OUT" : ""); \(Self.shapes(of: pieces), privacy: .public)
            """)
        finals.removeAll { $0.start < end }
        drafted.removeAll { $0.start < end }
        if let volatile, volatile.start < end { self.volatile = nil }
        let text = pieces.reduce(into: AttributedString()) { $0 += $1.text }
        var heard = String(text.characters)
        if hasDictation {
            let dictation = dictated.filter { $0.start < end }.reduce(into: "") { $0 += String($1.text.characters) }
            dictated.removeAll { $0.start < end }
            let merged = WordList.merge(heard: heard, dictated: dictation, words: words)
            heard = merged.text
            Diagnostics.speech.info("\(self.language.rawValue) took \(merged.replaced) listed words from dictation")
        }
        let hypothesis = Hypothesis(
            language: language, text: TranscriptText.tidy(heard), confidence: Self.meanConfidence(of: text)
        )
        return (hypothesis, Self.words(in: text))
    }

    /// Untimed text between words (spaces, punctuation) stays with the word before it.
    private static func words(in text: AttributedString) -> [TimedWord] {
        var words: [TimedWord] = []
        var untimed = ""
        for run in text.runs {
            let piece = String(text[run.range].characters)
            guard let range = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else {
                if let last = words.popLast() {
                    words.append(TimedWord(start: last.start, end: last.end, text: last.text + piece, confidence: last.confidence))
                } else {
                    untimed += piece
                }
                continue
            }
            words.append(TimedWord(
                start: range.start.seconds, end: range.end.seconds, text: untimed + piece,
                confidence: run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self]
            ))
            untimed = ""
        }
        return words
    }

    /// For logs: when each piece starts, how much audio it spans and how many characters it holds. Never the words.
    private static func shapes(of pieces: [Piece]) -> String {
        pieces.map { piece in
            let span = piece.text.runs.compactMap { $0[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] }
            let end = span.last.map { $0.end.seconds } ?? piece.start
            return String(format: "%.1f-%.1f/%d", piece.start, end, piece.text.characters.count)
        }.joined(separator: " ")
    }

    func stop() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        results?.cancel()
        draftResults?.cancel()
        dictationResults?.cancel()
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

    private func receiveDraft(_ result: SpeechTranscriber.Result) {
        let piece = Piece(start: result.range.start.seconds, text: result.text)
        if result.isFinal {
            drafted.append(piece)
            if let volatile, volatile.start < result.range.end.seconds { self.volatile = nil }
        } else {
            volatile = piece
        }
        onDraftChanged?()
    }

    /// What has been heard of the utterance that began at `start`, finished pieces and the running guess.
    /// Its confidence is the recognizer's own, which runs lower on guesses than on finished text.
    func draft(from start: TimeInterval) -> Hypothesis {
        let pieces = drafted.filter { $0.start >= start } + (volatile.map { $0.start >= start ? [$0] : [] } ?? [])
        let text = pieces.reduce(into: AttributedString()) { $0 += $1.text }
        return Hypothesis(
            language: language, text: TranscriptText.tidy(String(text.characters)), confidence: Self.meanConfidence(of: text)
        )
    }

    private func receiveDictation(_ result: DictationTranscriber.Result) {
        lastResultAt = .now
        dictatedThrough = max(dictatedThrough, result.resultsFinalizationTime.seconds)
        if result.isFinal {
            dictated.append(Piece(start: result.range.start.seconds, text: result.text))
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
