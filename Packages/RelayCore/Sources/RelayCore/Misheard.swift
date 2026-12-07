/// When a message gets a "may be misheard" marker, from the recognizer's mean per-word confidence.
///
/// Calibrated on 260 clips with known text, clean and with noise mixed in (English and Korean; see
/// docs/benchmarks/misheard-messages.md). Counting a message as misheard at over 15% word (English) or
/// character (Korean) errors, a mean below 0.85 flagged 58 clips: 51 misheard (88%), 64% of all the
/// misheard ones, and no clean clip that was heard right. The lowest single word's confidence predicted
/// worse, and adding it barely helped.
public enum Misheard {
    public static let cutoff = 0.85

    /// False when there's no confidence: the language detector's fallback reports none, and a corrected
    /// message is exactly what its speaker meant.
    public static func isLikely(confidence: Double?) -> Bool {
        guard let confidence else { return false }
        return confidence < cutoff
    }
}
