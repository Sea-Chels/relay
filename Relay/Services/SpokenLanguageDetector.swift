import CoreML
import Foundation
import RelayCore
import WhisperKit

/// Whisper's language-ID step, run on this phone: one encoder pass and one decoder step score how much
/// an utterance sounds like each seated language. It also transcribes the rare short word Apple's
/// recognizers drop. The model is fetched once from Hugging Face (no user data is sent) into Application
/// Support, excluded from backup; after that everything runs offline.
actor SpokenLanguageDetector {
    enum InstallError: Error {
        case modelFolderMissing, modelOutsideStorage
    }

    static let variant = "openai_whisper-tiny"
    static let sampleRate: Double = 16_000
    /// Whisper hears at most one 30-second window.
    static let maximumSamples = Constants.defaultWindowSamples

    private let whisper: WhisperKit

    private init(whisper: WhisperKit) {
        self.whisper = whisper
    }

    // MARK: Install

    static func isInstalled() -> Bool {
        (try? installedModelFolder()) != nil
    }

    /// Downloads the model, then loads it once so the tokenizer is fetched too; later loads need no network.
    // @concurrent: loading compiles Core ML models for the Neural Engine, seconds of work that must not
    // run on the caller's actor (the main actor, under approachable concurrency).
    @concurrent
    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let storage = try storageDirectory()
        let folder = try await WhisperKit.download(variant: variant, downloadBase: storage) { progress($0.fractionCompleted) }
        _ = try await WhisperKit(configuration(modelFolder: folder, storage: storage))
        try Data(relativePath(of: folder, in: storage).utf8).write(to: marker(in: storage), options: .atomic)
    }

    @concurrent
    static func load() async throws -> SpokenLanguageDetector {
        let storage = try storageDirectory()
        let whisper = try await WhisperKit(configuration(modelFolder: try installedModelFolder(), storage: storage))
        return SpokenLanguageDetector(whisper: whisper)
    }

    private static func configuration(modelFolder: URL, storage: URL) -> WhisperKitConfig {
        WhisperKitConfig(
            modelFolder: modelFolder.path, tokenizerFolder: storage,
            verbose: false, logLevel: .error, prewarm: false, load: true, download: false
        )
    }

    private static func storageDirectory() throws -> URL {
        var directory = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: "SpokenLanguageModel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        try directory.setResourceValues(excluded)
        return directory
    }

    /// Written only after a complete download; holds the model folder relative to storage, because the
    /// app container's absolute path changes between installs.
    private static func marker(in storage: URL) -> URL {
        storage.appending(path: "\(variant).installed")
    }

    private static func installedModelFolder() throws -> URL {
        let storage = try storageDirectory()
        let relative = try String(contentsOf: marker(in: storage), encoding: .utf8)
        let folder = storage.appending(path: relative, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { throw InstallError.modelFolderMissing }
        return folder
    }

    private static func relativePath(of folder: URL, in storage: URL) throws -> String {
        let base = storage.resolvingSymlinksInPath().path + "/"
        let path = folder.resolvingSymlinksInPath().path
        guard path.hasPrefix(base) else { throw InstallError.modelOutsideStorage }
        return String(path.dropFirst(base.count))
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
        let options = DecodingOptions(
            language: language.info.whisperCode, temperatureFallbackCount: 0,
            detectLanguage: false, skipSpecialTokens: true, withoutTimestamps: true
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
