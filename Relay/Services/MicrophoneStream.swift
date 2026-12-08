@preconcurrency import AVFoundation
import RelayCore

enum MicrophoneError: Error {
    case noInputDevice
    /// The audio route moved between `prepare` and `start` (to AirPods' call connection, say), and with
    /// it the mic's sample rate. Starting again picks up the new one.
    case formatChanged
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
    /// Read before `prepare`. `readsAloud` adds a `voice` to speak through, and echo cancellation when
    /// it plays into the room; otherwise the mic is left exactly as it is for plain listening.
    var setup = MicSetup()
    /// Set by `prepare`, from where sound is going then.
    private(set) var cancelsEcho = false
    /// The mics that could listen, and the one that is, as of the last `start`.
    private(set) var micOptions: [MicSetup.Port] = []
    private(set) var micInUse: MicSetup.Port?
    /// Set between `start` and `stop` when `setup.readsAloud` is on.
    private(set) var voice: VoiceOutput?

    /// Made fresh by each `prepare`: an engine keeps the input format it first saw, so after a move to
    /// AirPods' call connection (24 kHz) it still reported 48 kHz and the tap failed.
    private var engine = AVAudioEngine()
    /// What the tap was installed with, to tell a real route change from a passing configuration notice.
    private var tappedFormat: AVAudioFormat?
    private var inPlaceRestarts = 0
    private static let inPlaceRestartLimit = 3
    /// Registered only while the mic is open.
    private var observers: [any NSObjectProtocol] = []

    /// Configures the audio session and returns the mic's native format. The format is only
    /// meaningful after the session is set up, so call this before building converters.
    func prepare() throws -> AVAudioFormat {
        let session = AVAudioSession.sharedInstance()
        // A2DP is output only, for translations read into AirPods; HFP also offers their mic.
        var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP]
        if setup.allowsWornMic { options.insert(.allowBluetoothHFP) }
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: options)
        try session.setActive(true)
        chooseInput(in: session)
        engine = AVAudioEngine()
        cancelsEcho = setup.cancelsEcho(output: session.currentRoute.outputs.map(Self.output))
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

    /// Echo cancellation turns HFP on by itself, so the input is chosen explicitly either way. Logs the
    /// kind of mic, never its name (AirPods are often named after their owner).
    private func chooseInput(in session: AVAudioSession) {
        let inputs = session.availableInputs ?? []
        guard let wanted = setup.input(among: inputs.map(Self.port)),
              let input = inputs.first(where: { Self.port($0) == wanted })
        else { return }
        do {
            try session.setPreferredInput(input)
            Diagnostics.speech.info("mic: \(String(describing: wanted), privacy: .public)")
        } catch {
            Diagnostics.speech.error("couldn't choose the mic: \(String(describing: error), privacy: .public)")
        }
    }

    private static func output(_ port: AVAudioSessionPortDescription) -> MicSetup.Output {
        switch port.portType {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones: .headphones
        default: .room
        }
    }

    private static func port(_ input: AVAudioSessionPortDescription) -> MicSetup.Port {
        switch input.portType {
        case .builtInMic: .builtIn
        case .bluetoothHFP, .headsetMic: .worn
        default: .other
        }
    }

    func start(into router: UtteranceRouter, format: AVAudioFormat) throws {
        let input = engine.inputNode
        // A tap in the wrong format raises an Objective-C exception, which Swift can't catch: the app dies.
        // The hardware's format (the input bus) moves first; the node's output can still report the old one.
        let hardware = input.inputFormat(forBus: 0)
        guard hardware.sampleRate == format.sampleRate, hardware.channelCount == format.channelCount else {
            throw MicrophoneError.formatChanged
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(router))
        tappedFormat = format
        inPlaceRestarts = 0
        if setup.readsAloud {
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
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        micInUse = route.inputs.first.map(Self.port)
        micOptions = MicSetup.options(
            inputs: (session.availableInputs ?? []).map(Self.port), output: route.outputs.map(Self.output)
        )
        Diagnostics.speech.info("""
            route: in \(route.inputs.map(\.portType.rawValue), privacy: .public), \
            out \(route.outputs.map(\.portType.rawValue), privacy: .public), echo cancellation \(self.cancelsEcho)
            """)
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
        let hardware = engine.inputNode.inputFormat(forBus: 0)
        Diagnostics.speech.info("""
            audio configuration changed: engine running \(self.engine.isRunning), \
            \(hardware.sampleRate, format: .fixed(precision: 0)) Hz × \(hardware.channelCount), \
            tapped \(self.tappedFormat?.sampleRate ?? 0, format: .fixed(precision: 0)) Hz
            """)
        // Turning on echo cancellation stops a new engine about 0.1 s after it starts. Rebuilding for that made
        // another new engine, which stopped the same way, and listening never lasted longer than that. With the
        // format unchanged, the same engine just starts again; only a few times, in case it keeps stopping.
        if loss == .routeChanged, let tapped = tappedFormat, inPlaceRestarts < Self.inPlaceRestartLimit,
           hardware.sampleRate == tapped.sampleRate, hardware.channelCount == tapped.channelCount {
            inPlaceRestarts += 1
            if engine.isRunning { return }
            do {
                try engine.start()
                Diagnostics.speech.info("mic engine started again in place")
                return
            } catch {
                Diagnostics.speech.error("mic engine didn't start again: \(String(describing: error), privacy: .public)")
            }
        }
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
