@preconcurrency import AVFoundation
import CoreMedia
import RelayCore
@preconcurrency import Speech
import Synchronization

/// Runs voice-activity detection on the audio thread and forwards only speech (plus a short pre-roll,
/// so the first syllable isn't clipped) to every recognizer, stamped with its position in the mic stream.
/// Silence never reaches the recognizers, so they sit idle between utterances.
final class UtteranceRouter: Sendable {
    /// Where one recognizer receives audio, converted to the format it asked for.
    struct Sink: Sendable {
        let converter: BufferConverter
        let input: AsyncStream<AnalyzerInput>.Continuation
    }

    /// Times are seconds since listening began, on the same clock as the timestamps sent to recognizers.
    enum Event: Sendable {
        case speechStarted(at: TimeInterval)
        case speechEnded(start: TimeInterval, end: TimeInterval)
    }

    fileprivate struct State {
        var detector = VoiceActivityDetector()
        var sinks: [Sink] = []
        var preroll = BufferQueue(limit: UtteranceRouter.prerollSeconds)
        /// Seconds of mic audio seen so far; the timestamp of the next buffer.
        var clock: TimeInterval = 0
        var utteranceStart: TimeInterval = 0
    }

    static let prerollSeconds: TimeInterval = 0.5

    let events: AsyncStream<Event>
    private let emit: AsyncStream<Event>.Continuation
    private let state: Mutex<State>

    init(sinks: [Sink]) {
        (events, emit) = AsyncStream<Event>.makeStream()
        state = Mutex(State(sinks: sinks))
    }

    /// Called from the audio tap for every mic buffer.
    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard buffer.format.sampleRate > 0 else { return }
        let level = Self.level(of: buffer)
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        let event: Event? = state.withLock { state in
            let time = state.clock
            state.clock += duration
            switch state.detector.process(level: level, duration: duration) {
            case .started:
                // Audio between utterances is skipped, so resampler history from the last one doesn't apply.
                state.sinks.forEach { $0.converter.reset() }
                let preroll = state.preroll.drain()
                state.utteranceStart = preroll.first?.time ?? time
                preroll.forEach { state.deliver($0.buffer, at: $0.time) }
                state.deliver(buffer, at: time)
                return .speechStarted(at: state.utteranceStart)
            case .ended:
                state.deliver(buffer, at: time)
                return .speechEnded(start: state.utteranceStart, end: state.clock)
            case nil:
                if state.detector.isSpeaking {
                    state.deliver(buffer, at: time)
                } else {
                    state.preroll.append(buffer, at: time)
                }
                return nil
            }
        }
        if let event { emit.yield(event) }
    }

    func finish() {
        emit.finish()
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0] else { return AudioMath.silenceDecibels }
        return AudioMath.rmsDecibels(of: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}

private extension UtteranceRouter.State {
    func deliver(_ buffer: AVAudioPCMBuffer, at time: TimeInterval) {
        let start = CMTime(seconds: time, preferredTimescale: LanguageStream.timescale)
        for sink in sinks {
            if let converted = sink.converter.convert(buffer) {
                sink.input.yield(AnalyzerInput(buffer: converted, bufferStartTime: start))
            }
        }
    }
}

/// A bounded FIFO of copied, timestamped mic buffers; the oldest drop once it holds more than `limit` seconds.
private struct BufferQueue {
    let limit: TimeInterval
    private var entries: [(buffer: AVAudioPCMBuffer, time: TimeInterval)] = []

    init(limit: TimeInterval) {
        self.limit = limit
    }

    mutating func append(_ buffer: AVAudioPCMBuffer, at time: TimeInterval) {
        guard let copy = buffer.copy() as? AVAudioPCMBuffer, copy.format.sampleRate > 0 else { return }
        entries.append((copy, time))
        let end = time + Double(copy.frameLength) / copy.format.sampleRate
        entries.removeAll { end - $0.time > limit }
    }

    mutating func drain() -> [(buffer: AVAudioPCMBuffer, time: TimeInterval)] {
        defer { entries = [] }
        return entries
    }
}

/// Resamples mic buffers into a recognizer's format.
/// `@unchecked Sendable`: after creation it is only used inside the router's lock.
final class BufferConverter: @unchecked Sendable {
    private let target: AVAudioFormat
    private let converter: AVAudioConverter?

    init(from source: AVAudioFormat, to target: AVAudioFormat) throws {
        self.target = target
        if source == target {
            converter = nil
        } else {
            converter = try must(AVAudioConverter(from: source, to: target), "AVAudioConverter \(source) -> \(target)")
        }
    }

    func reset() {
        converter?.reset()
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let capacity = AudioMath.convertedFrameCapacity(
            inputFrames: buffer.frameLength, inputRate: buffer.format.sampleRate, outputRate: target.sampleRate
        )
        guard capacity > 0, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }

        // The SDK marks the input block @Sendable, but convert(to:error:withInputFrom:) calls it
        // synchronously on this thread before returning, so this flag is never shared.
        nonisolated(unsafe) var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        return status == .error ? nil : output
    }
}
