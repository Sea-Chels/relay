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

    private(set) var state: State = .off

    @ObservationIgnored var onUtterance: ((Hypothesis) -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored private let microphone = MicrophoneStream()
    @ObservationIgnored private var streams: [LanguageStream] = []
    @ObservationIgnored private var router: UtteranceRouter?
    @ObservationIgnored private var events: Task<Void, Never>?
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
        let closing = streams
        streams = []
        for stream in closing {
            await stream.stop()
        }
    }

    private func handle(_ event: UtteranceRouter.Event) {
        switch event {
        case .speechStarted:
            state = .hearing
        case .speechEnded(let start, let speechSeconds, let finalizeThrough):
            state = .listening
            resolve(from: start, through: finalizeThrough, speechSeconds: speechSeconds)
        }
    }

    /// `ends` lines up with `streams`: each recognizer is finalized through the audio it actually received.
    private func resolve(from start: TimeInterval, through ends: [TimeInterval], speechSeconds: TimeInterval) {
        let work = Array(zip(streams, ends))
        let began = ContinuousClock.now
        let previous = resolving
        let run = run
        resolving = Task {
            let hypotheses = await withTaskGroup(of: Hypothesis?.self) { group in
                for (stream, end) in work {
                    group.addTask { try? await stream.reading(from: start, through: end) }
                }
                var collected: [Hypothesis] = []
                for await hypothesis in group {
                    if let hypothesis { collected.append(hypothesis) }
                }
                return collected
            }
            await previous?.value
            for hypothesis in hypotheses {
                Diagnostics.speech.info("""
                    candidate \(hypothesis.language.rawValue): chars \(hypothesis.text.count), \
                    confidence \(hypothesis.confidence ?? -1, format: .fixed(precision: 2)), \
                    coverage \(LanguageResolver.coverage(of: hypothesis, speechSeconds: speechSeconds), format: .fixed(precision: 2)), \
                    speech \(speechSeconds, format: .fixed(precision: 2))s
                    """)
            }
            let winner = LanguageResolver.resolve(hypotheses, speechSeconds: speechSeconds)
            let elapsed = (ContinuousClock.now - began).components
            let milliseconds = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
            Diagnostics.speech.info("""
                resolved: \(winner?.language.rawValue ?? "nothing (below noise bar)") \
                \(milliseconds) ms after speech ended
                """)
            guard run == self.run, let winner else { return }
            onUtterance?(winner)
        }
    }
}
