import AVFoundation
import Observation
import RelayCore
@preconcurrency import Speech
@preconcurrency import Translation

/// Checks and fixes everything Relay needs on-device before it can run in airplane mode.
@MainActor
@Observable
final class ReadinessModel {
    private(set) var report = ReadinessReport(requirements: [])
    private(set) var lastError: String?

    func refresh(for languages: [LanguageID]) async {
        var next = ReadinessReport(requirements: Requirement.all(for: languages))
        for requirement in next.requirements {
            next.set(await Self.check(requirement), for: requirement)
        }
        report = next
    }

    func requestMicrophone() async {
        report.set(.working, for: .microphone)
        let granted = await AVAudioApplication.requestRecordPermission()
        report.set(granted ? .ready : .unavailable, for: .microphone)
    }

    func downloadSpeech(_ language: LanguageID) async {
        let requirement = Requirement.speech(language)
        report.set(.working, for: requirement)
        lastError = nil
        do {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.info.speechLocale) else {
                throw TranscriptionError.unsupportedLanguage(language)
            }
            let transcriber = SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: []
            )
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
        } catch {
            lastError = "\(language.info.englishName) speech download failed: \(error.localizedDescription)"
        }
        report.set(await Self.check(requirement), for: requirement)
    }

    /// Translation packs are downloaded by the system sheet (see `SetupView`); this marks progress around it.
    func markWorking(_ requirement: Requirement) {
        report.set(.working, for: requirement)
    }

    func recheck(_ requirement: Requirement) async {
        report.set(await Self.check(requirement), for: requirement)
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
            let installed = await SpeechTranscriber.installedLocales
            let wanted = locale.identifier(.bcp47)
            return installed.contains { $0.identifier(.bcp47) == wanted } ? .ready : .needsAction
        case .translation(let source, let target):
            let status = await LanguageAvailability().status(
                from: source.info.translationLanguage, to: target.info.translationLanguage
            )
            switch status {
            case .installed: return .ready
            case .supported: return .needsAction
            case .unsupported: return .unavailable
            @unknown default: return .unavailable
            }
        }
    }
}
