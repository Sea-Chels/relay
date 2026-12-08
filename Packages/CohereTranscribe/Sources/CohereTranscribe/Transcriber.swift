import Foundation
import MLX
import MLXNN

/// Cohere Transcribe 2 Nano: whole clips in, text out. Greedy decoding, as mlx-audio does.
public final class Transcriber {
    public enum Mode: String, Sendable { case clean, verbatim }

    private let config: ModelConfig
    private let model: CohereModel
    private let tokenizer: Tokenizer
    private let frontend = AudioFrontend()

    /// Loads a converted checkpoint directory (config.json, tokenizer.json, model.safetensors).
    public init(directory: URL) throws {
        config = try ModelConfig.load(from: directory)
        tokenizer = try Tokenizer(directory: directory)
        model = CohereModel(config)
        var weights: [String: MLXArray] = [:]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "safetensors" }
        for file in files {
            // The word-timestamp heads aren't used here.
            weights.merge(try loadArrays(url: file).filter { $0.key.hasPrefix("model.") }) { $1 }
        }
        if let quantization = config.quantization {
            quantize(model: model) { path, _ in
                weights["\(path).scales"] != nil
                    ? (quantization.groupSize, quantization.bits, .affine) : nil
            }
        }
        try model.update(parameters: ModuleParameters.unflattened(weights), verify: [.all])
        model.train(false)
        eval(model)
    }

    /// `language` is an ISO code Cohere supports ("en", "ko", …), or nil to let it pick.
    public func transcribe(_ samples: [Float], language: String?, mode: Mode = .clean, maxTokens: Int = 1024) throws -> String {
        guard !samples.isEmpty else { return "" }
        let prompt = try [config.decoderStartTokenId] + [
            "<|startofcontext|>", "<|startoftranscript|>", "<|pnc|>", "<|\(mode.rawValue)|>", "<|\(language ?? "unklang")|>",
        ].map(tokenizer.specialID)
        var (features, length) = frontend.features(of: samples)
        // The model's working precision; its first convolution is never quantized.
        if let conv = model.model.encoder.subsampler.layers.first as? Conv2d {
            features = features.asType(conv.weight.dtype)
        }
        let (encoded, valid) = model.model.encoder(features, length: length)
        let decoder = model.model.decoder
        let memory = decoder.proj(encoded)
        let cache = decoder.layers.map { _ in KVCache() }
        var ids = MLXArray(prompt.map(Int32.init))[.newAxis]
        var tokens: [Int] = []
        let budget = min(maxTokens, (config.decoderConfig.maxPositionEmbeddings ?? 4096) - prompt.count)
        for _ in 0..<budget {
            let logits = decoder(ids, memory: memory, valid: valid, cache: cache)
            let next = argMax(logits[0..., -1], axis: -1)
            let token = next.item(Int.self)
            if token == config.eosTokenId { break }
            tokens.append(token)
            ids = next[.newAxis]
        }
        return tokenizer.decode(tokens)
    }

    /// Frees the GPU buffers MLX keeps for reuse; call after the last transcriber is released.
    public static func releaseCache() {
        Memory.clearCache()
    }
}
