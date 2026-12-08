import CommonCrypto
import CryptoKit
import Foundation

/// What a join code proves, without the code ever being sent. Both phones stretch the code into a key
/// with PBKDF2: the guest's invitation carries a proof made with it instead of the code (any phone
/// pretending to host would otherwise collect codes), and every message between the phones is sealed
/// with it, so a phone without the code can neither read nor forge one, even one in the middle of the link.
/// A code has about 30 bits and is only valid while it's on screen; the stretching makes guessing it
/// from a captured proof take hours rather than seconds.
public struct JoinKey: Sendable {
    /// About 0.16 s on an iPhone 16 Pro (300,000 took 50 ms); done off the main thread.
    public static let iterations: UInt32 = 1_000_000
    static let salt = Data("relay-join-v1".utf8)
    static let nonceLength = 16

    private let proofKey: SymmetricKey
    private let messageKey: SymmetricKey

    public init(code: String) {
        self.init(stretched: Self.stretch(code))
    }

    init(stretched: SymmetricKey) {
        proofKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: stretched, info: Data("proof".utf8), outputByteCount: 32)
        messageKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: stretched, info: Data("messages".utf8), outputByteCount: 32)
    }

    /// The guest's invitation to `host`: a fresh nonce and a proof tied to both phones' link IDs, so it
    /// can't be replayed to another host or by another phone.
    public func invitation(guest: String, host: String) -> Data {
        let nonce = Data((0..<Self.nonceLength).map { _ in UInt8.random(in: .min ... .max) })
        return nonce + Data(proof(nonce: nonce, guest: guest, host: host))
    }

    public func accepts(_ invitation: Data, guest: String, host: String) -> Bool {
        guard invitation.count == Self.nonceLength + SHA256.byteCount else { return false }
        let nonce = invitation.prefix(Self.nonceLength)
        return HMAC<SHA256>.isValidAuthenticationCode(
            invitation.dropFirst(Self.nonceLength), authenticating: Self.proofInput(nonce: nonce, guest: guest, host: host),
            using: proofKey
        )
    }

    public func seal(_ message: Data) throws -> Data {
        try ChaChaPoly.seal(message, using: messageKey).combined
    }

    /// Nil when it wasn't sealed with this key or was changed on the way.
    public func open(_ sealed: Data) -> Data? {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed) else { return nil }
        return try? ChaChaPoly.open(box, using: messageKey)
    }

    private func proof(nonce: Data, guest: String, host: String) -> HMAC<SHA256>.MAC {
        HMAC<SHA256>.authenticationCode(for: Self.proofInput(nonce: nonce, guest: guest, host: host), using: proofKey)
    }

    private static func proofInput(nonce: Data, guest: String, host: String) -> Data {
        // Lengths first, so different splits of the same bytes can't collide.
        var input = Data("relay-invite-v1".utf8)
        for part in [nonce, Data(guest.utf8), Data(host.utf8)] {
            input.append(UInt8(clamping: part.count))
            input.append(part)
        }
        return input
    }

    static func stretch(_ code: String, iterations: UInt32 = iterations) -> SymmetricKey {
        SymmetricKey(data: pbkdf2(Array(code.uppercased().utf8), salt: salt, iterations: iterations))
    }

    static func pbkdf2(_ password: [UInt8], salt: Data, iterations: UInt32) -> [UInt8] {
        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            password.withUnsafeBufferPointer { passwordBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBytes.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) },
                    password.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                    &derived, derived.count
                )
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed with status \(status)")
        return derived
    }
}
