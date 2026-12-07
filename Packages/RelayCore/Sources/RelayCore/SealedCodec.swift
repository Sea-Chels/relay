import CryptoKit
import Foundation

/// Authenticated encryption for anything Relay writes to disk (AES-256-GCM).
/// The key is supplied by the caller so this stays pure and testable; the app keeps it in the Keychain.
public enum SealedCodec {
    /// Bound into every ciphertext as associated data so files from another format version fail to open.
    static let formatTag = Data("relay.sealed.v1".utf8)

    public static func seal<T: Encodable>(_ value: T, key: SymmetricKey) throws -> Data {
        let plaintext = try JSONEncoder().encode(value)
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: formatTag)
        return try must(box.combined, "AES-GCM combined representation")
    }

    public static func open<T: Decodable>(_ type: T.Type, from data: Data, key: SymmetricKey) throws -> T {
        let box = try AES.GCM.SealedBox(combined: data)
        let plaintext = try AES.GCM.open(box, using: key, authenticating: formatTag)
        return try JSONDecoder().decode(type, from: plaintext)
    }
}
