import Foundation
import RelayCore

/// Voices new translations: read aloud for seats that turned it on (see `ReadAloud`), otherwise a
/// VoiceOver announcement for the near seat. Text goes only to the phone's own speech engines.
@MainActor
final class Narrator {
    let speaker = Speaker()
    /// Set while someone is talking. Reading aloud waits until they stop: it deafens the mic (see
    /// `ListeningController.isDeafened`), which would cut them off mid-thought.
    var isHearing = false {
        didSet { hearingChanged() }
    }
    /// Longer than the gap between sentences when someone talks on without pausing (see
    /// `VoiceActivityDetector.Settings.breath`), so waiting readings start only once they've stopped.
    private static let settle: Duration = .milliseconds(600)
    /// A sentence carried on (see `Continuation`) is translated again whole; that replaces its first part here.
    private var waiting: [(id: UUID, text: String, language: LanguageID)] = []
    private var release: Task<Void, Never>?

    /// `listening`: reading aloud is part of a live conversation, so it happens only while listening.
    func translated(
        _ job: TranslationJob, _ result: TranslationResult, in conversation: Conversation,
        seats: SeatLanguages, readAloud: Set<Seat>, listening: Bool
    ) {
        guard let utterance = conversation.utterances.first(where: { $0.id == job.key.utteranceID }) else { return }
        if listening, ReadAloud.shouldRead(
            into: job.target, spokenBy: utterance.seat, at: utterance.spokenAt, now: .now, seats: seats, readAloud: readAloud
        ) {
            read(result.text, in: job.target, of: utterance.id)
        } else if job.target == seats.near,
                  conversation.utterances.last(where: { $0.seat == .far })?.id == utterance.id {
            // VoiceOver users hold the near seat, so read out what the other person just said.
            Announcer.say(result.text)
        }
    }

    func stop() {
        release?.cancel()
        release = nil
        waiting = []
        speaker.stop()
    }

    private func read(_ text: String, in language: LanguageID, of id: UUID) {
        guard isHearing || release != nil else { return speaker.speak(text, in: language) }
        waiting.removeAll { $0.id == id && $0.language == language }
        waiting.append((id, text, language))
    }

    private func hearingChanged() {
        release?.cancel()
        release = nil
        guard !isHearing, !waiting.isEmpty else { return }
        release = Task {
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled else { return }
            release = nil
            let readings = waiting
            waiting = []
            for reading in readings {
                speaker.speak(reading.text, in: reading.language)
            }
        }
    }
}
