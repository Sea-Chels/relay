import os

/// Unified-logging channels. Never log transcript text: only timings, levels, lengths and scores.
enum Diagnostics {
    static let audio = Logger(subsystem: "com.seachels.relay", category: "audio")
    static let speech = Logger(subsystem: "com.seachels.relay", category: "speech")
    static let translation = Logger(subsystem: "com.seachels.relay", category: "translation")
    static let storage = Logger(subsystem: "com.seachels.relay", category: "storage")
    static let link = Logger(subsystem: "com.seachels.relay", category: "link")

    /// Whole milliseconds elapsed, for timing log lines.
    static func milliseconds(since start: ContinuousClock.Instant) -> Int64 {
        let elapsed = (ContinuousClock.now - start).components
        return elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
    }
}
