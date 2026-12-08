import Foundation

/// The parts of the checkpoint's `config.json` the model needs.
struct ModelConfig: Decodable {
    struct Layers: Decodable {
        let hiddenSize: Int
        let numHiddenLayers: Int
        let numAttentionHeads: Int
        let numKeyValueHeads: Int?
        let headDim: Int?
        let intermediateSize: Int
        let attentionBias: Bool
        let mlpBias: Bool
        let rmsNormEps: Float
        let ropeParameters: Rope
        // Encoder only.
        let convolutionBias: Bool?
        let convKernelSize: Int?
        let subsamplingFactor: Int?
        let subsamplingConvChannels: Int?
        let subsamplingConvKernelSize: Int?
        let subsamplingConvStride: Int?
        let numMelBins: Int?
        // Decoder only.
        let vocabSize: Int?
        let maxPositionEmbeddings: Int?
        let encoderHiddenSize: Int?

        var heads: Int { numAttentionHeads }
        var dimensionsPerHead: Int { headDim ?? hiddenSize / numAttentionHeads }
    }

    struct Rope: Decodable {
        let ropeTheta: Float
    }

    struct Quantization: Decodable {
        let groupSize: Int
        let bits: Int
    }

    let encoderConfig: Layers
    let decoderConfig: Layers
    let vocabSize: Int
    let eosTokenId: Int
    let decoderStartTokenId: Int
    let quantization: Quantization?

    static func load(from directory: URL) throws -> ModelConfig {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(ModelConfig.self, from: Data(contentsOf: directory.appending(path: "config.json")))
    }
}
