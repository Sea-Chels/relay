@preconcurrency import AVFoundation
import RelayCore
@preconcurrency import Speech
import Synchronization

/// Runs voice-activity detection on the audio thread and hands each utterance's audio to the
/// recognizers that were armed for it. Keeps a short pre-roll so the first syllable isn't clipped.
final class UtteranceRouter: Sendable {
    /// Where one recognizer receives audio, converted to the format it asked for.
    struct Sink: Sendable {
        let id: UUID
        let converter: BufferConverter
        let input: AsyncStream<AnalyzerInput>.Continuation
    }

    enum Event: Sendable {
        case speechStarted
        /// The utterance is over; these recognizers have received all of its audio.
        case speechEnded(sinkIDs: [UUID])
    }

    fileprivate struct State {
        var detector = VoiceActivityDetector()
        var armed: [Sink] = []
        var active: [Sink] = []
        /// Audio from just before speech was detected.
        var preroll = BufferQueue(limit: UtteranceRouter.prerollSeconds)
        /// Speech that arrived before any recognizer was armed for it.
        var pending = BufferQueue(limit: UtteranceRouter.pendingSeconds)
    }

    static let prerollSeconds: TimeInterval = 0.5
    static let pendingSeconds: TimeInterval = 20

    let events: AsyncStream<Event>
    private let emit: AsyncStream<Event>.Continuation
    private let state = Mutex(State())

    init() {
        (events, emit) = AsyncStream<Event>.makeStream()
    }

    /// Called from the audio tap for every mic buffer.
    func ingest(_ buffer: AVAudioPCMBuffer) {
        let level = Self.level(of: buffer)
        let duration = buffer.format.sampleRate > 0 ? Double(buffer.frameLength) / buffer.format.sampleRate : 0
        let event: Event? = state.withLock { state in
            switch state.detector.process(level: level, duration: duration) {
            case .started:
                state.active = state.armed
                state.armed = []
                let preroll = state.preroll.drain()
                preroll.forEach { state.deliver($0) }
                state.deliver(buffer)
                return .speechStarted
            case .ended:
                state.deliver(buffer)
                let ids = state.active.map(\.id)
                state.active = []
                _ = state.pending.drain()
                return .speechEnded(sinkIDs: ids)
            case nil:
                if state.detector.isSpeaking {
                    state.deliver(buffer)
                } else {
                    state.preroll.append(buffer)
                }
                return nil
            }
        }
        if let event { emit.yield(event) }
    }

    /// Gives fresh recognizers the next utterance, or the current one if speech already started without any.
    func arm(_ sinks: [Sink]) {
        state.withLock { state in
            guard state.detector.isSpeaking, state.active.isEmpty else {
                state.armed += sinks
                return
            }
            state.active = sinks
            state.pending.drain().forEach { state.deliver($0) }
        }
    }

    /// Detaches every recognizer (armed or mid-utterance) and returns their IDs so the owner can cancel them.
    func detachAll() -> [UUID] {
        state.withLock { state in
            let ids = (state.armed + state.active).map(\.id)
            state = State()
            return ids
        }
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
    mutating func deliver(_ buffer: AVAudioPCMBuffer) {
        guard !active.isEmpty else {
            pending.append(buffer)
            return
        }
        for sink in active {
            if let converted = sink.converter.convert(buffer) {
                sink.input.yield(AnalyzerInput(buffer: converted))
            }
        }
    }
}

/// A bounded FIFO of copied mic buffers; the oldest are dropped once it holds more than `limit` seconds.
private struct BufferQueue {
    let limit: TimeInterval
    private var buffers: [AVAudioPCMBuffer] = []
    private var seconds: TimeInterval = 0

    init(limit: TimeInterval) {
        self.limit = limit
    }

    mutating func append(_ buffer: AVAudioPCMBuffer) {
        guard let copy = buffer.copy() as? AVAudioPCMBuffer, buffer.format.sampleRate > 0 else { return }
        buffers.append(copy)
        seconds += Double(copy.frameLength) / copy.format.sampleRate
        while seconds > limit, let oldest = buffers.first {
            buffers.removeFirst()
            seconds -= Double(oldest.frameLength) / oldest.format.sampleRate
        }
    }

    mutating func drain() -> [AVAudioPCMBuffer] {
        defer { (buffers, seconds) = ([], 0) }
        return buffers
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
