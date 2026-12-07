import ArgmaxCore
import Foundation
import RelayCore
import SpeakerKit

/// SpeakerKit's pyannote models, run on this phone, find where each voice talks in a stretch of audio.
/// Fetched once from Hugging Face (about 11 MB, no user data sent) into Application Support, excluded
/// from backup; offline after that.
actor SpeakerTagModel {
    private static let storage = ModelStorage(folderName: "SpeakerModel", markerName: "speakerkit.installed")

    private let kit: SpeakerKit

    private init(kit: SpeakerKit) {
        self.kit = kit
    }

    static func isInstalled() -> Bool {
        storage.isInstalled
    }

    /// Downloads the models, then loads them once to prove they work before marking them installed.
    @concurrent
    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let config = PyannoteConfig(downloadBase: try storage.directory().path, download: false, load: false, verbose: false)
        let kit = try await SpeakerKit(config)
        // Off while constructing, or SpeakerKit downloads there with no progress; the downloader reads
        // the same flag, so it must be on before the download below.
        config.download = true
        let models = try must(kit.diarizer as? ModelManager, "SpeakerKit model manager")
        try await models.downloadModels { progress($0.fractionCompleted) }
        try await models.loadModels()
        try storage.markInstalled(try must(models.modelPath, "SpeakerKit model folder"))
    }

    @concurrent
    static func load() async throws -> SpeakerTagModel {
        let kit = try await SpeakerKit(PyannoteConfig(
            modelFolder: try storage.installedFolder().path, download: false, load: true, verbose: false
        ))
        return SpeakerTagModel(kit: kit)
    }

    /// Where each voice talks in `audio` (16 kHz mono). Voice numbers are this call's own.
    func speakers(in audio: [Float]) async throws -> [SpeakerSpan] {
        let result = try await kit.diarize(audioArray: audio, options: PyannoteDiarizationOptions())
        return result.segments.compactMap { segment in
            segment.speaker.speakerId.map {
                SpeakerSpan(speaker: $0, start: TimeInterval(segment.startTime), end: TimeInterval(segment.endTime))
            }
        }
    }
}
