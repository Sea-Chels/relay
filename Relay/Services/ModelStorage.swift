import Foundation

/// Model folders older builds downloaded into Application Support.
enum ModelStorage {
    /// Deletes models older builds downloaded that nothing uses now.
    static func removeRetiredModels() {
        // Automatic speaker tags were removed; delete their downloaded model from phones that had it.
        removeRetired(folderName: "SpeakerModel")
        // The language-detection model now ships in the app; delete the copy older builds downloaded.
        removeRetired(folderName: "SpokenLanguageModel")
    }

    /// Deletes a model folder the app no longer uses, so a retired feature leaves nothing behind.
    private static func removeRetired(folderName: String) {
        guard let support = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ) else { return }
        let folder = support.appending(path: folderName, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
            Diagnostics.storage.info("removed retired model folder")
        } catch {
            Diagnostics.storage.error("couldn't remove retired model folder: \(error.localizedDescription)")
        }
    }
}
