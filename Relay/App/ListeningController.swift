import Foundation
import Observation
import RelayCore

/// Open-mic listening. Every utterance is transcribed by one recognizer per seated language in parallel,
/// and `LanguageResolver` decides which language was actually spoken.
@MainActor
@Observable
final class ListeningController {
    enum State: Equatable {
        case off, listening, hearing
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
    @ObservationIgnored private var router: UtteranceRouter?
    @ObservationIgnored private var languages: [LanguageID] = []
    @ObservationIgnored private var sessions: [UUID: TranscriptionSession] = [:]
    @ObservationIgnored private var liveTexts: [UUID: String] = [:]
    @ObservationIgnored private var events: Task<Void, Never>?
    /// Bumped on every start/stop so recognizers prepared for an older run are discarded.
    @ObservationIgnored private var run = 0

    func start(languages: [LanguageID]) {
        guard state == .off else { return }
        self.languages = languages.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        run += 1
        let router = UtteranceRouter()
        self.router = router
        events = Task { [weak self] in
            for await event in router.events {
                self?.handle(event)
            }
        }
        do {
            try microphone.start(into: router)
        } catch {
            stop()
            onError?("Couldn't open the microphone: \(error.localizedDescription)")
            return
        }
        state = .listening
        armNextUtterance()
    }

    func stop() {
        run += 1
        microphone.stop()
        router?.finish()
        _ = router?.detachAll()
        router = nil
        events?.cancel()
        events = nil
        let abandoned = Array(sessions.values)
        sessions.removeAll()
        liveTexts.removeAll()
        live = nil
        state = .off
        Task {
            for session in abandoned {
                await session.cancel()
            }
        }
    }

    /// Seated languages changed: restart with recognizers for the new set.
    func restart(languages: [LanguageID]) {
        guard state != .off else { return }
        stop()
        start(languages: languages)
    }

    private func handle(_ event: UtteranceRouter.Event) {
        switch event {
        case .speechStarted:
            state = .hearing
            // The armed set was just consumed; get the next one ready while this person talks.
            armNextUtterance()
        case .speechEnded(let ids):
            state = .listening
            let finishing = ids.compactMap { sessions.removeValue(forKey: $0) }
            ids.forEach { liveTexts[$0] = nil }
            live = nil
            resolve(finishing)
        }
    }

    private func armNextUtterance() {
        guard let router else { return }
        let run = self.run
        let languages = self.languages
        let micFormat = microphone.inputFormat
        Task {
            do {
                var prepared: [TranscriptionSession] = []
                for language in languages {
                    prepared.append(try await TranscriptionSession.prepare(language))
                }
                guard run == self.run else {
                    for session in prepared { await session.cancel() }
                    return
                }
                let sinks = try prepared.map { session in
                    sessions[session.id] = session
                    session.onLiveText = { [weak self] text in self?.liveTextChanged(session.id, text) }
                    return UtteranceRouter.Sink(
                        id: session.id, converter: try BufferConverter(from: micFormat, to: session.audioFormat),
                        input: session.input
                    )
                }
                router.arm(sinks)
            } catch {
                guard run == self.run else { return }
                stop()
                onError?("Couldn't start speech recognition: \(error.localizedDescription)")
            }
        }
    }

    private func resolve(_ finishing: [TranscriptionSession]) {
        guard !finishing.isEmpty else { return }
        // End every recognizer's input first so they finalize in parallel, then collect.
        finishing.forEach { $0.input.finish() }
        Task {
            var hypotheses: [Hypothesis] = []
            for session in finishing {
                if let hypothesis = try? await session.finish() {
                    hypotheses.append(hypothesis)
                }
            }
            if let winner = LanguageResolver.resolve(hypotheses) {
                onUtterance?(winner)
            }
        }
    }

    private func liveTextChanged(_ id: UUID, _ text: String) {
        guard let session = sessions[id] else { return }
        liveTexts[id] = text
        let readings = liveTexts.compactMap { id, text in
            sessions[id].map { Hypothesis(language: $0.language, text: text, confidence: nil) }
        }
        var noFloor = LanguageResolver.Weights()
        noFloor.minimumScore = 0
        live = LanguageResolver.resolve(readings, weights: noFloor).map { LiveCaption(language: $0.language, text: $0.text) }
            ?? LiveCaption(language: session.language, text: text)
    }
}
