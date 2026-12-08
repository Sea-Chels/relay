import MLX
import MLXNN

// Ported from mlx-audio 0.6.10's `cohere_asr_v2`, Copyright © 2026 Neywa Labs Inc., itself adapted from
// Transformers' Cohere ASR v2; both Apache-2.0 (https://www.apache.org/licenses/LICENSE-2.0). Changed:
// translated to Swift. A Conformer encoder and a Transformer decoder; module keys match the converted
// checkpoint's weight names. AudioFrontend.swift ports the same package's audio front end.

final class FeedForward: Module, UnaryLayer {
    @ModuleInfo(key: "gate_proj") var gate: Linear
    @ModuleInfo(key: "up_proj") var up: Linear
    @ModuleInfo(key: "down_proj") var down: Linear

    init(_ c: ModelConfig.Layers) {
        _gate.wrappedValue = Linear(c.hiddenSize, c.intermediateSize, bias: c.mlpBias)
        _up.wrappedValue = Linear(c.hiddenSize, c.intermediateSize, bias: c.mlpBias)
        _down.wrappedValue = Linear(c.intermediateSize, c.hiddenSize, bias: c.mlpBias)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        down(silu(gate(x)) * up(x))
    }
}

/// The decoder's self-attention cache: keys and values so far, [batch, heads, tokens, dims].
final class KVCache {
    private(set) var keys: MLXArray?
    private(set) var values: MLXArray?
    var offset: Int { keys?.dim(2) ?? 0 }
    /// Cross-attention keys and values: the encoder's output only needs projecting once per clip.
    var cross: (MLXArray, MLXArray)?

    func append(_ k: MLXArray, _ v: MLXArray) -> (MLXArray, MLXArray) {
        keys = keys.map { concatenated([$0, k], axis: 2) } ?? k
        values = values.map { concatenated([$0, v], axis: 2) } ?? v
        return (keys!, values!)
    }
}

final class Attention: Module {
    let heads: Int
    let kvHeads: Int
    let headDim: Int
    let scale: Float
    let cross: Bool
    @ModuleInfo(key: "q_proj") var q: Linear
    @ModuleInfo(key: "k_proj") var k: Linear
    @ModuleInfo(key: "v_proj") var v: Linear
    @ModuleInfo(key: "o_proj") var o: Linear
    @ModuleInfo(key: "q_norm") var qNorm: RMSNorm
    @ModuleInfo(key: "k_norm") var kNorm: RMSNorm
    let rope: RoPE?

    init(_ c: ModelConfig.Layers, encoder: Bool = false, cross: Bool = false) {
        heads = c.heads
        headDim = c.dimensionsPerHead
        kvHeads = encoder || cross ? c.heads : c.numKeyValueHeads ?? c.heads
        scale = 1 / Float(headDim).squareRoot()
        self.cross = cross
        _q.wrappedValue = Linear(c.hiddenSize, heads * headDim, bias: c.attentionBias)
        _k.wrappedValue = Linear(c.hiddenSize, kvHeads * headDim, bias: c.attentionBias)
        _v.wrappedValue = Linear(c.hiddenSize, kvHeads * headDim, bias: c.attentionBias)
        _o.wrappedValue = Linear(heads * headDim, c.hiddenSize, bias: encoder || c.attentionBias)
        _qNorm.wrappedValue = RMSNorm(dimensions: headDim, eps: c.rmsNormEps)
        _kNorm.wrappedValue = RMSNorm(dimensions: headDim, eps: c.rmsNormEps)
        rope = cross ? nil : RoPE(dimensions: headDim, traditional: false, base: c.ropeParameters.ropeTheta)
    }

    func callAsFunction(
        _ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache? = nil, memory: MLXArray? = nil
    ) -> MLXArray {
        let (b, t) = (x.dim(0), x.dim(1))
        var queries = qNorm(q(x).reshaped(b, t, heads, headDim)).transposed(0, 2, 1, 3)
        var keys: MLXArray, values: MLXArray
        if cross, let cached = cache?.cross {
            (keys, values) = cached
        } else {
            let source = cross ? memory! : x
            keys = kNorm(k(source).reshaped(b, -1, kvHeads, headDim)).transposed(0, 2, 1, 3)
            values = v(source).reshaped(b, -1, kvHeads, headDim).transposed(0, 2, 1, 3)
            if cross { cache?.cross = (keys, values) }
        }
        if let rope {
            let offset = cache?.offset ?? 0
            queries = rope(queries, offset: offset)
            keys = rope(keys, offset: offset)
            if let cache { (keys, values) = cache.append(keys, values) }
        }
        let y = MLXFast.scaledDotProductAttention(queries: queries, keys: keys, values: values, scale: scale, mask: mask)
        return o(y.transposed(0, 2, 1, 3).reshaped(b, t, -1))
    }
}

final class ConformerConvolution: Module {
    @ModuleInfo(key: "pointwise_conv1") var pointwise1: Conv1d
    @ModuleInfo(key: "depthwise_conv") var depthwise: Conv1d
    @ModuleInfo var norm: BatchNorm
    @ModuleInfo(key: "pointwise_conv2") var pointwise2: Conv1d

    init(_ c: ModelConfig.Layers) {
        let d = c.hiddenSize, k = c.convKernelSize!, bias = c.convolutionBias ?? true
        _pointwise1.wrappedValue = Conv1d(inputChannels: d, outputChannels: 2 * d, kernelSize: 1, bias: bias)
        _depthwise.wrappedValue = Conv1d(inputChannels: d, outputChannels: d, kernelSize: k, padding: k / 2, groups: d, bias: bias)
        _norm.wrappedValue = BatchNorm(featureCount: d, eps: 1e-5)
        _pointwise2.wrappedValue = Conv1d(inputChannels: d, outputChannels: d, kernelSize: 1, bias: bias)
    }

    func callAsFunction(_ x: MLXArray, valid: MLXArray) -> MLXArray {
        let halves = split(pointwise1(x), parts: 2, axis: -1)
        let gated = halves[0] * sigmoid(halves[1]) * valid[0..., 0..., .newAxis].asType(x.dtype)
        return pointwise2(silu(norm(depthwise(gated))))
    }
}

/// Three stride-2 convolutions over (time, mel): 8× fewer frames.
final class Subsampler: Module {
    @ModuleInfo var layers: [Module]
    @ModuleInfo var linear: Linear

    init(_ c: ModelConfig.Layers) {
        let k = c.subsamplingConvKernelSize!, s = c.subsamplingConvStride!, d = c.subsamplingConvChannels!
        var layers: [Module] = [
            Conv2d(inputChannels: 1, outputChannels: d, kernelSize: .init(k), stride: .init(s), padding: .init(k / 2)), SiLU(),
        ]
        var count = 0
        var factor = c.subsamplingFactor!
        while factor > 1 { factor /= 2; count += 1 }
        for _ in 1..<count {
            layers += [
                Conv2d(inputChannels: d, outputChannels: d, kernelSize: .init(k), stride: .init(s), padding: .init(k / 2), groups: d),
                Conv2d(inputChannels: d, outputChannels: d, kernelSize: 1),
                SiLU(),
            ]
        }
        _layers.wrappedValue = layers
        var mels = c.numMelBins!
        for _ in 0..<count { mels = (mels - 1) / s + 1 }
        _linear.wrappedValue = Linear(d * mels, c.hiddenSize)
    }

    func callAsFunction(_ input: MLXArray, length: Int) -> (MLXArray, Int) {
        var length = length
        var x = (input * (MLXArray(0..<input.dim(1)) .< length)[.newAxis, 0..., .newAxis].asType(input.dtype))
            .expandedDimensions(axis: -1)
        for layer in layers {
            if let conv = layer as? Conv2d {
                x = conv(x)
                if conv.stride.0 != 1 { length = (length - 1) / conv.stride.0 + 1 }
                x = x * (MLXArray(0..<x.dim(1)) .< length)[.newAxis, 0..., .newAxis, .newAxis].asType(x.dtype)
            } else if let activation = layer as? SiLU {
                x = activation(x)
            }
        }
        // Channel-major within each time step, as PyTorch flattens it.
        x = x.transposed(0, 1, 3, 2).reshaped(x.dim(0), x.dim(1), -1)
        return (linear(x), length)
    }
}

final class EncoderLayer: Module {
    @ModuleInfo(key: "feed_forward1") var feedForward1: FeedForward
    @ModuleInfo(key: "feed_forward2") var feedForward2: FeedForward
    @ModuleInfo(key: "self_attn") var attention: Attention
    @ModuleInfo var conv: ConformerConvolution
    @ModuleInfo(key: "norm_feed_forward1") var normFeedForward1: RMSNorm
    @ModuleInfo(key: "norm_feed_forward2") var normFeedForward2: RMSNorm
    @ModuleInfo(key: "norm_self_att") var normAttention: RMSNorm
    @ModuleInfo(key: "norm_conv") var normConv: RMSNorm

    init(_ c: ModelConfig.Layers) {
        _feedForward1.wrappedValue = FeedForward(c)
        _feedForward2.wrappedValue = FeedForward(c)
        _attention.wrappedValue = Attention(c, encoder: true)
        _conv.wrappedValue = ConformerConvolution(c)
        _normFeedForward1.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
        _normFeedForward2.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
        _normAttention.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
        _normConv.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
    }

    func callAsFunction(_ input: MLXArray, valid: MLXArray) -> MLXArray {
        var x = input + 0.5 * feedForward1(normFeedForward1(input))
        x = x + attention(normAttention(x), mask: .array(valid[0..., .newAxis, .newAxis, 0...]))
        x = x + conv(normConv(x), valid: valid)
        return x + 0.5 * feedForward2(normFeedForward2(x))
    }
}

final class Encoder: Module {
    @ModuleInfo var subsampler: Subsampler
    @ModuleInfo var layers: [EncoderLayer]
    @ModuleInfo(key: "out_norm") var outNorm: RMSNorm

    init(_ c: ModelConfig.Layers) {
        _subsampler.wrappedValue = Subsampler(c)
        _layers.wrappedValue = (0..<c.numHiddenLayers).map { _ in EncoderLayer(c) }
        _outNorm.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
    }

    /// The encoded audio and which of its frames hold audio.
    func callAsFunction(_ features: MLXArray, length: Int) -> (MLXArray, MLXArray) {
        var (x, length) = subsampler(features, length: length)
        let valid = (MLXArray(0..<x.dim(1)) .< length)[.newAxis]
        for layer in layers {
            x = layer(x, valid: valid)
            eval(x)
        }
        return (outNorm(x), valid)
    }
}

final class DecoderLayer: Module {
    @ModuleInfo(key: "self_attn") var selfAttention: Attention
    @ModuleInfo(key: "encoder_attn") var crossAttention: Attention
    @ModuleInfo var mlp: FeedForward
    @ModuleInfo(key: "input_layernorm") var inputNorm: RMSNorm
    @ModuleInfo(key: "post_attention_layernorm") var crossNorm: RMSNorm
    @ModuleInfo(key: "final_layernorm") var finalNorm: RMSNorm

    init(_ c: ModelConfig.Layers) {
        _selfAttention.wrappedValue = Attention(c)
        _crossAttention.wrappedValue = Attention(c, cross: true)
        _mlp.wrappedValue = FeedForward(c)
        _inputNorm.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
        _crossNorm.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
        _finalNorm.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
    }

    func callAsFunction(
        _ input: MLXArray, memory: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, valid: MLXArray, cache: KVCache
    ) -> MLXArray {
        var x = input + selfAttention(inputNorm(input), mask: mask, cache: cache)
        x = x + crossAttention(crossNorm(x), mask: .array(valid[0..., .newAxis, .newAxis, 0...]), cache: cache, memory: memory)
        return x + mlp(finalNorm(x))
    }
}

final class Decoder: Module {
    @ModuleInfo(key: "embed_tokens") var embedTokens: Embedding
    @ModuleInfo var layers: [DecoderLayer]
    @ModuleInfo var norm: RMSNorm
    /// Encoder width to decoder width.
    @ModuleInfo var proj: Linear

    init(_ c: ModelConfig.Layers) {
        _embedTokens.wrappedValue = Embedding(embeddingCount: c.vocabSize!, dimensions: c.hiddenSize)
        _layers.wrappedValue = (0..<c.numHiddenLayers).map { _ in DecoderLayer(c) }
        _norm.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.rmsNormEps)
        _proj.wrappedValue = Linear(c.encoderHiddenSize!, c.hiddenSize, bias: false)
    }

    /// Next-token logits for each of `ids`, with the output tied to the token embedding.
    func callAsFunction(_ ids: MLXArray, memory: MLXArray, valid: MLXArray, cache: [KVCache]) -> MLXArray {
        var x = embedTokens(ids)
        let mask: MLXFast.ScaledDotProductAttentionMaskMode = ids.dim(1) > 1 ? .causal : .none
        for (layer, state) in zip(layers, cache) {
            x = layer(x, memory: memory, mask: mask, valid: valid, cache: state)
        }
        return embedTokens.asLinear(norm(x))
    }
}

final class Parts: Module {
    @ModuleInfo var encoder: Encoder
    @ModuleInfo var decoder: Decoder

    init(_ config: ModelConfig) {
        _encoder.wrappedValue = Encoder(config.encoderConfig)
        _decoder.wrappedValue = Decoder(config.decoderConfig)
    }
}

final class CohereModel: Module {
    @ModuleInfo var model: Parts

    init(_ config: ModelConfig) {
        _model.wrappedValue = Parts(config)
    }
}
