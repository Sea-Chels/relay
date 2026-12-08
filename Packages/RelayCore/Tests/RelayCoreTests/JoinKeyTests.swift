import Foundation
import Testing
@testable import RelayCore

@Suite struct JoinKeyTests {
    private static func fast(_ code: String) -> JoinKey {
        JoinKey(stretched: JoinKey.stretch(code, iterations: 1_000))
    }

    @Test func theRightCodeIsAccepted() {
        let guest = Self.fast("K7M2QX"), host = Self.fast("K7M2QX")
        let invitation = guest.invitation(guest: "AAAA1111", host: "BBBB2222")
        #expect(host.accepts(invitation, guest: "AAAA1111", host: "BBBB2222"))
        #expect(!invitation.contains(Data("K7M2QX".utf8)), "the code itself is never sent")
    }

    @Test func aWrongCodeOrAnotherPhoneIsRefused() {
        let invitation = Self.fast("K7M2QX").invitation(guest: "AAAA1111", host: "BBBB2222")
        #expect(!Self.fast("K7M2QY").accepts(invitation, guest: "AAAA1111", host: "BBBB2222"))
        let host = Self.fast("K7M2QX")
        #expect(!host.accepts(invitation, guest: "CCCC3333", host: "BBBB2222"), "replayed by another phone")
        #expect(!host.accepts(invitation, guest: "AAAA1111", host: "DDDD4444"), "replayed to another host")
        #expect(!host.accepts(Data("K7M2QX".utf8), guest: "AAAA1111", host: "BBBB2222"), "an old plain code")
        var tampered = invitation
        tampered[tampered.count - 1] ^= 1
        #expect(!host.accepts(tampered, guest: "AAAA1111", host: "BBBB2222"))
    }

    @Test func invitationsAreFreshEachTime() {
        let key = Self.fast("K7M2QX")
        #expect(key.invitation(guest: "A", host: "B") != key.invitation(guest: "A", host: "B"))
    }

    @Test func messagesOpenOnlyWithTheSameCode() throws {
        let message = Data("{\"utterance\":\"hello\"}".utf8)
        let sealed = try Self.fast("K7M2QX").seal(message)
        #expect(Self.fast("K7M2QX").open(sealed) == message)
        #expect(Self.fast("K7M2QY").open(sealed) == nil)
        #expect(!sealed.contains(Data("hello".utf8)))
        var tampered = sealed
        tampered[20] ^= 1
        #expect(Self.fast("K7M2QX").open(tampered) == nil)
        #expect(Self.fast("K7M2QX").open(message) == nil, "an unsealed message is dropped")
    }

    @Test func codesMatchWhateverTheCase() {
        #expect(JoinKey.stretch("k7m2qx", iterations: 1_000) == JoinKey.stretch("K7M2QX", iterations: 1_000))
    }

    @Test func stretchingIsTheStandardPBKDF2() {
        // RFC 7914 §11 PBKDF2-HMAC-SHA256 vector: P="passwd", S="salt", c=1, first 8 bytes.
        let derived = JoinKey.pbkdf2(Array("passwd".utf8), salt: Data("salt".utf8), iterations: 1)
        #expect(derived.prefix(8).map { String(format: "%02x", $0) }.joined() == "55ac046e56e3089f")
    }
}
