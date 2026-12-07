import RelayCore

/// Writes conversation snapshots one at a time. Snapshots made while a write is running collapse into
/// one follow-up write of the newest.
@MainActor
final class SaveQueue {
    var onError: ((String) -> Void)?

    private var pending: Conversation?
    private var loop: Task<Void, Never>?

    func enqueue(_ snapshot: Conversation, into store: ConversationStore) {
        pending = snapshot
        guard loop == nil else { return }
        loop = Task {
            while let next = pending {
                pending = nil
                do {
                    try await store.save(next)
                } catch {
                    onError?("Couldn't save conversation: \(error.localizedDescription)")
                }
            }
            loop = nil
        }
    }

    /// Waits until the newest snapshot is on disk.
    func flush() async {
        await loop?.value
    }

    /// Drops any queued snapshot and waits for a write already running, so nothing is re-saved after a delete.
    func cancelPending() async {
        pending = nil
        await loop?.value
    }
}
