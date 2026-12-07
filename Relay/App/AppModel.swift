import Foundation
import Observation
import RelayCore
import SwiftUI

/// Single source of truth for the conversation screen: seats, listening, and the transcript.
@MainActor
@Observable
final class AppModel {
    private(set) var seatLanguages: SeatLanguages
    private(set) var conversation = Conversation(createdAt: .now)
    private(set) var failedTranslations: Set<TranslationKey> = []
    private(set) var notice: String?
    let readiness = ReadinessModel()
    let listener = ListeningController()

    @ObservationIgnored private let translator = AppleTranslator()
    @ObservationIgnored private var store: ConversationStore?
    @ObservationIgnored private var translationsInFlight: Set<TranslationKey> = []
    @ObservationIgnored private var pendingSave: Conversation?
    @ObservationIgnored private var saveLoop: Task<Void, Never>?

    private static let seatLanguagesKey = "seatLanguages"

    init() {
        seatLanguages = UserDefaults.standard.data(forKey: Self.seatLanguagesKey)
            .flatMap { try? JSONDecoder().decode(SeatLanguages.self, from: $0) } ?? .initial
        listener.onUtterance = { [weak self] hypothesis in self?.heard(hypothesis) }
        listener.onError = { [weak self] message in self?.notice = message }
        readiness.onBecameReady = { [weak self] in self?.readinessChanged() }
    }

    func launch() async {
        do {
            let store = try ConversationStore.open()
            self.store = store
            if let restored = try await store.mostRecent() {
                conversation = restored
            }
        } catch {
            notice = "Couldn't open saved conversations: \(error.localizedDescription)"
        }
        await readiness.refresh(for: seatLanguages.all)
        scheduleTranslations()
    }

    var canListen: Bool { readiness.report.isReadyOffline }

    // MARK: Seats

    func setLanguage(_ language: LanguageID, for seat: Seat) {
        guard seatLanguages[seat] != language else { return }
        seatLanguages[seat] = language
        if let data = try? JSONEncoder().encode(seatLanguages) {
            UserDefaults.standard.set(data, forKey: Self.seatLanguagesKey)
        }
        Task {
            await readiness.refresh(for: seatLanguages.all)
            if canListen {
                listener.restart(languages: seatLanguages.all)
            } else {
                listener.stop()
            }
            scheduleTranslations()
        }
    }

    /// New models or permissions landed: drop cached sessions, retry failures, and listen with the new set.
    private func readinessChanged() {
        translator.reset()
        failedTranslations.removeAll()
        scheduleTranslations()
        if listener.state != .off {
            listener.restart(languages: seatLanguages.all)
        }
    }

    // MARK: Listening

    func toggleListening() {
        notice = nil
        if listener.state == .off {
            guard canListen else { return }
            listener.start(languages: seatLanguages.all)
        } else {
            listener.stop()
        }
    }

    func becameActive() {
        Task { await readiness.refresh(for: seatLanguages.all) }
    }

    func enteredBackground() {
        listener.stop()
    }

    private func heard(_ hypothesis: Hypothesis) {
        let seat = seatLanguages.seat(for: hypothesis.language) ?? .near
        conversation.append(Utterance(
            seat: seat, sourceLanguage: hypothesis.language, sourceText: hypothesis.text, spokenAt: .now
        ))
        save()
        scheduleTranslations()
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

    /// Wipes the current conversation from the screen and deletes its encrypted file.
    func clearConversation() async {
        let cleared = conversation.id
        await finishSaving()
        conversation = Conversation(createdAt: .now)
        failedTranslations.removeAll()
        notice = nil
        do {
            try await store?.delete(cleared)
        } catch {
            notice = "Couldn't delete the saved conversation: \(error.localizedDescription)"
        }
    }

    func eraseAllConversations() async {
        await finishSaving()
        do {
            try ConversationStore.eraseAll()
            store = try ConversationStore.open()
            conversation = Conversation(createdAt: .now)
            failedTranslations.removeAll()
        } catch {
            notice = "Couldn't erase conversations: \(error.localizedDescription)"
        }
    }

    /// Drops any queued snapshot and waits for a write already running, so nothing is re-saved after a delete.
    private func finishSaving() async {
        pendingSave = nil
        await saveLoop?.value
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
                    notice = "Couldn't save conversation: \(error.localizedDescription)"
                }
            }
            saveLoop = nil
        }
    }
}
