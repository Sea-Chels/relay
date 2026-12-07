import Foundation

/// One stretch of a single voice, as a diarizer reports it: `speaker` is that run's own cluster number.
public struct SpeakerSpan: Sendable, Equatable {
    public let speaker: Int
    public let start: TimeInterval
    public let end: TimeInterval

    public init(speaker: Int, start: TimeInterval, end: TimeInterval) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

/// Works out who said each message by diarizing recent messages' audio together: a diarizer tells voices
/// apart far better across a conversation than one message at a time.
public enum SpeakerAttribution {
    /// Silence between joined messages, so one message's last syllable never runs into the next.
    public static let gapSeconds: TimeInterval = 0.5

    /// The clips back to back with `gapSeconds` of silence between them, and where each clip sits.
    public static func join(_ clips: [[Float]], sampleRate: Double) -> (audio: [Float], spans: [ClosedRange<TimeInterval>]) {
        let gap = [Float](repeating: 0, count: Int(gapSeconds * sampleRate))
        var audio: [Float] = []
        var spans: [ClosedRange<TimeInterval>] = []
        for clip in clips {
            let start = Double(audio.count) / sampleRate
            audio += clip
            spans.append(start...(Double(audio.count) / sampleRate))
            audio += gap
        }
        return (audio, spans)
    }

    /// The voice that talked longest inside `span`; when two overlap, the message belongs to the main one.
    public static func mainSpeaker(in span: ClosedRange<TimeInterval>, segments: [SpeakerSpan]) -> Int? {
        var talking: [Int: TimeInterval] = [:]
        for segment in segments {
            let overlap = min(span.upperBound, segment.end) - max(span.lowerBound, segment.start)
            if overlap > 0 { talking[segment.speaker, default: 0] += overlap }
        }
        return talking.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Turns one run's cluster numbers into speaker numbers that stay put between runs. `clusters` lists
    /// messages oldest first. Each cluster takes the number most of its messages already carry (largest
    /// agreements first, each number used once); a cluster matching nothing is a new voice and takes
    /// `nextNumber`, which then advances, in order of the cluster's first message.
    public static func stableNumbers(
        clusters: [(message: UUID, cluster: Int)], previous: [UUID: Int], nextNumber: inout Int
    ) -> [UUID: Int] {
        var votes: [Int: [Int: Int]] = [:]
        for (message, cluster) in clusters {
            if let number = previous[message] { votes[cluster, default: [:]][number, default: 0] += 1 }
        }
        let pairs = votes
            .flatMap { cluster, numbers in numbers.map { (cluster: cluster, number: $0.key, count: $0.value) } }
            .sorted { ($0.count, -$0.cluster, -$0.number) > ($1.count, -$1.cluster, -$1.number) }
        var mapping: [Int: Int] = [:]
        var taken: Set<Int> = []
        for pair in pairs where mapping[pair.cluster] == nil && !taken.contains(pair.number) {
            mapping[pair.cluster] = pair.number
            taken.insert(pair.number)
        }
        var numbers: [UUID: Int] = [:]
        for (message, cluster) in clusters {
            if mapping[cluster] == nil {
                mapping[cluster] = nextNumber
                nextNumber += 1
            }
            numbers[message] = mapping[cluster]
        }
        return numbers
    }
}
