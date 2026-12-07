@preconcurrency import AVFoundation
import RelayCore
@preconcurrency import Speech

enum AudioCaptureError: Error {
    case noInputDevice
    case converterUnavailable
}

/// Owns the microphone. The mic is only open between `start` and `stop`.
@MainActor
final class AudioCapture {
    private let engine = AVAudioEngine()
    private var sessionActive = false

    /// Starts the mic, converting every buffer to `format` and yielding it to `sink` on the audio thread.
    func start(format: AVAudioFormat, sink: AsyncStream<AnalyzerInput>.Continuation) throws {
        try activateSession()
        let input = engine.inputNode
        let micFormat = input.outputFormat(forBus: 0)
        guard micFormat.sampleRate > 0, micFormat.channelCount > 0 else { throw AudioCaptureError.noInputDevice }

        let converter = try BufferConverter(from: micFormat, to: format)
        input.installTap(onBus: 0, bufferSize: 4096, format: micFormat, block: Self.tap(converter: converter, sink: sink))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// Releases the audio session so other apps can use audio again. Call when leaving the foreground.
    func suspend() {
        stop()
        guard sessionActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        sessionActive = false
    }

    // The session stays active between turns so the next press doesn't pay activation latency.
    private func activateSession() throws {
        guard !sessionActive else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker])
        try session.setActive(true)
        sessionActive = true
    }

    // Built in a nonisolated context: the tap runs on the real-time audio thread, and a
    // main-actor-isolated closure there would trip Swift's runtime isolation check.
    private nonisolated static func tap(
        converter: BufferConverter, sink: AsyncStream<AnalyzerInput>.Continuation
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let converted = converter.convert(buffer) else { return }
            sink.yield(AnalyzerInput(buffer: converted))
        }
    }
}

/// Resamples mic buffers into the recognizer's format.
/// `@unchecked Sendable`: created on the main actor, then used only from the single audio tap thread.
private final class BufferConverter: @unchecked Sendable {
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
