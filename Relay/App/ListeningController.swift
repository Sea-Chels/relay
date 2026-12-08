import Foundation
import Observation
import RelayCore

/// Open-mic listening. One long-lived recognizer per seated language hears every utterance, Whisper
/// votes on the language from the sound, and `LanguageResolver` decides. With "Higher accuracy" (see
/// `SpeechEngine`), Cohere reads each finished sentence instead of Apple's recognizers.
@MainActor
@Observable
final class ListeningController {
    enum State: Equatable {
        case off, starting, listening, hearing
    }

    private(set) var state: State = .off {
        didSet {
            guard (oldValue == .hearing) != (state == .hearing) else { return }
            onHearingChanged?(state == .hearing)
        }
    }
    /// True when someone starts talking, false when they stop or listening ends.
    @ObservationIgnored var onHearingChanged: ((Bool) -> Void)?
    /// Starts in a row that found the audio route still moving (see `MicrophoneError.formatChanged`).
    @ObservationIgnored private var formatRetries = 0
    /// Moving to AirPods' call connection took about a second on an iPhone 16 Pro.
    private static let formatRetryLimit = 5
    private static let formatRetryPause: Duration = .milliseconds(300)
    /// The mics that could listen, and the one that is, as of the last start.
    private(set) var micOptions: [MicSetup.Port] = []
    private(set) var micInUse: MicSetup.Port?

    /// A finished message, with when the talking happened and how loud it was (see `AudioMath.speechLevel`),
    /// so phones in a shared conversation can tell which of them heard it closest.
    struct Heard {
        /// The `onDraft` number this message finishes; nil when it had none.
        let number: Int?
        let hypothesis: Hypothesis
        let start: Date
        let end: Date
        let level: Float
        /// True when the sentence before it was cut while the talking went on, so this one carries it on.
        var continuesPrevious = false
    }

    @ObservationIgnored var onUtterance: ((Heard) -> Void)?
    /// The sentence being spoken, as recognized so far, numbered per sentence. Nil ends that sentence's
    /// draft without a message (nothing usable was heard); a message ends it with `Heard.number`.
    @ObservationIgnored var onDraft: ((Int, Hypothesis?) -> Void)?
    /// The sentence being heard now, for its draft. Belongs to one `run`.
    private struct Drafting {
        let run: Int
        let number: Int
        let start: TimeInterval
        let began = ContinuousClock.now
        var language: LanguageID?
    }
    @ObservationIgnored private var drafting: Drafting?
    @ObservationIgnored private var sentences = 0
    /// Whether the last sentence of `run` was cut mid-talk.
    @ObservationIgnored private var lastCut: (run: Int, midTalk: Bool)?
    /// Set while Relay itself is speaking, so its voice isn't heard as a new message.
    @ObservationIgnored var isDeafened = false {
        didSet { router?.setDeafened(isDeafened) }
    }
    /// Echo cancellation and which mic (see `MicSetup`). Takes effect on the next start or restart;
    /// `update(mic:)` restarts for it.
    @ObservationIgnored var mic = MicSetup() {
        didSet { applyMic() }
    }
    /// Chosen by swiping the mic orb (see `switchMic`); kept until the app quits. Wins over `mic.picked`.
    @ObservationIgnored private var pickedMic: MicSetup.Port? {
        didSet { applyMic() }
    }

    /// Sets `mic`, restarting the mic when it changed while listening.
    func update(mic: MicSetup) {
        guard mic != self.mic else { return }
        self.mic = mic
        if state != .off { restart(languages: languages) }
    }

    /// Switches to the next mic offered (see `MicSetup.next`), restarts listening on it, and says which.
    func switchMic() {
        guard state != .off, let next = MicSetup.next(after: micInUse, among: micOptions) else { return }
        pickedMic = next
        restart(languages: languages)
        Announcer.say(Self.label(of: next))
    }

    /// The mic's name under the orb and in announcements.
    static func label(of mic: MicSetup.Port) -> String {
        switch mic {
        case .builtIn: "iPhone mic"
        case .worn: "Headphone mic"
        case .other: "Other mic"
        }
    }

    private func applyMic() {
        var setup = mic
        if let pickedMic { setup.picked = pickedMic }
        microphone.setup = setup
    }

    /// True while the mic orb is held: everything heard is one message, ended by letting go (see `SpeechGate`).
    @ObservationIgnored private(set) var isHeld = false
    /// Whether the current hold turned the mic on, so letting go turns it off again.
    @ObservationIgnored private var holdOpenedMic = false

    /// Words to listen for (see `WordList`). Changing them while listening restarts with the new list.
    @ObservationIgnored var listenFor: [String] = [] {
        didSet {
            guard listenFor != oldValue else { return }
            if state != .off { restart(languages: languages) }
        }
    }

    /// The speech engine the user chose. Takes effect on the next start; listening restarts for it.
    @ObservationIgnored var preferredEngine = SpeechEngine.standard {
        didSet {
            guard preferredEngine != oldValue else { return }
            prepareAccurate()
            if state != .off { restart(languages: languages) }
        }
    }
    /// The engine this run listens with: `preferredEngine` when it can (see `SpeechEngine.effective`).
    @ObservationIgnored private var engine = SpeechEngine.standard

    /// Where Relay's voice plays while listening with something read aloud; nil otherwise.
    var voice: VoiceOutput? { microphone.voice }
    /// Whether the mic is cancelling echo now (see `MicSetup.cancelsEcho(output:)`).
    var cancelsEcho: Bool { microphone.cancelsEcho }
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored private let microphone = MicrophoneStream()
    /// Loaded once and kept for the app's lifetime; nil value means loading failed.
    @ObservationIgnored private var detectorLoad: Task<SpokenLanguageDetector?, Never>?
    /// Loaded only while higher accuracy is chosen, since it holds 350 MB; nil value means loading failed.
    @ObservationIgnored private var accurateLoad: Task<AccurateTranscriber?, Never>?
    @ObservationIgnored private var streams: [LanguageStream] = []
    @ObservationIgnored private var router: UtteranceRouter?
    @ObservationIgnored private var events: Task<Void, Never>?
    /// Start and stop run one after another, so old recognizers are released before new ones open
    /// (iOS limits how many an app may hold).
    @ObservationIgnored private var lifecycle: Task<Void, Never>?
    /// Keeps utterances reaching the transcript in the order they were spoken.
    @ObservationIgnored private var resolving: Task<Void, Never>?
    /// Bumped on every start/stop. An older run's events no longer change `state`, and a start abandoned
    /// mid-open is discarded; sentences it already heard still finish.
    @ObservationIgnored private var run = 0
    /// Runs up to this one were discarded: what they heard is dropped instead of handed on.
    @ObservationIgnored private var discardedRun = 0
    /// The languages of the latest start, for restarting on a new audio route.
    @ObservationIgnored private var languages: [LanguageID] = []

    func start(languages: [LanguageID]) {
        guard state == .off else { return }
        state = .starting
        run += 1
        let run = run
        let unique = languages.removingDuplicates()
        self.languages = unique
        let words = listenFor
        let engine = preferredEngine.effective(languages: unique, modelAvailable: AccurateTranscriber.isBundled())
        self.engine = engine
        prepareDetector()
        prepareAccurate()
        let previous = lifecycle
        lifecycle = Task {
            await previous?.value
            let began = ContinuousClock.now
            var opened: [LanguageStream] = []
            do {
                for language in unique where engine == .standard {
                    opened.append(try await LanguageStream.start(language, words: words))
                }
                guard run == self.run else {
                    for stream in opened { await stream.stop() }
                    return
                }
                try begin(with: opened)
                formatRetries = 0
                state = .listening
                Diagnostics.speech.info("""
                    listening \(Diagnostics.milliseconds(since: began)) ms after start, \
                    engine \(engine.rawValue, privacy: .public)
                    """)
            } catch {
                for stream in opened { await stream.stop() }
                guard run == self.run else { return }
                if case MicrophoneError.formatChanged = error, formatRetries < Self.formatRetryLimit {
                    formatRetries += 1
                    Diagnostics.speech.info("mic format changed while starting; trying again")
                    await teardown()
                    try? await Task.sleep(for: Self.formatRetryPause)
                    guard run == self.run else { return }
                    restart(languages: languages)
                    return
                }
                formatRetries = 0
                Diagnostics.speech.error("couldn't start listening: \(String(describing: error), privacy: .public)")
                await teardown()
                state = .off
                onError?("Couldn't start listening: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        run += 1
        state = .off
        let previous = lifecycle
        lifecycle = Task {
            await previous?.value
            await teardown()
        }
    }

    /// Talks until `release`, turning the mic on just for this when it was off. Audio from before the
    /// mic finishes starting is lost, as with a tap.
    func hold(languages: [LanguageID]) {
        guard !isHeld else { return }
        isHeld = true
        router?.setHeld(true)
        if state == .off {
            holdOpenedMic = true
            start(languages: languages)
        }
    }

    /// Ends the held message. A mic the hold turned on goes off, which closes the message as stopping does.
    func release() {
        guard isHeld else { return }
        isHeld = false
        if holdOpenedMic {
            holdOpenedMic = false
            stop()
        } else {
            router?.setHeld(false)
        }
    }

    /// Stops and drops everything heard so far, even sentences still being read: for erasing, when
    /// nothing said before may reach the transcript afterward.
    func discard() {
        discardedRun = run
        stop()
    }

    /// Seated languages changed: restart with recognizers for the new set.
    func restart(languages: [LanguageID]) {
        guard state != .off else { return }
        stop()
        start(languages: languages)
    }

    /// Starts loading the spoken-language model if the app has it (see `Scripts/fetch-models.sh`) and it
    /// isn't loaded yet. Called at launch too, because loading takes seconds and competes with the
    /// recognizers for the Neural Engine.
    func prepareDetector() {
        guard detectorLoad == nil, SpokenLanguageDetector.isBundled() else { return }
        detectorLoad = Task {
            let began = ContinuousClock.now
            do {
                let detector = try await SpokenLanguageDetector.load()
                Diagnostics.speech.info("spoken-language model loaded in \(Diagnostics.milliseconds(since: began)) ms")
                return detector
            } catch {
                Diagnostics.speech.error("spoken-language model failed to load: \(error.localizedDescription)")
                return nil
            }
        }
    }

    /// Loads Cohere while higher accuracy is chosen and the app has it; releases it otherwise.
    private func prepareAccurate() {
        guard preferredEngine == .higherAccuracy, AccurateTranscriber.isBundled() else {
            if accurateLoad != nil {
                accurateLoad = nil
                AccurateTranscriber.releaseCache()
            }
            return
        }
        guard accurateLoad == nil else { return }
        accurateLoad = Task {
            let began = ContinuousClock.now
            do {
                let transcriber = try await AccurateTranscriber.load()
                Diagnostics.speech.info("higher-accuracy model loaded in \(Diagnostics.milliseconds(since: began)) ms")
                return transcriber
            } catch {
                Diagnostics.speech.error("higher-accuracy model failed to load: \(error.localizedDescription)")
                return nil
            }
        }
    }

    private func begin(with opened: [LanguageStream]) throws {
        let format = try microphone.prepare()
        let sinks = try opened.map {
            UtteranceRouter.Sink(converter: try BufferConverter(from: format, to: $0.audioFormat), input: $0.input)
        }
        // Always recorded: intonation and Whisper both need it.
        let recorder = try UtteranceRecorder(
            from: format, sampleRate: SpokenLanguageDetector.sampleRate, limit: SpokenLanguageDetector.maximumSamples
        )
        let router = UtteranceRouter(sinks: sinks, recorder: recorder)
        streams = opened
        for stream in opened {
            stream.onDraftChanged = { [weak self] in self?.refreshDraft() }
        }
        self.router = router
        router.setDeafened(isDeafened)
        router.setHeld(isHeld)
        let run = run
        // When this run's mic starts, so the router's seconds-since-start become wall-clock times other
        // phones share. Kept per run: an old run's sentences still finish after a new one has started.
        let since = Date.now
        events = Task { [weak self] in
            for await event in router.events {
                guard let self else { return }
                handle(event, of: run, since: since)
            }
        }
        microphone.onLost = { [weak self] loss in self?.lost(loss, in: run) }
        try microphone.start(into: router, format: format)
        micOptions = microphone.micOptions
        micInUse = microphone.micInUse
    }

    /// The mic stopped under a running session. After an interruption it stays off until the user turns
    /// it back on: Relay never reopens the mic by itself. A new route just needs the engine rebuilt.
    private func lost(_ loss: MicrophoneStream.Loss, in run: Int) {
        guard run == self.run, state != .off else { return }
        switch loss {
        case .interrupted:
            Diagnostics.speech.info("audio interrupted; stopped listening")
            stop()
            onError?("Listening stopped for a call or another app. Tap the mic to listen again.")
        case .routeChanged:
            Diagnostics.speech.info("audio route changed; restarting")
            restart(languages: languages)
        }
    }

    /// Stopping finishes what was heard: the sentence in progress is closed, and every heard sentence is
    /// read, resolved and handed on before the recognizers close.
    private func teardown() async {
        microphone.stop()
        router?.finish()
        router = nil
        await events?.value
        events = nil
        await resolving?.value
        let closing = streams
        streams = []
        for stream in closing {
            await stream.stop()
        }
    }

    /// Events from an earlier `run` arrive after a stop: they must not bring back the hearing indicator,
    /// but a finished sentence is still resolved, unless that run was discarded.
    private func handle(_ event: UtteranceRouter.Event, of run: Int, since: Date) {
        let current = run == self.run
        switch event {
        case .speechStarted(let start):
            guard current else { return }
            state = .hearing
            sentences += 1
            drafting = Drafting(run: run, number: sentences, start: start)
        case .speechEnded(let start, let onset, let speechSeconds, let finalizeThrough, let samples, let continues):
            let continuesPrevious = lastCut?.run == run && lastCut?.midTalk == true
            lastCut = (run, continues)
            if current { state = .listening }
            let number = drafting?.run == run ? drafting?.number : nil
            if number != nil { drafting = nil }
            let talkStart = since.addingTimeInterval(onset)
            resolve(
                from: start, onset: onset, through: finalizeThrough, speechSeconds: speechSeconds, samples: samples,
                talking: talkStart...talkStart.addingTimeInterval(speechSeconds), run: run, number: number,
                continuesPrevious: continuesPrevious
            )
        }
    }

    /// Shows the recognizers' running guess at the sentence being spoken. Only Apple's recognizers guess
    /// as they go; with higher accuracy, the sentence appears when it ends.
    private func refreshDraft() {
        guard let current = drafting, current.run == run, state == .hearing else { return }
        let seconds = (ContinuousClock.now - current.began) / .seconds(1)
        let readings = streams.map { $0.draft(from: current.start) }
        guard let picked = DraftPicker.pick(readings, speechSeconds: seconds, current: current.language) else { return }
        if current.language == nil {
            Diagnostics.speech.info("""
                first draft of sentence \(current.number) in \(picked.language.rawValue, privacy: .public), \
                \(Diagnostics.milliseconds(since: current.began)) ms after it started
                """)
        }
        drafting?.language = picked.language
        onDraft?(current.number, picked)
    }

    /// `ends` lines up with `streams`: each recognizer is finalized through the audio it actually received.
    private func resolve(
        from start: TimeInterval, onset: TimeInterval, through ends: [TimeInterval], speechSeconds: TimeInterval, samples: [Float],
        talking: ClosedRange<Date>, run: Int, number: Int?, continuesPrevious: Bool
    ) {
        let work = Array(zip(streams, ends))
        let languages = engine == .higherAccuracy ? self.languages : streams.map(\.language)
        let accurateLoad = engine == .higherAccuracy ? self.accurateLoad : nil
        let words = listenFor
        let detectorLoad = self.detectorLoad
        let began = ContinuousClock.now
        let previous = resolving
        resolving = Task {
            async let vote = Self.spokenVote(detectorLoad, samples: samples, languages: languages)
            async let rise = Self.finalRise(of: samples)
            let decided: Hypothesis?
            var change: LanguageSwitch.Change?
            if let accurateLoad {
                decided = await Self.accurateReading(
                    accurateLoad, samples: samples, languages: languages, vote: await vote,
                    speechSeconds: speechSeconds, words: words
                )
                await previous?.value
            } else {
                let readings = await withTaskGroup(of: (hypothesis: Hypothesis, words: [TimedWord])?.self) { group in
                    for (stream, end) in work {
                        group.addTask { try? await stream.reading(from: start, through: end) }
                    }
                    var collected: [(hypothesis: Hypothesis, words: [TimedWord])] = []
                    for await reading in group {
                        if let reading { collected.append(reading) }
                    }
                    return collected
                }
                let hypotheses = readings.map(\.hypothesis)
                await previous?.value
                for hypothesis in hypotheses {
                    Diagnostics.speech.info("""
                        candidate \(hypothesis.language.rawValue): chars \(hypothesis.text.count), \
                        confidence \(hypothesis.confidence ?? -1, format: .fixed(precision: 2)), \
                        coverage \(LanguageResolver.coverage(of: hypothesis, speechSeconds: speechSeconds), format: .fixed(precision: 2)), \
                        speech \(speechSeconds, format: .fixed(precision: 2))s
                        """)
                }
                let spoken = await vote
                if let spoken {
                    let summary = spoken.sorted { $0.value > $1.value }
                        .map { "\($0.key.rawValue) \(String(format: "%.2f", $0.value))" }.joined(separator: ", ")
                    Diagnostics.speech.info("spoken vote: \(summary)")
                }
                let timed = Dictionary(readings.map { ($0.hypothesis.language, $0.words) }, uniquingKeysWith: +)
                if let found = LanguageSwitch.find(timed),
                   let after = await Self.afterChange(
                       found, start: start, samples: samples, readings: timed, languages: languages, detectorLoad: detectorLoad
                   ) {
                    change = found
                    decided = after
                } else {
                    decided = switch LanguageResolver.decide(hypotheses, speechSeconds: speechSeconds, spoken: spoken) {
                    case .heard(let hypothesis): hypothesis
                    case .wordless(let language):
                        await Self.whisperReading(detectorLoad, samples: samples, language: language, speechSeconds: speechSeconds)
                            .map { Hypothesis(language: language, text: $0, confidence: nil) }
                    case .weak(let reading):
                        WhisperFallback.better(
                            of: reading,
                            and: await Self.whisperReading(
                                detectorLoad, samples: samples, language: reading.language, speechSeconds: speechSeconds
                            )
                        )
                    case .nothing: nil
                    }
                }
            }
            let contour = await rise
            let intonation = Intonation.measure(contour)
            let finalRise = intonation?.semitones
            #if DEBUG
            Self.logContour(contour)
            #endif
            let winner = decided.map {
                Hypothesis(
                    language: $0.language,
                    text: QuestionMark.punctuate($0.text, language: $0.language, finalRise: finalRise),
                    confidence: $0.confidence
                )
            }
            Diagnostics.speech.info("""
                intonation: \(intonation.map {
                    String(format: "%.0f → %.0f Hz, %+.1f semitones", $0.bodyHz, $0.endingHz, $0.semitones)
                } ?? "unmeasured"), \
                recognizer \(decided?.text.hasSuffix("?") == true ? "wrote ?" : "wrote no ?"), \
                question mark \(winner?.text != decided?.text ? "added" : "unchanged")
                """)
            Diagnostics.speech.info("""
                resolved: \(winner?.language.rawValue ?? "nothing (below noise bar)") \
                \(Diagnostics.milliseconds(since: began)) ms after speech ended
                """)
            var before: Hypothesis?
            if let change {
                let head = Array(samples.prefix(Self.sampleIndex(change.at - start)))
                let headRise = Intonation.measure(await Self.finalRise(of: head))?.semitones
                let reading = change.before
                before = Hypothesis(
                    language: reading.language,
                    text: QuestionMark.punctuate(reading.text, language: reading.language, finalRise: headRise),
                    confidence: reading.confidence
                )
            }
            guard winner != nil || before != nil, run > discardedRun else {
                if let number { onDraft?(number, nil) }
                return
            }
            let level = AudioMath.speechLevel(of: samples, sampleRate: SpokenLanguageDetector.sampleRate)
            let changed = change.map {
                min(talking.upperBound, max(talking.lowerBound, talking.lowerBound.addingTimeInterval($0.at - onset)))
            } ?? talking.lowerBound
            if let before {
                onUtterance?(Heard(
                    number: number, hypothesis: before, start: talking.lowerBound, end: changed,
                    level: level, continuesPrevious: continuesPrevious
                ))
            }
            if let winner {
                onUtterance?(Heard(
                    number: before == nil ? number : nil, hypothesis: winner, start: changed, end: talking.upperBound,
                    level: level, continuesPrevious: before == nil && continuesPrevious
                ))
            }
        }
    }
}
