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

    func translate(_ job: TranslationJob) async throws -> TranslationResult {
        let response = try await session(for: Pair(source: job.source, target: job.target)).translate(job.text)
        return TranslationResult(text: response.targetText, engine: .apple, quality: .draft)
    }

    /// Drops cached sessions, e.g. after language packs change.
    func reset() {
        sessions.removeAll()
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
