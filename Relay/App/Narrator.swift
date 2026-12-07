import RelayCore

/// Voices new translations: read aloud for seats that turned it on (see `ReadAloud`), otherwise a
/// VoiceOver announcement for the near seat. Text goes only to the phone's own speech engines.
@MainActor
final class Narrator {
    let speaker = Speaker()

    /// `listening`: reading aloud is part of a live conversation, so it happens only while listening.
    func translated(
        _ job: TranslationJob, _ result: TranslationResult, in conversation: Conversation,
        seats: SeatLanguages, readAloud: Set<Seat>, listening: Bool
    ) {
        guard let utterance = conversation.utterances.first(where: { $0.id == job.key.utteranceID }) else { return }
        if listening, ReadAloud.shouldRead(
            into: job.target, spokenBy: utterance.seat, at: utterance.spokenAt, now: .now, seats: seats, readAloud: readAloud
        ) {
            speaker.speak(result.text, in: job.target)
        } else if job.target == seats.near,
                  conversation.utterances.last(where: { $0.seat == .far })?.id == utterance.id {
            // VoiceOver users hold the near seat, so read out what the other person just said.
            Announcer.say(result.text)
        }
    }

    func stop() {
        speaker.stop()
    }
}
