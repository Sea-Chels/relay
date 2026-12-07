import Foundation
import RelayCore

/// Starts a reinstall fresh: iOS keeps Keychain items after an app is deleted, so without this a
/// reinstalled Relay would still ask for the old PIN (see `FirstLaunch.clearsLeftoverSecrets`).
enum FreshInstall {
    /// Call before anything reads the Keychain or writes app data.
    static func clearLeftoverSecrets() {
        // Read before `Preferences` creates its folder, which would make any install look used.
        let hasAppData = hasAppData()
        let cleared = Preferences.load(Bool.self, .leftoverSecretsCleared)
        guard FirstLaunch.clearsLeftoverSecrets(cleared: cleared, hasAppData: hasAppData) else {
            if cleared == nil { Preferences.save(true, .leftoverSecretsCleared) }
            return
        }
        do {
            try KeychainItem.deleteAll()
            Preferences.save(true, .leftoverSecretsCleared)
            Diagnostics.storage.info("fresh install: cleared leftover keychain items")
        } catch {
            Preferences.save(false, .leftoverSecretsCleared)
            Diagnostics.storage.error("fresh install: couldn't clear leftover keychain items: \(error.localizedDescription)")
        }
    }

    /// Application Support is deleted with the app, so anything in it means this install has run before.
    private static func hasAppData() -> Bool {
        guard let support = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ) else { return false }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: support.path)) ?? []
        return !contents.isEmpty
    }
}
