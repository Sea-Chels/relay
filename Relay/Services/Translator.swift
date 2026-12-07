import Foundation
import RelayCore
// @preconcurrency: TranslationSession isn't annotated Sendable, and Swift 6 otherwise rejects
// awaiting its @concurrent methods from the main actor (Apple forums thread 816900).
@preconcurrency import Translation

@MainActor
protocol Translating {
    func translate(_ job: TranslationJob) async throws -> TranslationResult
}

/// Fast on-device translation via Apple's Translation framework. Only works with installed language packs.
@MainActor
final class AppleTranslator: Translating {
    private struct Pair: Hashable {
        let source: LanguageID
        let target: LanguageID
    }

    private var sessions: [Pair: TranslationSession] = [:]
    /// The last request queued on each session. One request at a time per session keeps lines in order
    /// and avoids relying on a session handling concurrent requests.
    private var queues: [Pair: Task<Void, Never>] = [:]

    func translate(_ job: TranslationJob) async throws -> TranslationResult {
        let pair = Pair(source: job.source, target: job.target)
        let previous = queues[pair]
        let work = Task {
            await previous?.value
            let response = try await session(for: pair).translate(job.text)
            return TranslationResult(text: response.targetText, engine: .apple, quality: .draft)
        }
        queues[pair] = Task { _ = await work.result }
        return try await work.value
    }

    /// Drops cached sessions, e.g. after language packs change.
    func reset() {
        sessions.removeAll()
        queues.removeAll()
    }

    private func session(for pair: Pair) -> TranslationSession {
        if let existing = sessions[pair] { return existing }
        let created = TranslationSession(
            installedSource: pair.source.info.translationLanguage, target: pair.target.info.translationLanguage
        )
        sessions[pair] = created
        return created
    }
}
