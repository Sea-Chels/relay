@preconcurrency import AVFoundation

enum MicrophoneError: Error {
    case noInputDevice
}

/// Owns the microphone. It is open only between `start` and `stop`; the orange dot shows exactly that.
@MainActor
final class MicrophoneStream {
    enum Loss {
        /// A call, Siri or another app took the mic.
        case interrupted
        /// Headphones came or went; iOS stopped the engine to switch the input.
        case routeChanged
    }

    /// Called at most once per `start` when the mic stops without `stop` being called.
    var onLost: ((Loss) -> Void)?

    private let engine = AVAudioEngine()
    /// Registered only while the mic is open.
    private var observers: [any NSObjectProtocol] = []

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
        observers = [
            watch(AVAudioSession.interruptionNotification, from: AVAudioSession.sharedInstance()) { note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                return type == AVAudioSession.InterruptionType.began.rawValue ? .interrupted : nil
            },
            watch(.AVAudioEngineConfigurationChange, from: engine) { _ in .routeChanged },
        ]
    }

    func stop() {
        removeObservers()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Registered on the spot rather than from a task, so nothing posted right after `start` is missed.
    private func watch(
        _ name: Notification.Name, from object: AnyObject, _ loss: @escaping @Sendable (Notification) -> Loss?
    ) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
            guard let found = loss(note) else { return }
            MainActor.assumeIsolated { self?.lost(found) }
        }
    }

    private func lost(_ loss: Loss) {
        guard !observers.isEmpty else { return }
        removeObservers()
        onLost?(loss)
    }

    private func removeObservers() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }

    // Built in a nonisolated context: the tap runs on the real-time audio thread, and a
    // main-actor-isolated closure there would trip Swift's runtime isolation check.
    private nonisolated static func tap(_ router: UtteranceRouter) -> AVAudioNodeTapBlock {
        { buffer, _ in router.ingest(buffer) }
    }
}
