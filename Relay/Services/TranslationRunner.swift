import RelayCore

/// Runs translation jobs: one at a time per message and language, retried once, and reported as slow
/// when they run long. Logs carry language pairs and timings, never text.
@MainActor
final class TranslationRunner {
    /// After this, `onSlow` fires; the job keeps running and still reports its result.
    private static let patience: Duration = .seconds(10)
    /// The translation service was back within about five seconds of an install in testing.
    private static let retryPause: Duration = .seconds(3)

    private let translator = AppleTranslator()
    private var inFlight: Set<TranslationKey> = []

    func isRunning(_ key: TranslationKey) -> Bool {
        inFlight.contains(key)
    }

    /// Drops the translator's sessions so the next jobs start on fresh ones.
    func reset() {
        translator.reset()
    }

    func run(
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
