import Foundation

/// Where a downloaded model lives: its own folder in Application Support, excluded from backup. A marker
/// file, written only after a complete download, holds the model folder relative to that folder,
/// because the app container's absolute path changes between installs.
struct ModelStorage: Sendable {
    enum InstallError: Error {
        case modelFolderMissing, modelOutsideStorage
    }

    let folderName: String
    let markerName: String

    var isInstalled: Bool {
        (try? installedFolder()) != nil
    }

    func directory() throws -> URL {
        var directory = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: folderName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        try directory.setResourceValues(excluded)
        return directory
    }

    func installedFolder() throws -> URL {
        let storage = try directory()
        let relative = try String(contentsOf: marker(in: storage), encoding: .utf8)
        let folder = storage.appending(path: relative, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { throw InstallError.modelFolderMissing }
        return folder
    }

    func markInstalled(_ folder: URL) throws {
        let storage = try directory()
        let base = storage.resolvingSymlinksInPath().path + "/"
        let path = folder.resolvingSymlinksInPath().path
        guard path.hasPrefix(base) else { throw InstallError.modelOutsideStorage }
        try Data(String(path.dropFirst(base.count)).utf8).write(to: marker(in: storage), options: .atomic)
    }

    /// Deletes a model folder the app no longer uses, so a retired feature leaves nothing behind.
    static func removeRetired(folderName: String) {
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

    private func marker(in storage: URL) -> URL {
        storage.appending(path: markerName)
    }
}
