import CryptoKit
import Foundation
import RelayCore

/// Encrypted, on-device-only conversation files. Each file is AES-256-GCM sealed with the Keychain key,
/// written with complete file protection, and excluded from iCloud/iTunes backup.
actor ConversationStore {
    private static let fileExtension = "relay"

    private let directory: URL
    private let key: SymmetricKey

    private init(directory: URL, key: SymmetricKey) {
        self.directory = directory
        self.key = key
    }

    static func open() throws -> ConversationStore {
        let directory = try directoryURL()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var mutableDirectory = directory
        try mutableDirectory.setResourceValues(excluded)
        return ConversationStore(directory: directory, key: try ConversationKeychain.loadOrCreateKey())
    }

    /// Removes the key that encrypts every conversation file, then the files. Key first: once it's gone
    /// the files are unreadable, so even an erase that fails partway leaves nothing that can be opened.
    static func eraseAll() throws {
        try ConversationKeychain.deleteKey()
        let directory = try directoryURL()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func save(_ conversation: Conversation) throws {
        let sealed = try SealedCodec.seal(conversation, key: key)
        try sealed.write(to: fileURL(for: conversation.id), options: [.atomic, .completeFileProtection])
    }

    func delete(_ id: UUID) throws {
        let url = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    func mostRecent() throws -> Conversation? {
        let newest = try files().max { lhs, rhs in
            try modificationDate(lhs) < modificationDate(rhs)
        }
        guard let newest else { return nil }
        return try SealedCodec.open(Conversation.self, from: Data(contentsOf: newest), key: key)
    }

    /// Every saved conversation, newest activity first. A file that won't open is skipped, not fatal.
    func all() throws -> [Conversation] {
        try files().compactMap { url in
            do {
                return try SealedCodec.open(Conversation.self, from: Data(contentsOf: url), key: key)
            } catch {
                Diagnostics.storage.error("skipped unreadable conversation file: \(error.localizedDescription)")
                return nil
            }
        }
        .sorted { $0.lastActivity > $1.lastActivity }
    }

    /// Deletes conversations whose last activity is older than `retention` allows; returns their ids.
    @discardableResult
    func purge(_ retention: Retention, now: Date) throws -> [UUID] {
        let expired = try all().filter { retention.isExpired(lastActivity: $0.lastActivity, now: now) }.map(\.id)
        for id in expired {
            try delete(id)
        }
        if !expired.isEmpty {
            Diagnostics.storage.info("auto-deleted \(expired.count) conversations")
        }
        return expired
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        ).filter { $0.pathExtension == Self.fileExtension }
    }

    private func modificationDate(_ url: URL) throws -> Date {
        try must(url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, "modification date of \(url.lastPathComponent)")
    }

    private func fileURL(for id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).\(Self.fileExtension)")
    }

    private static func directoryURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "Conversations", directoryHint: .isDirectory)
    }
}
