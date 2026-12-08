import Foundation
import MLX

/// Log-mel features as Cohere's processor makes them: 16 kHz, dither, pre-emphasis, a 25 ms Hann window
/// every 10 ms, 128 Slaney mel bands, normalized per band. Matches mlx-audio's `CohereAudioFrontend`.
struct AudioFrontend {
    static let sampleRate = 16_000
    static let fftSize = 512
    static let windowLength = 400
    static let hop = 160
    static let melBands = 128
    static let preemphasis: Float = 0.97
    static let dither: Float = 1e-5
    static let logGuard: Float = 0x1p-24
    static let normalizeGuard: Float = 1e-5

    private let window: MLXArray
    private let filterbank: MLXArray

    init() {
        // A symmetric 400-point Hann window, centered in the 512-point FFT frame.
        let pad = (Self.fftSize - Self.windowLength) / 2
        var window = [Float](repeating: 0, count: Self.fftSize)
        for n in 0..<Self.windowLength {
            window[pad + n] = Float(0.5 * (1 - cos(2 * Double.pi * Double(n) / Double(Self.windowLength - 1))))
        }
        self.window = MLXArray(window)
        filterbank = MLXArray(Self.slaneyFilterbank(), [Self.melBands, Self.fftSize / 2 + 1])
    }

    /// Features shaped [1, frames, 128], and how many frames hold audio.
    func features(of samples: [Float]) -> (features: MLXArray, length: Int) {
        let count = samples.count
        var signal = (MLXArray(samples) + Self.dither * MLXRandom.normal([count], key: MLXRandom.key(UInt64(count))))
            .asArray(Float.self)
        for i in stride(from: count - 1, to: 0, by: -1) {
            signal[i] -= Self.preemphasis * signal[i - 1]
        }
        // Centered frames with constant (zero) padding.
        let half = Self.fftSize / 2
        let padded = [Float](repeating: 0, count: half) + signal + [Float](repeating: 0, count: half)
        let frameCount = 1 + (padded.count - Self.fftSize) / Self.hop
        var frames = [Float](repeating: 0, count: frameCount * Self.fftSize)
        for f in 0..<frameCount {
            let start = f * Self.hop
            frames.replaceSubrange(f * Self.fftSize..<(f + 1) * Self.fftSize, with: padded[start..<start + Self.fftSize])
        }
        let spectrum = rfft(MLXArray(frames, [frameCount, Self.fftSize]) * window, axis: -1)
        let power = square(abs(spectrum)).asType(.float32)
        var mel = log(matmul(filterbank, power.transposed()) + Self.logGuard)

        let length = min(count / Self.hop, frameCount)
        if length > 0 {
            let valid = mel[0..., ..<length]
            let mean = valid.mean(axis: 1, keepDims: true)
            let variance = length > 1
                ? square(valid - mean).sum(axis: 1, keepDims: true) / Float(length - 1)
                : zeros(like: mean)
            mel = (mel - mean) / (sqrt(variance) + Self.normalizeGuard)
        }
        if length < frameCount {
            mel = which(MLXArray(0..<frameCount)[.newAxis] .< length, mel, MLXArray(Float(0)))
        }
        return (mel.transposed().expandedDimensions(axis: 0), length)
    }

    /// librosa's Slaney-scale, Slaney-normalized mel filterbank, [bands × bins], row-major.
    static func slaneyFilterbank() -> [Float] {
        func hzToMel(_ hz: Double) -> Double {
            let linearStep = 200.0 / 3, logStart = 1000.0
            return hz >= logStart
                ? logStart / linearStep + Foundation.log(hz / logStart) / (Foundation.log(6.4) / 27)
                : hz / linearStep
        }
        func melToHz(_ mel: Double) -> Double {
            let linearStep = 200.0 / 3, logStart = 1000.0, logStartMel = logStart / linearStep
            return mel >= logStartMel
                ? logStart * exp(Foundation.log(6.4) / 27 * (mel - logStartMel))
                : mel * linearStep
        }
        let bins = fftSize / 2 + 1
        let frequencies = (0..<bins).map { Double(sampleRate / 2) * Double($0) / Double(bins - 1) }
        let top = hzToMel(Double(sampleRate) / 2)
        let points = (0..<(melBands + 2)).map { melToHz(top * Double($0) / Double(melBands + 1)) }
        var bank = [Float](repeating: 0, count: melBands * bins)
        for band in 0..<melBands {
            let (left, center, right) = (points[band], points[band + 1], points[band + 2])
            let norm = 2 / (right - left)
            for bin in 0..<bins {
                let f = frequencies[bin]
                let rising = (f - left) / (center - left), falling = (right - f) / (right - center)
                bank[band * bins + bin] = Float(max(0, min(rising, falling)) * norm)
            }
        }
        return bank
    }
}
