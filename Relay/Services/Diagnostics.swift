import os

/// Unified-logging channels. Never log transcript text: only timings, levels, lengths and scores.
enum Diagnostics {
    static let audio = Logger(subsystem: "com.seachels.relay", category: "audio")
    static let speech = Logger(subsystem: "com.seachels.relay", category: "speech")
    static let storage = Logger(subsystem: "com.seachels.relay", category: "storage")
}
