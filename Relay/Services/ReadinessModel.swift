import AVFoundation
import Observation
import RelayCore
@preconcurrency import Speech
@preconcurrency import Translation

/// Checks and fetches everything Relay needs on-device before it can run in airplane mode.
/// Downloads are owned here, not by a screen, so they keep going when the user navigates away.
@MainActor
@Observable
final class ReadinessModel {
    private(set) var report = ReadinessReport(requirements: [])
    private(set) var lastError: String?
    /// Drives `.translationTask`, which shows Apple's download prompt for one language pair at a time.
    private(set) var translationPrompt: TranslationSession.Configuration?

    /// Called whenever a requirement becomes ready, so the app can pick up new models.
    @ObservationIgnored var onBecameReady: (() -> Void)?

    @ObservationIgnored private var languages: [LanguageID] = []
    @ObservationIgnored private var inProgress: Set<Requirement> = []
    @ObservationIgnored private var translationQueue: [Requirement] = []
    @ObservationIgnored private var promptedTranslation: Requirement?
    /// Counts refreshes started: one that finishes after a newer one began is thrown away.
    @ObservationIgnored private var refreshes = 0
    @ObservationIgnored private var newestRefresh: Task<Void, Never>?

    private static let progressPollInterval: Duration = .milliseconds(500)
    private static let translationPollInterval: Duration = .seconds(2)
    private static let translationWatchLimit: Duration = .seconds(15 * 60)
    /// Pauses before asking again whether a pack that read as missing is really missing. The service
    /// was back within about five seconds of an install in testing.
    private static let translationRechecks: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]

    /// Returns once the report reflects the newest refresh, even if a later call superseded this one,
    /// so callers always read a current report. Checks run side by side: a pack that reads as missing
    /// takes seconds of rechecks to believe.
    func refresh(for languages: [LanguageID]) async {
        self.languages = languages
        refreshes += 1
        let generation = refreshes
        let task = Task {
            let next = await check(languages)
            guard generation == refreshes else { return }
            report = next
        }
        newestRefresh = task
        var awaited = task
        await task.value
        while let newest = newestRefresh, newest != awaited {
            awaited = newest
            await newest.value
        }
    }

    private func check(_ languages: [LanguageID]) async -> ReadinessReport {
        let requirements = Requirement.all(for: languages)
        let checked = await withTaskGroup(of: (Requirement, RequirementStatus).self) { group in
            for requirement in requirements where !inProgress.contains(requirement) {
                group.addTask { (requirement, await Self.check(requirement)) }
            }
            var checked: [Requirement: RequirementStatus] = [:]
            for await (requirement, status) in group { checked[requirement] = status }
            return checked
        }
        var next = ReadinessReport(requirements: requirements)
        for requirement in requirements {
            next.set(checked[requirement] ?? report.status(of: requirement), for: requirement)
        }
        return next
    }

    func isReady(_ language: LanguageID) -> Bool {
        report.missingDownloads(for: language).isEmpty
    }

    func download(_ requirements: [Requirement]) {
        lastError = nil
        for requirement in requirements where report.status(of: requirement) == .needsAction {
            switch requirement {
            case .microphone: requestMicrophone()
            case .speech(let language): downloadSpeech(language)
            case .translation: queueTranslation(requirement)
            }
        }
    }

    func downloadEverything() {
        download(report.requirements)
    }

    func requestMicrophone() {
        guard report.status(of: .microphone) == .needsAction else { return }
        report.set(.working(progress: nil), for: .microphone)
        Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            report.set(granted ? .ready : .unavailable, for: .microphone)
            if granted { onBecameReady?() }
        }
    }

    // MARK: Speech models

    private func downloadSpeech(_ language: LanguageID) {
        let requirement = Requirement.speech(language)
        guard inProgress.insert(requirement).inserted else { return }
        report.set(.working(progress: 0), for: requirement)
        Task {
            defer { inProgress.remove(requirement) }
            do {
                guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.info.speechLocale) else {
                    throw TranscriptionError.unsupportedLanguage(language)
                }
                try await reserve(locale)
                let transcriber = LanguageStream.transcriber(for: locale)
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    let watcher = watchProgress(request.progress, for: requirement)
                    defer { watcher.cancel() }
                    try await request.downloadAndInstall()
                }
            } catch {
                lastError = "\(language.info.englishName) speech download failed: \(error.localizedDescription)"
            }
            await settle(requirement)
        }
    }

    /// Fetches the dictation model that "words to listen for" uses (see `LanguageInfo.wordListUsesDictation`),
    /// for the languages given; nothing happens when it's installed. Optional, so it isn't part of being
    /// ready offline: without it, listening carries on without the word list.
    func prepareWordList(for languages: [LanguageID]) {
        for language in languages where language.info.wordListUsesDictation {
            Task {
                do {
                    guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.info.speechLocale),
                          let request = try await AssetInventory.assetInstallationRequest(
                              supporting: [LanguageStream.dictationTranscriber(for: locale)]
                          )
                    else { return }
                    try await request.downloadAndInstall()
                    Diagnostics.speech.info("\(language.rawValue) dictation model installed for the word list")
                } catch {
                    Diagnostics.speech.error("\(language.rawValue) dictation model download failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// The system caps how many speech locales one app may hold; free a slot from a language no longer seated.
    private func reserve(_ locale: Locale) async throws {
        let reserved = await AssetInventory.reservedLocales
        let wanted = locale.identifier(.bcp47)
        guard !reserved.contains(where: { $0.identifier(.bcp47) == wanted }) else { return }
        if reserved.count >= AssetInventory.maximumReservedLocales {
            let seated = Set(languages.map { $0.info.speechLocale.identifier(.bcp47) })
            if let unused = reserved.first(where: { !seated.contains($0.identifier(.bcp47)) }) {
                await AssetInventory.release(reservedLocale: unused)
            }
        }
        try await AssetInventory.reserve(locale: locale)
    }

    // Progress has no async stream; poll it only while this one download runs.
    private func watchProgress(_ progress: Progress, for requirement: Requirement) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                report.set(.working(progress: progress.fractionCompleted), for: requirement)
                try? await Task.sleep(for: Self.progressPollInterval)
            }
        }
    }

    // MARK: Translation packs

    private func queueTranslation(_ requirement: Requirement) {
        guard inProgress.insert(requirement).inserted else { return }
        report.set(.working(progress: nil), for: requirement)
        translationQueue.append(requirement)
        showNextTranslationPrompt()
    }

    private func showNextTranslationPrompt() {
        guard promptedTranslation == nil, !translationQueue.isEmpty else { return }
        let next = translationQueue.removeFirst()
        guard case .translation(let source, let target) = next else { return }
        promptedTranslation = next
        translationPrompt = TranslationSession.Configuration(
            source: source.info.translationLanguage, target: target.info.translationLanguage
        )
    }

    /// Called by the view hosting `.translationTask` once Apple's prompt is dismissed.
    func translationPromptFinished(accepted: Bool) {
        translationPrompt = nil
        guard let requirement = promptedTranslation else { return }
        promptedTranslation = nil
        if accepted {
            watchTranslation(requirement)
        } else {
            inProgress.remove(requirement)
            report.set(.needsAction, for: requirement)
        }
        showNextTranslationPrompt()
    }

    /// The system keeps downloading after its prompt closes; check until the pack is installed.
    private func watchTranslation(_ requirement: Requirement) {
        Task {
            let deadline = ContinuousClock.now + Self.translationWatchLimit
            while ContinuousClock.now < deadline, await Self.check(requirement) != .ready {
                try? await Task.sleep(for: Self.translationPollInterval)
            }
            inProgress.remove(requirement)
            await settle(requirement)
            // Downloading one direction usually brings the reverse with it.
            for other in report.requirements where other != requirement && !inProgress.contains(other) {
                if case .translation = other { await settle(other) }
            }
        }
    }

    private func settle(_ requirement: Requirement) async {
        let status = await Self.check(requirement)
        let becameReady = status == .ready && report.status(of: requirement) != .ready
        report.set(status, for: requirement)
        if becameReady { onBecameReady?() }
    }

    private static func check(_ requirement: Requirement) async -> RequirementStatus {
        switch requirement {
        case .microphone:
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .ready
            case .undetermined: return .needsAction
            case .denied: return .unavailable
            @unknown default: return .unavailable
            }
        case .speech(let language):
            guard SpeechTranscriber.isAvailable,
                  let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.info.speechLocale)
            else { return .unavailable }
            switch await AssetInventory.status(forModules: [LanguageStream.transcriber(for: locale)]) {
            case .installed: return .ready
            case .downloading: return .working(progress: nil)
            case .supported: return .needsAction
            case .unsupported: return .unavailable
            @unknown default: return .unavailable
            }
        case .translation(let source, let target):
            switch await translationStatus(from: source, to: target) {
            case .installed: return .ready
            case .supported: return .needsAction
            case .unsupported: return .unavailable
            @unknown default: return .unavailable
            }
        }
    }

    /// iOS's translation service restarts when Relay is installed or updated, and while it does, every
    /// pack reads as not installed. Ask again before believing a pack is missing, so nobody is sent to
    /// download packs they already have.
    private static func translationStatus(from source: LanguageID, to target: LanguageID) async -> LanguageAvailability.Status {
        var status = LanguageAvailability.Status.unsupported
        for attempt in 0...translationRechecks.count {
            status = await LanguageAvailability().status(
                from: source.info.translationLanguage, to: target.info.translationLanguage
            )
            guard status != .installed, attempt < translationRechecks.count else { break }
            try? await Task.sleep(for: translationRechecks[attempt])
        }
        if status != .installed {
            Diagnostics.translation.info("\(source.rawValue, privacy: .public)→\(target.rawValue, privacy: .public) pack reads as not installed")
        }
        return status
    }
}
