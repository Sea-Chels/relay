import Foundation

/// Small preferences (the owner's name, seated languages, layout, retention) as files excluded from
/// backups. UserDefaults would copy them into iCloud and computer backups.
enum Preferences {
    enum Key: String {
        case seatLanguages, settings, welcome, leftoverSecretsCleared
    }

    /// Nil when nothing is stored or it can't be read. Picks up values earlier versions kept in
    /// UserDefaults, moving them here and out of there.
    static func load<Value: Decodable>(_ type: Value.Type, _ key: Key) -> Value? {
        do {
            let url = try fileURL(key)
            let data: Data
            if FileManager.default.fileExists(atPath: url.path) {
                data = try Data(contentsOf: url)
            } else if let old = UserDefaults.standard.data(forKey: key.rawValue) {
                try write(old, to: url)
                UserDefaults.standard.removeObject(forKey: key.rawValue)
                data = old
            } else {
                return nil
            }
            return try JSONDecoder().decode(type, from: data)
        } catch {
            Diagnostics.storage.error("couldn't read the \(key.rawValue, privacy: .public) preference: \(error.localizedDescription)")
            return nil
        }
    }

    static func save(_ value: some Encodable, _ key: Key) {
        do {
            try write(JSONEncoder().encode(value), to: fileURL(key))
        } catch {
            Diagnostics.storage.error("couldn't save the \(key.rawValue, privacy: .public) preference: \(error.localizedDescription)")
        }
    }

    // Readable from the first unlock after a restart, like UserDefaults, so an early launch never
    // mistakes a locked file for a missing one and saves defaults over it.
    private static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func fileURL(_ key: Key) throws -> URL {
        var directory = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "Preferences", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        try directory.setResourceValues(excluded)
        return directory.appending(path: "\(key.rawValue).json")
    }
}
