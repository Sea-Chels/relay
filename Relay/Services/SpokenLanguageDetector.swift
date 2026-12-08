import CoreML
import Foundation
import RelayCore
import WhisperKit

/// Whisper's language-ID step, run on this phone: one encoder pass and one decoder step score how much
/// an utterance sounds like each seated language. It also transcribes the rare short word Apple's
/// recognizers drop. The model ships inside the app (`Scripts/fetch-models.sh` puts it there at build time),
/// so the phone never downloads it.
actor SpokenLanguageDetector {
    static let sampleRate: Double = 16_000
    /// Whisper hears at most one 30-second window.
    static let maximumSamples = Constants.defaultWindowSamples

    private let whisper: WhisperKit

    private init(whisper: WhisperKit) {
        self.whisper = whisper
    }

    // MARK: Load

    /// The model and its tokenizer, side by side in one folder; `project.yml` copies it into the app.
    private static var bundledFolder: URL? {
        Bundle.main.url(forResource: "WhisperTiny", withExtension: nil)
    }

    /// False only in a build made without running `Scripts/fetch-models.sh`.
    static func isBundled() -> Bool {
        bundledFolder != nil
    }

    // @concurrent: loading compiles Core ML models for the Neural Engine, seconds of work that must not
    // run on the caller's actor (the main actor, under approachable concurrency).
    @concurrent
    static func load() async throws -> SpokenLanguageDetector {
        let folder = try must(bundledFolder, "bundled language-detection model")
        // download: false and the tokenizer beside the model keep WhisperKit off the network entirely.
        let whisper = try await WhisperKit(WhisperKitConfig(
            modelFolder: folder.path, tokenizerFolder: folder,
            verbose: false, logLevel: .error, prewarm: false, load: true, download: false
        ))
        return SpokenLanguageDetector(whisper: whisper)
    }

    // MARK: Inference

    /// Probabilities over `languages` from the sound alone, or nil when Whisper can't score them all.
    func probabilities(of samples: [Float], among languages: [LanguageID]) async throws -> [LanguageID: Double]? {
        let tokenizer = try must(whisper.tokenizer, "Whisper tokenizer")
        var tokens: [LanguageID: Int] = [:]
        for language in Set(languages) {
            tokens[language] = tokenizer.convertTokenToId("<|\(language.info.whisperCode)|>")
        }
        guard tokens.count > 1 else { return nil }

        let encoded = try await encode(samples)
        let start = tokenizer.specialTokens.startOfTranscriptToken
        let inputs = try must(
            whisper.textDecoder.prepareDecoderInputs(withPrompt: [start]) as? DecodingInputs, "Whisper decoder inputs"
        )
        inputs.inputIds[0] = NSNumber(value: start)
        inputs.cacheLength[0] = 0
        let output = try await whisper.textDecoder.predictLogits(TextDecoderMLMultiArrayInputType(
            inputIds: inputs.inputIds, cacheLength: inputs.cacheLength,
            keyCache: inputs.keyCache, valueCache: inputs.valueCache,
            kvCacheUpdateMask: inputs.kvCacheUpdateMask, encoderOutputEmbeds: encoded,
            decoderKeyPaddingMask: inputs.decoderKeyPaddingMask
        )) as? TextDecoderMLMultiArrayOutputType
        let logits = try must(output?.logits, "Whisper language logits")
        let scores = tokens.mapValues { logits[[0, 0, NSNumber(value: $0)]].floatValue }
        return SpokenLanguage.probabilities(logits: scores, among: languages)
    }

    /// Whisper's transcript of a short clip in a known language.
    func transcribe(_ samples: [Float], as language: LanguageID) async throws -> WhisperReading? {
        // WhisperKit's own first-word bar (-1.5) isn't in the original Whisper; it made the decoder stop before
        // its first word on most short Korean clips it reads correctly without it. Over noise or quiet,
        // Whisper writes only sound tags, which `WhisperFallback.accept` turns away.
        let options = DecodingOptions(
            language: language.info.whisperCode, temperatureFallbackCount: 0,
            detectLanguage: false, skipSpecialTokens: true, withoutTimestamps: true, firstTokenLogProbThreshold: nil
        )
        let segments = try await whisper.transcribe(audioArray: samples, decodeOptions: options).flatMap(\.segments)
        guard !segments.isEmpty else { return nil }
        return WhisperReading(
            text: segments.map(\.text).joined(separator: " "),
            noSpeechProbability: Double(segments.map(\.noSpeechProb).max() ?? 1),
            averageLogProbability: Double(segments.map(\.avgLogprob).min() ?? -.infinity)
        )
    }

    private func encode(_ samples: [Float]) async throws -> MLMultiArray {
        let window = whisper.featureExtractor.windowSamples ?? Constants.defaultWindowSamples
        let audio = try must(whisper.audioProcessor.padOrTrim(fromArray: samples, startAt: 0, toLength: window), "Whisper audio window")
        let mel = try must(try await whisper.featureExtractor.logMelSpectrogram(fromAudio: audio), "Whisper mel spectrogram")
        return try must(try await whisper.audioEncoder.encodeFeatures(mel) as? MLMultiArray, "Whisper encoder output")
    }
}
