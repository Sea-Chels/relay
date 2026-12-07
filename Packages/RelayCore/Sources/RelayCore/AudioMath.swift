public enum AudioMath {
    /// Frames needed to hold `inputFrames` after resampling; 0 when any input is unusable.
    public static func convertedFrameCapacity(inputFrames: UInt32, inputRate: Double, outputRate: Double) -> UInt32 {
        guard inputFrames > 0, inputRate > 0, outputRate > 0 else { return 0 }
        return UInt32((Double(inputFrames) * outputRate / inputRate).rounded(.up))
    }
}
