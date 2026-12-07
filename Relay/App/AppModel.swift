import Foundation
import Observation
import RelayCore
import SwiftUI

/// Single source of truth for the conversation screen: seats, the current turn, and the transcript.
@MainActor
@Observable
final class AppModel {
    struct Notice: Equatable {
        let seat: Seat
        let message: String
    }

    private(set) var seatLanguages: SeatLanguages
    private(set) var conversation = Conversation(createdAt: .now)
    private(set) var talk: TalkState = .idle
    private(set) var liveText = ""
    private(set) var failedTranslations: Set<TranslationKey> = []
    private(set) var notice: Notice?
    let readiness = ReadinessModel()

    @ObservationIgnored private let capture = AudioCapture()
    @ObservationIgnored private let translator = AppleTranslator()
    @ObservationIgnored private var store: ConversationStore?
    @ObservationIgnored private var prepared: [Seat: (language: LanguageID, session: Task<TranscriptionSession, Error>)] = [:]
    @ObservationIgnored private var active: TranscriptionSession?
    @ObservationIgnored private var pressStartedTalking: [Seat: Bool] = [:]
    @ObservationIgnored private var translationsInFlight: Set<TranslationKey> = []
    @ObservationIgnored private var pendingSave: Conversation?
    @ObservationIgnored private var saveLoop: Task<Void, Never>?

    private static let seatLanguagesKey = "seatLanguages"

    init() {
        seatLanguages = UserDefaults.standard.data(forKey: Self.seatLanguagesKey)
            .flatMap { try? JSONDecoder().decode(SeatLanguages.self, from: $0) } ?? .initial
    }

    func launch() async {
        do {
            let store = try ConversationStore.open()
            self.store = store
            if let restored = try await store.mostRecent() {
                conversation = restored
            }
        } catch {
            notice = Notice(seat: .near, message: "Couldn't open saved conversations: \(error.localizedDescription)")
        }
        await readiness.refresh(for: seatLanguages.all)
        if readiness.report.isReadyOffline {
            prepareAllSeats()
            scheduleTranslations()
        }
    }

    // MARK: Seats

    func setLanguage(_ language: LanguageID, for seat: Seat) {
        guard seatLanguages[seat] != language else { return }
        seatLanguages[seat] = language
        if let data = try? JSONEncoder().encode(seatLanguages) {
            UserDefaults.standard.set(data, forKey: Self.seatLanguagesKey)
        }
        discardPrepared(seat)
        Task {
            await readiness.refresh(for: seatLanguages.all)
            guard readiness.report.isReadyOffline else { return }
            prepare(seat)
            scheduleTranslations()
        }
    }

    /// Call after downloads finish so new language packs are picked up.
    func readinessChanged() {
        guard readiness.report.isReadyOffline else { return }
        translator.reset()
        failedTranslations.removeAll()
        prepareAllSeats()
        scheduleTranslations()
    }

    // MARK: Talking

    func pressBegan(_ seat: Seat) {
        let event = HoldToTalk.pressEvent(for: seat, in: talk)
        pressStartedTalking[seat] = event == .start(seat) && talk == .idle
        send(event)
    }

    func pressEnded(_ seat: Seat, heldFor: Duration) {
        let started = pressStartedTalking.removeValue(forKey: seat) ?? false
        if let event = HoldToTalk.releaseEvent(for: seat, pressStartedTalking: started, heldFor: heldFor) {
            send(event)
        }
    }

    /// Single-action path for VoiceOver, Switch Control and keyboards: start, or stop if already talking.
    func toggleTalking(_ seat: Seat) {
        send(HoldToTalk.pressEvent(for: seat, in: talk))
    }

    func enteredBackground() {
        send(.interrupted)
        capture.suspend()
        if let session = active {
            active = nil
            Task { await session.cancel() }
        }
    }

    private func send(_ event: TalkEvent) {
        let (next, effect) = talk.reduce(event)
        talk = next
        switch effect {
        case .beginCapture(let seat): beginCapture(seat)
        case .endCapture(let seat): endCapture(seat)
        case nil: break
        }
    }

    private func beginCapture(_ seat: Seat) {
        notice = nil
        liveText = ""
        Task {
            do {
                let session = try await takePrepared(seat)
                guard talk.activeSeat == seat else {
                    await session.cancel()
                    return
                }
                session.onLiveText = { [weak self] text in self?.liveText = text }
                try capture.start(format: session.audioFormat, sink: session.input)
                active = session
                send(.captureReady)
            } catch {
                send(.captureFailed)
                notice = Notice(seat: seat, message: "Couldn't start listening: \(error.localizedDescription)")
                prepare(seat)
            }
        }
    }

    private func endCapture(_ seat: Seat) {
        capture.stop()
        guard let session = active else { return send(.captureFailed) }
        active = nil
        Task {
            defer { prepare(seat) }
            do {
                let text = try await session.finish().trimmingCharacters(in: .whitespacesAndNewlines)
                send(.finished)
                liveText = ""
                guard !text.isEmpty else {
                    notice = Notice(seat: seat, message: session.language.info.prompts.didNotCatch)
                    return
                }
                record(Utterance(seat: seat, sourceLanguage: session.language, sourceText: text, spokenAt: .now))
            } catch {
                send(.captureFailed)
                notice = Notice(seat: seat, message: "Recognition failed: \(error.localizedDescription)")
            }
        }
    }

    private func record(_ utterance: Utterance) {
        conversation.append(utterance)
        save()
        scheduleTranslations()
    }

    // MARK: Recognizer warm-up

    private func prepareAllSeats() {
        Seat.allCases.forEach(prepare)
    }

    private func prepare(_ seat: Seat) {
        let language = seatLanguages[seat]
        if prepared[seat]?.language == language { return }
        discardPrepared(seat)
        prepared[seat] = (language, Task { try await TranscriptionSession.prepare(language) })
    }

    private func takePrepared(_ seat: Seat) async throws -> TranscriptionSession {
        let language = seatLanguages[seat]
        let entry = prepared.removeValue(forKey: seat)
        if let entry, entry.language == language {
            return try await entry.session.value
        }
        if let entry { release(entry.session) }
        return try await TranscriptionSession.prepare(language)
    }

    private func discardPrepared(_ seat: Seat) {
        if let entry = prepared.removeValue(forKey: seat) {
            release(entry.session)
        }
    }

    private func release(_ pending: Task<TranscriptionSession, Error>) {
        Task { try? await pending.value.cancel() }
    }

    // MARK: Translation

    /// Fills every missing translation for the languages currently seated. Because it works from the
    /// transcript rather than a queue, switching a seat's language simply backfills the new language.
    private func scheduleTranslations() {
        let targets = Set(seatLanguages.all)
        let jobs = conversation.missingTranslations(into: targets)
            .filter { !translationsInFlight.contains($0.key) && !failedTranslations.contains($0.key) }
        for job in jobs {
            translationsInFlight.insert(job.key)
            Task {
                defer { translationsInFlight.remove(job.key) }
                do {
                    let result = try await translator.translate(job)
                    guard conversation.record(result, for: job.key) else { return }
                    save()
                    announceIfNeeded(job, result)
                } catch {
                    failedTranslations.insert(job.key)
                }
            }
        }
    }

    /// VoiceOver users hold the near seat, so read out what the other person just said.
    private func announceIfNeeded(_ job: TranslationJob, _ result: TranslationResult) {
        guard job.target == seatLanguages.near,
              conversation.utterances.last(where: { $0.seat == .far })?.id == job.key.utteranceID
        else { return }
        AccessibilityNotification.Announcement(result.text).post()
    }

    // MARK: Persistence

    func startNewConversation() {
        conversation = Conversation(createdAt: .now)
        failedTranslations.removeAll()
        notice = nil
    }

    func eraseAllConversations() async {
        pendingSave = nil
        await saveLoop?.value
        do {
            try ConversationStore.eraseAll()
            store = try ConversationStore.open()
            startNewConversation()
        } catch {
            notice = Notice(seat: .near, message: "Couldn't erase conversations: \(error.localizedDescription)")
        }
    }

    /// Saves the newest snapshot; snapshots made while a write is running collapse into one follow-up write.
    private func save() {
        guard !conversation.utterances.isEmpty else { return }
        pendingSave = conversation
        guard saveLoop == nil, let store else { return }
        saveLoop = Task {
            while let snapshot = pendingSave {
                pendingSave = nil
                do {
                    try await store.save(snapshot)
                } catch {
                    notice = Notice(seat: .near, message: "Couldn't save conversation: \(error.localizedDescription)")
                }
            }
            saveLoop = nil
        }
    }
}
