import Foundation

/// Decides the timestamp for each buffer sent to a recognizer. Recognizers reject any buffer that
/// starts before the previous one ended, and resampling makes converted buffers a hair longer than
/// the mic buffers they came from, so times are tracked in the recognizer's own audio, not the mic's.
public struct RecognizerTimeline: Sendable {
    /// Gaps shorter than this are rounding, not skipped silence.
    public static let gapTolerance: TimeInterval = 0.005

    /// Margin for CMTime rounding when asking a recognizer to finalize through the end of its audio.
    public static let finalizeMargin: TimeInterval = 0.001

    /// Where the next buffer starts if it simply follows the last one.
    public private(set) var nextStart: TimeInterval = 0

    /// The latest time a recognizer can be asked to finalize through right now. Asking for a later time
    /// makes it wait for audio that may not come until the next utterance.
    public var finalizableThrough: TimeInterval {
        max(0, nextStart - Self.finalizeMargin)
    }

    public init() {}

    /// Records a buffer and returns the explicit start time to send with it, or nil when it continues
    /// the previous buffer. An explicit time is only used after a real gap, so it never overlaps.
    public mutating func place(intendedStart: TimeInterval, duration: TimeInterval) -> TimeInterval? {
        let explicit = intendedStart > nextStart + Self.gapTolerance ? intendedStart : nil
        nextStart = (explicit ?? nextStart) + max(0, duration)
        return explicit
    }
}
