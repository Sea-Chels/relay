import Testing
import RelayCore

@Suite struct LinkedJoinTests {
    @Test func joinsOnlyWithACodeANameAndNoOtherConversation() {
        #expect(LinkedJoin.decide(code: "K7M2QX", hasName: true, alone: true) == .join("K7M2QX"))
        #expect(LinkedJoin.decide(code: nil, hasName: true, alone: true) == .wait)
        #expect(LinkedJoin.decide(code: "K7M2QX", hasName: false, alone: true) == .wait, "the name is asked first")
    }

    @Test func neverPullsAPhoneOutOfAConversationItsIn() {
        #expect(LinkedJoin.decide(code: "K7M2QX", hasName: true, alone: false) == .refuse)
        #expect(LinkedJoin.decide(code: "K7M2QX", hasName: false, alone: false) == .refuse)
    }
}
