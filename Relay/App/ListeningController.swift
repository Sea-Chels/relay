import Foundation
import Observation
import RelayCore

/// Open-mic listening. One long-lived recognizer per seated language hears every utterance,
/// and `LanguageResolver` decides which language was actually spoken.
@MainActor
@Observable
final class ListeningController {
    enum State: Equatable {
        case off, starting, listening, hearing
    }

    struct LiveCaption: Equatable {
        let language: LanguageID
        let text: String
    }

    private(set) var state: State = .off
    /// What's being said right now, in whichever language is currently winning.
    private(set) var live: LiveCaption?

    @ObservationIgnored var onUtterance: ((Hypothesis) -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored private let microphone = MicrophoneStream()
    @ObservationIgnored private var streams: [LanguageStream] = []
    @ObservationIgnored private var router: UtteranceRouter?
    @ObservationIgnored private var events: Task<Void, Never>?
    @ObservationIgnored private var liveTexts: [LanguageID: String] = [:]
    /// Start and stop run one after another, so old recognizers are released before new ones open
    /// (iOS limits how many an app may hold).
    @ObservationIgnored private var lifecycle: Task<Void, Never>?
    /// Keeps utterances reaching the transcript in the order they were spoken.
    @ObservationIgnored private var resolving: Task<Void, Never>?
    /// Bumped on every start/stop so work from an older run is discarded.
    @ObservationIgnored private var run = 0

    func start(languages: [LanguageID]) {
        guard state == .off else { return }
        state = .starting
        run += 1
        let run = run
        let unique = languages.reduce(into: [LanguageID]()) { if !$0.contains($1) { $0.append($1) } }
        let previous = lifecycle
        lifecycle = Task {
            await previous?.value
            var opened: [LanguageStream] = []
            do {
                for language in unique {
                    opened.append(try await LanguageStream.start(language))
                }
                guard run == self.run else {
                    for stream in opened { await stream.stop() }
                    return
                }
                try begin(with: opened)
                state = .listening
            } catch {
                for stream in opened { await stream.stop() }
                guard run == self.run else { return }
                await teardown()
                state = .off
                onError?("Couldn't start listening: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        run += 1
        state = .off
        live = nil
        let previous = lifecycle
        lifecycle = Task {
            await previous?.value
            await teardown()
        }
    }

    /// Seated languages changed: restart with recognizers for the new set.
    func restart(languages: [LanguageID]) {
        guard state != .off else { return }
        stop()
        start(languages: languages)
    }

    private func begin(with opened: [LanguageStream]) throws {
        let format = try microphone.prepare()
        let sinks = try opened.map {
            UtteranceRouter.Sink(converter: try BufferConverter(from: format, to: $0.audioFormat), input: $0.input)
        }
        let router = UtteranceRouter(sinks: sinks)
        streams = opened
        self.router = router
        for stream in opened {
            stream.onLiveText = { [weak self] text in self?.liveTextChanged(stream.language, text) }
        }
        events = Task { [weak self] in
            for await event in router.events {
                self?.handle(event)
            }
        }
        try microphone.start(into: router, format: format)
    }

    private func teardown() async {
        microphone.stop()
        router?.finish()
        router = nil
        events?.cancel()
        events = nil
        liveTexts.removeAll()
        let closing = streams
        streams = []
        for stream in closing {
            await stream.stop()
        }
    }

    private func handle(_ event: UtteranceRouter.Event) {
        switch event {
        case .speechStarted(let start):
            state = .hearing
            liveTexts.removeAll()
            streams.forEach { $0.utteranceStart = start }
        case .speechEnded(let start, let end):
            state = .listening
            live = nil
            resolve(from: start, through: end)
        }
    }

    private func resolve(from start: TimeInterval, through end: TimeInterval) {
        let streams = self.streams
        let previous = resolving
        let run = run
        resolving = Task {
            let hypotheses = await withTaskGroup(of: Hypothesis?.self) { group in
                for stream in streams {
                    group.addTask { try? await stream.reading(from: start, through: end) }
                }
                var collected: [Hypothesis] = []
                for await hypothesis in group {
                    if let hypothesis { collected.append(hypothesis) }
                }
                return collected
            }
            await previous?.value
            guard run == self.run, let winner = LanguageResolver.resolve(hypotheses) else { return }
            onUtterance?(winner)
        }
    }

    private func liveTextChanged(_ language: LanguageID, _ text: String) {
        guard state == .hearing else { return }
        liveTexts[language] = text
        let readings = liveTexts.map { Hypothesis(language: $0.key, text: $0.value, confidence: nil) }
        var noFloor = LanguageResolver.Weights()
        noFloor.minimumScore = 0
        live = LanguageResolver.resolve(readings, weights: noFloor).map { LiveCaption(language: $0.language, text: $0.text) }
    }
}
