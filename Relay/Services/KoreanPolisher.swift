import Foundation
import FoundationModels
import RelayCore

/// Rewrites Apple Translation's Korean into the chosen speech level with Apple's on-device model (Apple
/// Intelligence). Returns nil, keeping the draft, when the model is unavailable, slow, or changed more than
/// the level (see `HonorificLevel.accepts`). Logs carry timings, never text.
@MainActor
final class KoreanPolisher {
    /// On the Mac a rewrite took about 0.3 s, and the first about 1 s.
    private static let patience: Duration = .seconds(4)

    /// The default guardrails refused ordinary sentences ("Thank you so much for helping me today") as
    /// unsafe; this setting is Apple's for rewriting text the user supplied.
    private let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    /// One rewrite at a time, in order.
    private var queue: Task<Void, Never>?

    /// False on phones without Apple Intelligence, or with it off or still downloading.
    var isAvailable: Bool {
        model.availability == .available && model.supportsLocale(Locale(identifier: "ko_KR"))
    }

    func polish(_ draft: String, of original: String, in language: LanguageID, to level: HonorificLevel) async -> String? {
        guard isAvailable else { return nil }
        let previous = queue
        let work = Task { () -> String? in
            await previous?.value
            return await rewrite(draft, of: original, in: language, to: level)
        }
        queue = Task { _ = await work.value }
        return await work.value
    }

    private func rewrite(_ draft: String, of original: String, in language: LanguageID, to level: HonorificLevel) async -> String? {
        let began = ContinuousClock.now
        let session = LanguageModelSession(model: model, instructions: level.instructions)
        let prompt = HonorificLevel.prompt(original: original, in: language, draft: draft)
        let reply = await withTaskGroup(of: String?.self) { group in
            group.addTask {
                try? await session.respond(to: prompt, options: GenerationOptions(sampling: .greedy)).content
            }
            group.addTask {
                try? await Task.sleep(for: Self.patience)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        let ms = Diagnostics.milliseconds(since: began)
        guard let reply else {
            Diagnostics.translation.error("korean \(level.rawValue, privacy: .public) rewrite failed or slow after \(ms) ms; kept the draft")
            return nil
        }
        let rewritten = level.cleaned(reply: reply)
        guard level.accepts(rewritten, draft: draft) else {
            Diagnostics.translation.info("korean \(level.rawValue, privacy: .public) rewrite rejected in \(ms) ms; kept the draft")
            return nil
        }
        Diagnostics.translation.info("korean \(level.rawValue, privacy: .public) rewrite kept in \(ms) ms")
        return rewritten
    }
}
