import Foundation
import Observation
import RelayCore
import SwiftUI

/// Single source of truth for the conversation screen: seats, listening, and the transcript.
@MainActor
@Observable
final class AppModel {
    private(set) var seatLanguages: SeatLanguages
    private(set) var settings: AppSettings
    /// Saved conversations, newest first; filled by `loadHistory()` when the history screen opens.
    private(set) var history: [Conversation] = []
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
    @ObservationIgnored private let speakerTagger = SpeakerTagger()

    /// After this, a translation still running shows as failed; it replaces the failure if it lands later.
    private static let translationPatience: Duration = .seconds(10)
    private static let seatLanguagesKey = "seatLanguages"
    private static let settingsKey = "settings"

    init() {
        seatLanguages = UserDefaults.standard.data(forKey: Self.seatLanguagesKey)
            .flatMap { try? JSONDecoder().decode(SeatLanguages.self, from: $0) } ?? .initial
        settings = UserDefaults.standard.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
        listener.onUtterance = { [weak self] heard in self?.heard(heard) }
        listener.onError = { [weak self] message in self?.notice = message }
        speakerTagger.onTags = { [weak self] tags in self?.tagged(tags) }
        readiness.onBecameReady = { [weak self] in self?.readinessChanged() }
    }

    func launch() async {
        do {
            let store = try ConversationStore.open()
            self.store = store
            try await store.purge(settings.retention, now: .now)
            if let restored = try await store.mostRecent() {
                replaceConversation(with: restored)
            }
        } catch {
            notice = "Couldn't open saved conversations: \(error.localizedDescription)"
        }
        await readiness.refresh(for: seatLanguages.all)
        listener.prepareDetector()
        speakerTagger.prepare()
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
        speakerTagger.prepare()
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
        Task {
            await readiness.refresh(for: seatLanguages.all)
            await purgeExpired()
        }
    }

    func enteredBackground() {
        listener.stop()
    }

    private func heard(_ heard: ListeningController.Heard) {
        let hypothesis = heard.hypothesis
        let seat = seatLanguages.seat(for: hypothesis.language) ?? .near
        let utterance = Utterance(
            seat: seat, sourceLanguage: hypothesis.language, sourceText: hypothesis.text, spokenAt: .now
        )
        conversation.append(utterance)
        speakerTagger.add(utterance.id, samples: heard.samples)
        save()
        scheduleTranslations()
    }

    private func tagged(_ tags: [UUID: Int]) {
        conversation.setSpeakers(tags)
        save()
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
            let pair = "\(job.source.rawValue)→\(job.target.rawValue)"
            let began = ContinuousClock.now
            let watchdog = Task {
                try await Task.sleep(for: Self.translationPatience)
                Diagnostics.translation.error("\(pair, privacy: .public) still running after 10 s; shown as failed")
                failedTranslations.insert(job.key)
            }
            Task {
                defer {
                    watchdog.cancel()
                    translationsInFlight.remove(job.key)
                }
                do {
                    let result = try await translator.translate(job)
                    Diagnostics.translation.info("\(pair, privacy: .public) done in \(Diagnostics.milliseconds(since: began)) ms")
                    failedTranslations.remove(job.key)
                    guard conversation.record(result, for: job.key) else { return }
                    save()
                    announceIfNeeded(job, result)
                } catch {
                    Diagnostics.translation.error("""
                        \(pair, privacy: .public) failed after \(Diagnostics.milliseconds(since: began)) ms: \
                        \(String(describing: error), privacy: .public)
                        """)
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

    // MARK: Settings

    func setLayout(_ layout: ConversationLayout) {
        settings.layout = layout
        saveSettings()
    }

    func setRetention(_ retention: Retention) {
        settings.retention = retention
        saveSettings()
        Task { await purgeExpired() }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
    }

    // MARK: History

    func loadHistory() async {
        guard let store else { return }
        await flushSaves()
        do {
            history = try await store.all()
        } catch {
            notice = "Couldn't read saved conversations: \(error.localizedDescription)"
        }
    }

    func deleteFromHistory(_ id: UUID) async {
        if id == conversation.id {
            await clearConversation()
        } else {
            try? await store?.delete(id)
        }
        history.removeAll { $0.id == id }
    }

    /// Deletes conversations past the retention period, including the one on screen if it has gone stale.
    private func purgeExpired() async {
        guard let store else { return }
        await flushSaves()
        do {
            let deleted = Set(try await store.purge(settings.retention, now: .now))
            history.removeAll { deleted.contains($0.id) }
            if deleted.contains(conversation.id) {
                replaceConversation()
            }
        } catch {
            notice = "Couldn't apply auto-delete: \(error.localizedDescription)"
        }
    }

    // MARK: Persistence

    /// Starts a fresh conversation; the current one stays in history.
    func startNewConversation() async {
        await flushSaves()
        replaceConversation()
        notice = nil
    }

    /// Wipes the current conversation from the screen and deletes its encrypted file.
    func clearConversation() async {
        let cleared = conversation.id
        await finishSaving()
        replaceConversation()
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
            replaceConversation()
        } catch {
            notice = "Couldn't erase conversations: \(error.localizedDescription)"
        }
    }

    /// Puts `next` on screen with fresh per-conversation state. The old conversation's audio goes with
    /// it; a resumed conversation has none and numbers new voices after its existing ones.
    private func replaceConversation(with next: Conversation = Conversation(createdAt: .now)) {
        conversation = next
        failedTranslations.removeAll()
        speakerTagger.reset(nextNumber: next.nextSpeaker)
    }

    /// Waits until the newest snapshot is on disk.
    private func flushSaves() async {
        await saveLoop?.value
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
