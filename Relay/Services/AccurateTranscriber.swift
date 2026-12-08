import CohereTranscribe
import Foundation
import RelayCore

/// Cohere Transcribe 2 Nano, run on this phone with MLX: the "Higher accuracy" speech setting. It reads
/// a whole sentence once it has ended. The model ships inside the app (`Scripts/fetch-cohere.sh` puts it
/// there at build time), so the phone never downloads it; about 350 MB of memory while loaded.
actor AccurateTranscriber {
    private let transcriber: Transcriber

    private init(folder: URL) throws {
        transcriber = try Transcriber(directory: folder)
    }

    private static var bundledFolder: URL? {
        guard let folder = Bundle.main.url(forResource: "CohereNano", withExtension: nil),
              FileManager.default.fileExists(atPath: folder.appending(path: "model.safetensors").path())
        else { return nil }
        return folder
    }

    /// False in a build made without `Scripts/fetch-cohere.sh`, and in the simulator, whose GPU MLX can't use.
    static func isBundled() -> Bool {
        #if targetEnvironment(simulator)
        false
        #else
        bundledFolder != nil
        #endif
    }

    // @concurrent: loading reads 350 MB of weights, which must not happen on the main actor.
    @concurrent
    static func load() async throws -> AccurateTranscriber {
        try AccurateTranscriber(folder: try must(bundledFolder, "bundled higher-accuracy speech model"))
    }

    /// `samples` are 16 kHz mono. `language` nil lets the model pick.
    func transcribe(_ samples: [Float], language: LanguageID?) throws -> String {
        try transcriber.transcribe(samples, language: language?.cohereCode, maxTokens: Self.tokenBudget(samples: samples.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Far more tokens than anyone can say in the clip (Korean runs about 12 a second), so a model stuck
    /// repeating itself stops early instead of decoding for seconds.
    private static func tokenBudget(samples: Int) -> Int {
        32 + samples / 16_000 * 25
    }

    /// Hands back the GPU memory MLX keeps cached for reuse, once the model is no longer needed.
    nonisolated static func releaseCache() {
        Transcriber.releaseCache()
    }
}
