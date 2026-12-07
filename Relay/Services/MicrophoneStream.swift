@preconcurrency import AVFoundation
import RelayCore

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
    /// Read before `prepare`: turns on Apple's echo cancellation and a `voice` to speak through, for
    /// reading translations aloud. Off, the mic is left exactly as it is for plain listening.
    var cancelsEcho = false
    /// Set between `start` and `stop` when `cancelsEcho` is on.
    private(set) var voice: VoiceOutput?

    private let engine = AVAudioEngine()
    /// Registered only while the mic is open.
    private var observers: [any NSObjectProtocol] = []

    /// Configures the audio session and returns the mic's native format. The format is only
    /// meaningful after the session is set up, so call this before building converters.
    func prepare() throws -> AVAudioFormat {
        let session = AVAudioSession.sharedInstance()
        // A2DP is output only: with AirPods in, translations read aloud play in the ears while the phone's
        // own mic keeps hearing the room.
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(cancelsEcho)
        if cancelsEcho {
            // Level-based speech detection needs steady levels, and other apps' audio shouldn't dip.
            input.isVoiceProcessingAGCEnabled = false
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicrophoneError.noInputDevice }
        return format
    }

    func start(into router: UtteranceRouter, format: AVAudioFormat) throws {
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(router))
        if cancelsEcho {
            let voice = try makeVoice()
            self.voice = voice
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            removeVoice()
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
        voice?.stop()
        engine.stop()
        removeVoice()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func makeVoice() throws -> VoiceOutput {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let format = try must(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1), "\(rate) Hz voice format")
        let voice = VoiceOutput(format: format)
        engine.attach(voice.player)
        engine.connect(voice.player, to: engine.mainMixerNode, format: format)
        return voice
    }

    private func removeVoice() {
        guard let voice else { return }
        engine.detach(voice.player)
        self.voice = nil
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
