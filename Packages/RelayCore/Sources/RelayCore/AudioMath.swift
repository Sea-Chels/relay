import Foundation

public enum AudioMath {
    /// Frames needed to hold `inputFrames` after resampling; 0 when any input is unusable.
    public static func convertedFrameCapacity(inputFrames: UInt32, inputRate: Double, outputRate: Double) -> UInt32 {
        guard inputFrames > 0, inputRate > 0, outputRate > 0 else { return 0 }
        return UInt32((Double(inputFrames) * outputRate / inputRate).rounded(.up))
    }

    /// Floor for silent or empty input, so the result is always finite.
    public static let silenceDecibels: Float = -120

    /// Root-mean-square level of float samples in dBFS (0 = full scale).
    public static func rmsDecibels<Samples: Collection<Float>>(of samples: Samples) -> Float {
        guard !samples.isEmpty else { return silenceDecibels }
        let meanSquare = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        guard meanSquare > 0 else { return silenceDecibels }
        return max(silenceDecibels, 10 * log10(meanSquare))
    }

    /// The sample at the middle of the quietest 50 ms between `from` and `to` (seconds into `samples`): where one
    /// voice most likely handed over to the next. Nil when the stretch is shorter than one frame.
    public static func quietestMoment(
        in samples: [Float], sampleRate: Double, from: TimeInterval, to: TimeInterval
    ) -> Int? {
        let frame = max(1, Int(0.05 * sampleRate)), hop = max(1, Int(0.01 * sampleRate))
        let first = max(0, Int(from * sampleRate)), last = min(samples.count - frame, Int(to * sampleRate))
        guard first <= last else { return nil }
        let start = stride(from: first, through: last, by: hop).min {
            rmsDecibels(of: samples[$0..<($0 + frame)]) < rmsDecibels(of: samples[$1..<($1 + frame)])
        }
        return start.map { $0 + frame / 2 }
    }

    /// How loud the talking in a message was, in dBFS: the 90th percentile of 30 ms frame levels. Unlike
    /// the overall RMS it ignores the silence padding a message carries, so two phones' readings of the
    /// same speech compare by distance from the speaker alone.
    public static func speechLevel(of samples: [Float], sampleRate: Double) -> Float {
        let frame = max(1, Int(0.03 * sampleRate))
        guard samples.count >= frame else { return rmsDecibels(of: samples) }
        let levels = stride(from: 0, through: samples.count - frame, by: frame)
            .map { rmsDecibels(of: samples[$0..<($0 + frame)]) }
            .sorted()
        return levels[min(levels.count - 1, Int(Double(levels.count) * 0.9))]
    }
}
