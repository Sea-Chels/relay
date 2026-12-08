import Observation
import RelayCore

/// Sentences still being spoken, each shown as recognized so far and translated as it grows (see
/// `LiveDraft`). Numbered by `ListeningController.onDraft`; each leaves when its message arrives.
@MainActor
@Observable
final class LiveDrafts {
    struct Entry: Identifiable, Equatable {
        let id: Int
        var draft: LiveDraft
    }

    private(set) var entries: [Entry] = []

    /// Translates a draft's words; nil when it couldn't (the draft then shows its last translation).
    @ObservationIgnored var translate: ((String, LanguageID, LanguageID) async -> String?)?
    /// The languages drafts are translated into.
    @ObservationIgnored var targets: () -> [LanguageID] = { [] }

    private struct Key: Hashable {
        let number: Int
        let target: LanguageID
    }

    @ObservationIgnored private var running: [Key: Task<Void, Never>] = [:]
    /// The newest words waiting for a running translation; older ones in between are skipped.
    @ObservationIgnored private var waiting: [Key: (text: String, source: LanguageID)] = [:]

    func update(_ number: Int, _ reading: Hypothesis?) {
        guard let reading else { return finish(number) }
        if let index = entries.firstIndex(where: { $0.id == number }) {
            let draft = entries[index].draft
            guard draft.text != reading.text || draft.language != reading.language else { return }
            entries[index].draft.update(language: reading.language, text: reading.text)
        } else {
            entries.append(Entry(id: number, draft: LiveDraft(language: reading.language, text: reading.text)))
        }
        for target in targets() where target != reading.language {
            request(Key(number: number, target: target), reading.text, from: reading.language)
        }
    }

    /// The sentence became a message or came to nothing. Sentences finish in order, so earlier drafts go too.
    func finish(_ number: Int) {
        entries.removeAll { $0.id <= number }
        for key in running.keys where key.number <= number {
            running.removeValue(forKey: key)?.cancel()
        }
        waiting = waiting.filter { $0.key.number > number }
    }

    private func request(_ key: Key, _ text: String, from source: LanguageID) {
        guard running[key] == nil else {
            waiting[key] = (text, source)
            return
        }
        running[key] = Task { [weak self] in
            let translated = await self?.translate?(text, source, key.target)
            guard let self, !Task.isCancelled else { return }
            running[key] = nil
            if let translated, let index = entries.firstIndex(where: { $0.id == key.number }),
               entries[index].draft.language == source {
                entries[index].draft.translations[key.target] = translated
            }
            if let next = waiting.removeValue(forKey: key) {
                request(key, next.text, from: next.source)
            }
        }
    }
}
