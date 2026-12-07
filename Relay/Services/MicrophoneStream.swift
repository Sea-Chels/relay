@preconcurrency import AVFoundation

enum MicrophoneError: Error {
    case noInputDevice
}

/// Owns the microphone. It is open only between `start` and `stop`; the orange dot shows exactly that.
@MainActor
final class MicrophoneStream {
    private let engine = AVAudioEngine()

    /// Configures the audio session and returns the mic's native format. The format is only
    /// meaningful after the session is set up, so call this before building converters.
    func prepare() throws -> AVAudioFormat {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker])
        try session.setActive(true)
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicrophoneError.noInputDevice }
        return format
    }

    func start(into router: UtteranceRouter, format: AVAudioFormat) throws {
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(router))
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
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // Built in a nonisolated context: the tap runs on the real-time audio thread, and a
    // main-actor-isolated closure there would trip Swift's runtime isolation check.
    private nonisolated static func tap(_ router: UtteranceRouter) -> AVAudioNodeTapBlock {
        { buffer, _ in router.ingest(buffer) }
    }
}
