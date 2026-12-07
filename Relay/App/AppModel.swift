import Foundation
import Observation
import RelayCore
import SwiftUI

/// Single source of truth for the conversation screen: seats, listening, the transcript, and sharing it
/// with other phones.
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
    let link = PeerLink()
    let lock = AppLock()

    @ObservationIgnored private let translator = AppleTranslator()
    @ObservationIgnored private var store: ConversationStore?
    @ObservationIgnored private var translationsInFlight: Set<TranslationKey> = []
    @ObservationIgnored private let saves = SaveQueue()
    @ObservationIgnored private var launched = false
    @ObservationIgnored private var startRequest = StartRequest()
    /// The latest language change's follow-up; a newer change cancels it.
    @ObservationIgnored private var languageChange: Task<Void, Never>?
    /// Timing and loudness of recent messages from every phone, for `CrossTalk`. In memory only.
    @ObservationIgnored private var heardRecords: [CrossTalk.Heard] = []

    /// After this, a translation still running shows as failed; it replaces the failure if it lands later.
    private static let translationPatience: Duration = .seconds(10)
    /// The translation service was back within about five seconds of an install in testing.
    private static let translationRetryPause: Duration = .seconds(3)
    /// Cross-talk copies arrive within seconds of each other; older records only slow the comparison.
    private static let heardRecordLimit = 100

    init() {
        seatLanguages = Preferences.load(SeatLanguages.self, .seatLanguages) ?? .initial
        settings = Preferences.load(AppSettings.self, .settings) ?? AppSettings()
        listener.onUtterance = { [weak self] heard in self?.heard(heard) }
        link.onMessage = { [weak self] message in self?.received(message) }
        link.onPeerConnected = { [weak self] peer in self?.peerConnected(peer) }
        link.onDisconnected = { [weak self] in
            self?.notice = "Disconnected from the shared conversation. It's kept in History."
            self?.relisten()
        }
        link.onGuestLeft = { [weak self] in self?.relisten() }
        link.onJoinFailed = { [weak self] failure in
            self?.notice = switch failure {
            case .notFound: "Couldn't find a conversation with that code nearby."
            case .declined: "The host didn't let you in."
            }
        }
        link.onJoinRequest = { person in
            Announcer.say("\(person.name) wants to join")
        }
        listener.onError = { [weak self] message in self?.notice = message }
        readiness.onBecameReady = { [weak self] in self?.readinessChanged() }
        lock.onErase = { [weak self] in await self?.eraseEverything() }
        saves.onError = { [weak self] message in self?.notice = message }
    }

    func launch() async {
        // Automatic speaker tags were removed; delete their downloaded model from phones that had it.
        ModelStorage.removeRetired(folderName: "SpeakerModel")
        // The language-detection model now ships in the app; delete the copy older builds downloaded.
        ModelStorage.removeRetired(folderName: "SpokenLanguageModel")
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
        scheduleTranslations()
        launched = true
        settleStartRequest()
    }

    var canListen: Bool { readiness.report.isReadyOffline }

    // MARK: Seats

    func setLanguage(_ language: LanguageID, for seat: Seat) {
        guard seatLanguages[seat] != language else { return }
        seatLanguages[seat] = language
        Preferences.save(seatLanguages, .seatLanguages)
        if seat == .near { link.send(.hello(me)) }
        languageChange?.cancel()
        languageChange = Task {
            await readiness.refresh(for: seatLanguages.all)
            guard !Task.isCancelled else { return }
            if canListen {
                listener.restart(languages: activeLanguages)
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
        relisten()
    }

    // MARK: Listening

    func toggleListening() {
        startRequest.cancel()
        notice = nil
        if listener.state == .off {
            guard canListen else { return }
            listener.start(languages: activeLanguages)
        } else {
            listener.stop()
        }
    }

    /// From outside the app: listen as soon as Relay is on screen and unlocked (see `StartRequest`).
    func requestListening() {
        startRequest.request()
        settleStartRequest()
    }

    /// Called whenever something a waiting start request depends on changes.
    func settleStartRequest() {
        let onScreen = launched && UIApplication.shared.applicationState == .active
        let ready = canListen, listening = listener.state != .off
        if startRequest.settle(onScreen: onScreen, locked: lock.isLocked, ready: ready, listening: listening) {
            toggleListening()
        }
    }

    func becameActive() {
        lock.reloadIfNeeded()
        settleStartRequest()
        // Apple's translator refuses work while the app is off screen, which happens when a linked phone
        // receives messages while locked; translate them now that someone can read them.
        failedTranslations.removeAll()
        scheduleTranslations()
        Task {
            await readiness.refresh(for: seatLanguages.all)
            await purgeExpired()
        }
    }

    func enteredBackground() {
        listener.stop()
        lock.lock()
    }

    /// Linked to other phones, each phone listens only for its owner, in their language, and translates
    /// only into it; alone, it does both seats.
    var activeLanguages: [LanguageID] {
        let languages = link.isLinked ? [seatLanguages.near] : seatLanguages.all
        return languages.removingDuplicates()
    }

    private func relisten() {
        if listener.state != .off {
            listener.restart(languages: activeLanguages)
        }
        scheduleTranslations()
    }

    func heard(_ heard: ListeningController.Heard) {
        let hypothesis = heard.hypothesis
        let speakerName = settings.speakerName(linked: link.isLinked)
        let shared = SharedUtterance(
            id: UUID(), phone: link.phone.displayName, speakerName: speakerName,
            language: hypothesis.language, text: hypothesis.text, start: heard.start, end: heard.end, level: heard.level
        )
        record(shared)
        conversation.append(Utterance(
            id: shared.id, seat: seatLanguages.seat(for: hypothesis.language) ?? .near,
            sourceLanguage: hypothesis.language, sourceText: hypothesis.text, spokenAt: heard.end,
            speakerName: shared.speakerName
        ))
        if link.isLinked {
            link.send(.utterance(shared))
            hideCrossTalk()
        }
        save()
        scheduleTranslations()
    }

    // MARK: Sharing

    /// How this phone introduces its owner to the others.
    private var me: Participant {
        Participant(phone: link.phone.displayName, name: settings.name, language: seatLanguages.near)
    }

    /// Starts a shared conversation. It starts fresh, so guests never receive what was said before sharing.
    func hostSharedConversation() async {
        await startNewConversation()
        link.host()
    }

    func joinSharedConversation(code: String) {
        notice = nil
        link.join(code: code)
    }

    /// Leaves or stops sharing; the conversation stays on this phone and in History.
    func stopSharing() {
        if case .hosting = link.role { Diagnostics.link.info("stopped hosting") }
        link.leave()
        relisten()
    }

    private func peerConnected(_ peer: PeerLink.Peer) {
        switch link.role {
        case .hosting:
            link.send(.hello(me), to: [peer])
            for person in link.people {
                link.send(.hello(person), to: [peer])
            }
            let history = conversation.utterances.map(sharedCopy)
            link.send(.conversation(id: conversation.id, createdAt: conversation.createdAt, history: history), to: [peer])
        case .waiting, .guest:
            link.send(.hello(me))
        case .alone, .joining:
            break
        }
        relisten()
    }

    private func received(_ message: PeerMessage) {
        switch message {
        case .hello(let participant):
            Announcer.say("\(participant.name) is in the conversation")
        case .left, .declined:
            break
        case .conversation(let id, let createdAt, let history):
            let now = Date.now
            let history = history.map { $0.onLocalClock(receivedAt: now, allowedDelay: .infinity) }
            Task { await adopt(Conversation(id: id, createdAt: min(createdAt, now)), history: history) }
        case .utterance(let received):
            let shared = received.onLocalClock(receivedAt: .now, allowedDelay: SharedUtterance.deliveryAllowance)
            guard !conversation.contains(shared.id), !heardRecords.contains(where: { $0.id == shared.id }) else { return }
            record(shared)
            conversation.append(utterance(from: shared))
            hideCrossTalk()
            save()
            scheduleTranslations()
        }
    }

    /// A guest takes on the host's conversation; its own previous one stays in History.
    private func adopt(_ shared: Conversation, history: [SharedUtterance]) async {
        await flushSaves()
        var adopted = shared
        for message in history {
            adopted.append(utterance(from: message))
        }
        replaceConversation(with: adopted)
        history.forEach(record)
        save()
        relisten()
    }

    private func utterance(from shared: SharedUtterance) -> Utterance {
        Utterance(
            id: shared.id, seat: shared.phone == link.phone.displayName ? .near : .far,
            sourceLanguage: shared.language, sourceText: shared.text, spokenAt: shared.end,
            speakerName: shared.speakerName
        )
    }

    /// A message as it's shared, with its timing and loudness when this phone still has them.
    private func sharedCopy(of utterance: Utterance) -> SharedUtterance {
        let known = heardRecords.first { $0.id == utterance.id }
        return SharedUtterance(
            id: utterance.id, phone: known?.phone ?? (utterance.seat == .near ? link.phone.displayName : ""),
            speakerName: utterance.speakerName, language: utterance.sourceLanguage, text: utterance.sourceText,
            start: known?.start ?? utterance.spokenAt, end: known?.end ?? utterance.spokenAt,
            level: known?.level ?? AudioMath.silenceDecibels
        )
    }

    private func record(_ shared: SharedUtterance) {
        heardRecords.append(CrossTalk.Heard(shared))
        if heardRecords.count > Self.heardRecordLimit {
            heardRecords.removeFirst(heardRecords.count - Self.heardRecordLimit)
        }
    }

    /// Removes messages that are quieter copies of another phone's message. Every phone runs the same
    /// rule on the same messages, so all of them hide the same copies.
    private func hideCrossTalk() {
        let hidden = CrossTalk.duplicates(in: heardRecords).filter(conversation.contains)
        guard !hidden.isEmpty else { return }
        Diagnostics.link.info("hid \(hidden.count) cross-talk copies")
        conversation.remove(hidden)
    }

    // MARK: Translation

    /// Fills every missing translation for the languages currently seated. Because it works from the
    /// transcript rather than a queue, switching a seat's language simply backfills the new language.
    private func scheduleTranslations() {
        let targets = Set(activeLanguages)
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
                    // A failure is usually iOS's translation service restarting (after an install, say): its
                    // sessions die with it, so retry once on fresh ones.
                    let result = try await Retry.once(after: Self.translationRetryPause, prepare: {
                        Diagnostics.translation.info("\(pair, privacy: .public) failed once; retrying")
                        translator.reset()
                    }) {
                        try await translator.translate(job)
                    }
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
        Announcer.say(result.text)
    }

    // MARK: Settings

    func setLayout(_ layout: ConversationLayout) {
        settings.layout = layout
        saveSettings()
    }

    func setName(_ name: String) {
        let cleaned = AppSettings.cleanName(name)
        guard cleaned != settings.name else { return }
        settings.name = cleaned
        saveSettings()
        link.send(.hello(me))
    }

    func setRetention(_ retention: Retention) {
        settings.retention = retention
        saveSettings()
        Task { await purgeExpired() }
    }

    private func saveSettings() {
        Preferences.save(settings, .settings)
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

    /// The row stays in History when the file couldn't be deleted.
    func deleteFromHistory(_ id: UUID) async throws {
        if id == conversation.id {
            try await discardCurrent()
        } else {
            try await store?.delete(id)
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
        notice = nil
        do {
            try await discardCurrent()
        } catch {
            notice = "Couldn't delete the saved conversation: \(error.localizedDescription)"
        }
    }

    /// Starts a fresh conversation, then deletes the old one's file.
    private func discardCurrent() async throws {
        let cleared = conversation.id
        await finishSaving()
        replaceConversation()
        try await store?.delete(cleared)
    }

    /// False, with a notice saying why, when erasing failed.
    @discardableResult
    func eraseAllConversations() async -> Bool {
        await finishSaving()
        do {
            try ConversationStore.eraseAll()
            store = try ConversationStore.open()
            replaceConversation()
            history = []
            return true
        } catch {
            notice = "Couldn't erase conversations: \(error.localizedDescription)"
            return false
        }
    }

    /// The kill switch: also leaves any shared conversation and stops listening, so nothing from before
    /// the erase can arrive afterward. Shows no notice when it worked, so the app looks the same as
    /// always; a failure stays on screen, because believing an erase worked when it didn't is worse.
    private func eraseEverything() async {
        listener.discard()
        link.leave()
        if await eraseAllConversations() {
            notice = nil
        }
    }

    /// Puts `next` on screen with fresh per-conversation state.
    private func replaceConversation(with next: Conversation = Conversation(createdAt: .now)) {
        conversation = next
        failedTranslations.removeAll()
        heardRecords = []
    }

    func flushSaves() async {
        await saves.flush()
    }

    private func finishSaving() async {
        await saves.cancelPending()
    }

    private func save() {
        guard !conversation.utterances.isEmpty, let store else { return }
        saves.enqueue(conversation, into: store)
    }
}
