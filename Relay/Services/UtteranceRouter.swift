@preconcurrency import AVFoundation
import CoreMedia
import RelayCore
@preconcurrency import Speech
import Synchronization

/// Runs voice-activity detection (or follows the held mic orb; see `SpeechGate`) on the audio thread and forwards only speech (plus a short pre-roll,
/// so the first syllable isn't clipped) to every recognizer, placed on its timeline by `RecognizerTimeline`.
/// Silence never reaches the recognizers, so they sit idle between utterances.
final class UtteranceRouter: Sendable {
    /// Where one recognizer receives audio, converted to the format it asked for.
    struct Sink: Sendable {
        let converter: BufferConverter
        let input: AsyncStream<AnalyzerInput>.Continuation
        var timeline = RecognizerTimeline()
    }

    /// Times are seconds since listening began, on the same clock as the timestamps sent to recognizers.
    enum Event: Sendable {
        /// `start` is where the utterance's audio begins, pre-roll included: recognizers' results for it
        /// start there or later.
        case speechStarted(start: TimeInterval)
        /// `speechSeconds` is talking time only: from detected `onset` to where the closing quiet began.
        /// `finalizeThrough` holds, per sink in order, the latest time that recognizer has audio for.
        /// `samples` is the utterance as 16 kHz mono audio. `continues` is true when it was cut while the
        /// talking went on, so the next one carries on the same sentence (see `Continuation`).
        case speechEnded(
            start: TimeInterval, onset: TimeInterval, speechSeconds: TimeInterval,
            finalizeThrough: [TimeInterval], samples: [Float], continues: Bool
        )
    }

    fileprivate struct State {
        var gate = SpeechGate()
        var sinks: [Sink] = []
        var recorder: UtteranceRecorder
        var preroll = BufferQueue(limit: UtteranceRouter.prerollSeconds)
        /// Seconds of mic audio seen so far; the timestamp of the next buffer.
        var clock: TimeInterval = 0
        var utteranceStart: TimeInterval = 0
        var speechOnset: TimeInterval = 0
        /// Loudest level since the last once-a-second diagnostics line.
        var peakLevel = AudioMath.silenceDecibels
        var nextMeterLog: TimeInterval = 1
    }

    /// Audio kept from before speech was detected, so a soft first word isn't clipped.
    static let prerollSeconds: TimeInterval = 0.8

    let events: AsyncStream<Event>
    private let emit: AsyncStream<Event>.Continuation
    private let state: Mutex<State>
    /// While set, mic audio is skipped: Relay is speaking, and its own voice mustn't be transcribed.
    private let deafened = Atomic<Bool>(false)

    init(sinks: [Sink], recorder: UtteranceRecorder) {
        (events, emit) = AsyncStream<Event>.makeStream()
        state = Mutex(State(sinks: sinks, recorder: recorder))
    }

    func setDeafened(_ deafened: Bool) {
        self.deafened.store(deafened, ordering: .relaxed)
    }

    /// Holding starts a message with the next audio (or keeps the one being heard going); letting go ends it.
    func setHeld(_ held: Bool) {
        let event: Event? = state.withLock { state in
            if held {
                state.gate.hold()
                return nil
            }
            return state.gate.release() == .ended ? state.cutOff(by: "letting go") : nil
        }
        if let event { emit.yield(event) }
    }

    /// Called from the audio tap for every mic buffer.
    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard buffer.format.sampleRate > 0 else { return }
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        if deafened.load(ordering: .relaxed) {
            skip(duration)
            return
        }
        let level = Self.level(of: buffer)
        let event: Event? = state.withLock { state in
            let time = state.clock
            state.clock += duration
            state.peakLevel = max(state.peakLevel, level)
            if state.clock >= state.nextMeterLog {
                let (peak, floor, speaking) = (state.peakLevel, state.gate.detector.noiseFloor, state.gate.isSpeaking)
                Diagnostics.audio.debug("""
                    level peak \(peak, format: .fixed(precision: 1)) dB, \
                    floor \(floor, format: .fixed(precision: 1)) dB, speaking \(speaking)
                    """)
                state.peakLevel = AudioMath.silenceDecibels
                state.nextMeterLog = state.clock + 1
            }
            switch state.gate.process(level: level, duration: duration) {
            case .started:
                let event = state.begin(at: time)
                state.deliver(buffer, at: time)
                return event
            case .ended:
                state.deliver(buffer, at: time)
                let end = state.clock
                Diagnostics.audio.info("speech ended at \(end, format: .fixed(precision: 2))s")
                let speechSeconds = max(0, end - state.speechOnset - state.gate.closingQuiet)
                return .speechEnded(
                    start: state.utteranceStart, onset: state.speechOnset, speechSeconds: speechSeconds,
                    finalizeThrough: state.sinks.map(\.timeline.finalizableThrough),
                    samples: state.recorder.samples, continues: state.gate.endedMidTalk
                )
            case nil:
                if state.gate.isSpeaking {
                    state.deliver(buffer, at: time)
                } else {
                    state.preroll.append(buffer, at: time)
                }
                return nil
            }
        }
        if let event { emit.yield(event) }
    }

    /// Ends the event stream. Call after the mic tap is removed. A sentence still being spoken is closed
    /// as if the speaker had paused, so stopping keeps what was said instead of dropping it.
    func finish() {
        let closing: Event? = state.withLock { state in
            guard state.gate.cutOff() else { return nil }
            return state.cutOff(by: "stop")
        }
        if let closing { emit.yield(closing) }
        emit.finish()
    }

    /// Time passes without listening. A sentence being spoken when Relay began speaking is closed the
    /// way `finish` closes one.
    private func skip(_ duration: TimeInterval) {
        let closing: Event? = state.withLock { state in
            state.clock += duration
            _ = state.preroll.drain()
            guard state.gate.cutOff() else { return nil }
            return state.cutOff(by: "read-aloud")
        }
        if let closing { emit.yield(closing) }
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0] else { return AudioMath.silenceDecibels }
        return AudioMath.rmsDecibels(of: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}

private extension UtteranceRouter.State {
    /// Opens an utterance at `time` with the pre-roll before it.
    mutating func begin(at time: TimeInterval) -> UtteranceRouter.Event {
        // Audio between utterances is skipped, so resampler history from the last one doesn't apply.
        sinks.forEach { $0.converter.reset() }
        recorder.reset()
        let drained = preroll.drain()
        utteranceStart = drained.first?.time ?? time
        speechOnset = time
        drained.forEach { deliver($0.buffer, at: $0.time) }
        let start = utteranceStart
        Diagnostics.audio.info("speech started at \(start, format: .fixed(precision: 2))s")
        return .speechStarted(start: start)
    }

    func cutOff(by cause: String) -> UtteranceRouter.Event {
        let end = clock
        Diagnostics.audio.info("speech cut off at \(end, format: .fixed(precision: 2))s by \(cause, privacy: .public)")
        return .speechEnded(
            start: utteranceStart, onset: speechOnset, speechSeconds: max(0, clock - speechOnset),
            finalizeThrough: sinks.map(\.timeline.finalizableThrough),
            samples: recorder.samples, continues: false
        )
    }

    mutating func deliver(_ buffer: AVAudioPCMBuffer, at time: TimeInterval) {
        recorder.append(buffer)
        for index in sinks.indices {
            guard let converted = sinks[index].converter.convert(buffer), converted.format.sampleRate > 0 else {
                Diagnostics.audio.error("buffer conversion failed (\(buffer.frameLength) frames)")
                continue
            }
            let duration = Double(converted.frameLength) / converted.format.sampleRate
            let start = sinks[index].timeline.place(intendedStart: time, duration: duration)
                .map { CMTime(seconds: $0, preferredTimescale: LanguageStream.timescale) }
            sinks[index].input.yield(AnalyzerInput(buffer: converted, bufferStartTime: start))
        }
    }
}

/// Keeps one utterance's audio, resampled for Whisper, up to `limit` samples.
struct UtteranceRecorder: Sendable {
    let converter: BufferConverter
    let limit: Int
    private(set) var samples: [Float] = []

    init(from source: AVAudioFormat, sampleRate: Double, limit: Int) throws {
        let target = try must(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
            "\(sampleRate) Hz mono format"
        )
        converter = try BufferConverter(from: source, to: target)
        self.limit = limit
    }

    mutating func reset() {
        converter.reset()
        samples.removeAll(keepingCapacity: true)
    }

    mutating func append(_ buffer: AVAudioPCMBuffer) {
        guard samples.count < limit, let converted = converter.convert(buffer),
              let channel = converted.floatChannelData?[0]
        else { return }
        let count = min(Int(converted.frameLength), limit - samples.count)
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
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
