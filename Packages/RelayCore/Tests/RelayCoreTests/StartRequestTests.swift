import Testing
import RelayCore

@Suite struct StartRequestTests {
    private func settled(_ request: inout StartRequest, onScreen: Bool = true, locked: Bool = false,
                         ready: Bool = true, listening: Bool = false) -> Bool {
        request.settle(onScreen: onScreen, locked: locked, ready: ready, listening: listening)
    }

    @Test func nothingHappensWithoutARequest() {
        var request = StartRequest()
        let starts = settled(&request)
        #expect(!starts)
    }

    @Test func waitsUntilOnScreenAndUnlockedThenStartsOnce() {
        var request = StartRequest()
        request.request()
        let offScreen = settled(&request, onScreen: false)
        let whileLocked = settled(&request, locked: true)
        #expect(!offScreen && !whileLocked && request.isPending)
        let unlocked = settled(&request)
        let again = settled(&request)
        #expect(unlocked && !again && !request.isPending)
    }

    @Test func isDroppedWhenItNoLongerApplies() {
        var notReady = StartRequest(), alreadyOn = StartRequest()
        notReady.request()
        alreadyOn.request()
        let setupUnfinished = settled(&notReady, ready: false)
        let listening = settled(&alreadyOn, listening: true)
        #expect(!setupUnfinished && !notReady.isPending, "the setup screen shows instead")
        #expect(!listening && !alreadyOn.isPending)
    }

    @Test func theUsersOwnChoiceCancelsIt() {
        var request = StartRequest()
        request.request()
        request.cancel()
        let starts = settled(&request)
        #expect(!starts)
    }
}
