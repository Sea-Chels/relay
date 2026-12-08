import Foundation
import Observation
import RelayCore

/// Runs translation jobs: one at a time per message and language, retried once, and marked failed when
/// they fail or run long. Korean is then rewritten into `koreanLevel` where Apple Intelligence is on (see
/// `KoreanPolisher`). Logs carry language pairs and timings, never text.
@MainActor
@Observable
final class TranslationRunner {
    /// Shown as "couldn't translate" and not retried until cleared. A slow job is in here while it still
    /// runs, and leaves when it succeeds.
    private(set) var failed: Set<TranslationKey> = []

    /// After this, `onSlow` fires; the job keeps running and still reports its result.
    private static let patience: Duration = .seconds(10)
    /// The translation service was back within about five seconds of an install in testing.
    private static let retryPause: Duration = .seconds(3)

    @ObservationIgnored var koreanLevel = HonorificLevel.standard
    @ObservationIgnored private let translator = AppleTranslator()
    @ObservationIgnored private let polisher = KoreanPolisher()
    @ObservationIgnored private var inFlight: Set<TranslationKey> = []

    var polishesKorean: Bool { polisher.isAvailable }

    /// Lets every failed translation be tried again.
    func clearFailures() {
        failed.removeAll()
    }

    /// Lets a message's failed translations be tried again, after its text changed.
    func clearFailures(of id: UUID) {
        failed = failed.filter { $0.utteranceID != id }
    }

    /// Starts each job that isn't already running or failed. `isCurrent` says whether a job's message
    /// still has the text it started with (see `Conversation.isCurrent`). `done` gets current results,
    /// with `final` false for a draft about to be rewritten: the rewrite, or the same draft when it's
    /// rejected, follows with `final` true. A stale job reports nothing and calls `stale` instead, so the
    /// new text can be translated.
    func start(
        _ jobs: [TranslationJob], isCurrent: @escaping (TranslationJob) -> Bool,
        done: @escaping (_ job: TranslationJob, _ result: TranslationResult, _ final: Bool) -> Void,
        stale: @escaping () -> Void
    ) {
        for job in jobs where !inFlight.contains(job.key) && !failed.contains(job.key) {
            run(job, onSlow: { [weak self] in
                guard isCurrent(job) else { return }
                self?.failed.insert(job.key)
            }) { [weak self] outcome in
                guard let self else { return }
                guard isCurrent(job) else { return stale() }
                switch outcome {
                case .success(let draft):
                    failed.remove(job.key)
                    let polishing = job.target == .korean && polisher.isAvailable
                    done(job, draft, !polishing)
                    if polishing { polish(job, draft: draft, isCurrent: isCurrent, done: done) }
                case .failure:
                    failed.insert(job.key)
                }
            }
        }
    }

    /// A correction meanwhile translates the new text from scratch, so a stale rewrite is just dropped.
    private func polish(
        _ job: TranslationJob, draft: TranslationResult, isCurrent: @escaping (TranslationJob) -> Bool,
        done: @escaping (TranslationJob, TranslationResult, Bool) -> Void
    ) {
        let level = koreanLevel
        Task {
            let rewritten = await polisher.polish(draft.text, of: job.text, in: job.source, to: level)
            guard isCurrent(job) else { return }
            done(job, rewritten.map { TranslationResult(text: $0, engine: .appleIntelligence, quality: .refined) } ?? draft, true)
        }
    }

    /// Translates a sentence still being spoken: no retry, polish or failure marking, since newer words
    /// follow. It queues behind messages already waiting on the same pair, which keeps them first.
    func preview(_ text: String, from source: LanguageID, to target: LanguageID) async -> String? {
        try? await translator.translate(text, from: source, to: target)
    }

    /// Drops the translator's sessions so the next jobs start on fresh ones.
    func reset() {
        translator.reset()
    }

    private func run(
        _ job: TranslationJob, onSlow: @escaping () -> Void,
        done: @escaping (Result<TranslationResult, any Error>) -> Void
    ) {
        inFlight.insert(job.key)
        let pair = "\(job.source.rawValue)→\(job.target.rawValue)"
        let began = ContinuousClock.now
        let watchdog = Task {
            try await Task.sleep(for: Self.patience)
            Diagnostics.translation.error("\(pair, privacy: .public) still running after 10 s; shown as failed")
            onSlow()
        }
        Task {
            let outcome: Result<TranslationResult, any Error>
            do {
                // A failure is usually iOS's translation service restarting (after an install, say): its
                // sessions die with it, so retry once on fresh ones.
                let result = try await Retry.once(after: Self.retryPause, prepare: {
                    Diagnostics.translation.info("\(pair, privacy: .public) failed once; retrying")
                    translator.reset()
                }) {
                    try await translator.translate(job)
                }
                Diagnostics.translation.info("\(pair, privacy: .public) done in \(Diagnostics.milliseconds(since: began)) ms")
                outcome = .success(result)
            } catch {
                Diagnostics.translation.error("""
                    \(pair, privacy: .public) failed after \(Diagnostics.milliseconds(since: began)) ms: \
                    \(String(describing: error), privacy: .public)
                    """)
                outcome = .failure(error)
            }
            watchdog.cancel()
            // Finished before `done` runs, so `done` can start a new job for the same key (after a correction).
            inFlight.remove(job.key)
            done(outcome)
        }
    }
}
