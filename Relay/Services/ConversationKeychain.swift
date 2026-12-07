import CryptoKit
import Foundation

/// The single key that encrypts conversation files, kept in the Keychain (see `KeychainItem`).
enum ConversationKeychain {
    private static let item = KeychainItem(service: "com.seachels.relay.conversation-key")

    static func loadOrCreateKey() throws -> SymmetricKey {
        if let data = try item.read() {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        try item.write(key.withUnsafeBytes { Data($0) })
        return key
    }

    /// Deleting the key makes every existing conversation file permanently unreadable.
    static func deleteKey() throws {
        try item.delete()
    }
}
