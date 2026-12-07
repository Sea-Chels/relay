import Foundation
import Observation
import RelayCore

/// Runs translation jobs: one at a time per message and language, retried once, and marked failed when
/// they fail or run long. Logs carry language pairs and timings, never text.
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

    @ObservationIgnored private let translator = AppleTranslator()
    @ObservationIgnored private var inFlight: Set<TranslationKey> = []

    /// Lets every failed translation be tried again.
    func clearFailures() {
        failed.removeAll()
    }

    /// Lets a message's failed translations be tried again, after its text changed.
    func clearFailures(of id: UUID) {
        failed = failed.filter { $0.utteranceID != id }
    }

    /// Starts each job that isn't already running or failed. `isCurrent` says whether a job's message
    /// still has the text it started with (see `Conversation.isCurrent`). `done` gets current results;
    /// a stale job reports nothing and calls `stale` instead, so the new text can be translated.
    func start(
        _ jobs: [TranslationJob], isCurrent: @escaping (TranslationJob) -> Bool,
        done: @escaping (TranslationJob, TranslationResult) -> Void, stale: @escaping () -> Void
    ) {
        for job in jobs where !inFlight.contains(job.key) && !failed.contains(job.key) {
            run(job, onSlow: { [weak self] in
                guard isCurrent(job) else { return }
                self?.failed.insert(job.key)
            }) { [weak self] outcome in
                guard let self else { return }
                guard isCurrent(job) else { return stale() }
                switch outcome {
                case .success(let result):
                    failed.remove(job.key)
                    done(job, result)
                case .failure:
                    failed.insert(job.key)
                }
            }
        }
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
