import Testing
import RelayCore

@Suite struct MicSetupTests {
    @Test func linkedPrefersTheWornMic() {
        let setup = MicSetup.choose(readAloud: [.near], linked: true)
        #expect(setup == MicSetup(readsAloud: true, prefersWornMic: true))
        #expect(setup.input(among: [.builtIn, .worn]) == .worn)
        #expect(setup.input(among: [.builtIn]) == .builtIn)
    }

    /// Choosing the phone's mic with AirPods connected would also take the sound off the AirPods.
    @Test func aloneLeavesTheMicToIOS() {
        let setup = MicSetup.choose(readAloud: [.far], linked: false)
        #expect(setup == MicSetup(readsAloud: true, prefersWornMic: false))
        #expect(setup.input(among: [.worn, .builtIn]) == nil)
    }

    @Test func linkedIgnoresTheFarSeatsReadAloud() {
        #expect(ReadAloud.seats([.near, .far], linked: true) == [.near])
        #expect(ReadAloud.seats([.far], linked: false) == [.far])
        #expect(!MicSetup.choose(readAloud: [.far], linked: true).readsAloud)
        #expect(!MicSetup.choose(readAloud: [], linked: false).readsAloud)
    }

    @Test func cancelsEchoOnlyWhenTheRoomHearsTheVoice() {
        let reading = MicSetup(readsAloud: true)
        #expect(reading.cancelsEcho(output: [.room]))
        #expect(!reading.cancelsEcho(output: [.headphones]))
        #expect(reading.cancelsEcho(output: [.headphones, .room]))
        #expect(reading.cancelsEcho(output: []))
        #expect(!MicSetup().cancelsEcho(output: [.room]))
    }
}

@Suite struct MicPickTests {
    @Test func aPickedMicWins() {
        #expect(MicSetup(picked: .worn).input(among: [.builtIn, .worn]) == .worn)
        #expect(MicSetup(picked: .worn).allowsWornMic)
        #expect(MicSetup(prefersWornMic: true, picked: .builtIn).input(among: [.builtIn, .worn]) == .builtIn)
    }

    /// Alone, the phone's mic is iOS's own choice; asking for it would take the sound off the AirPods.
    @Test func pickingThePhoneMicAloneLeavesItToIOS() {
        #expect(MicSetup(picked: .builtIn).input(among: [.builtIn, .worn]) == nil)
        #expect(!MicSetup(picked: .builtIn).allowsWornMic)
    }

    @Test func aPickedMicThatsGoneFallsBack() {
        #expect(MicSetup(prefersWornMic: true, picked: .worn).input(among: [.builtIn]) == .builtIn)
        #expect(MicSetup(picked: .worn).input(among: [.builtIn]) == nil)
    }

    @Test func offersAWornMicWithHeadphones() {
        #expect(MicSetup.options(inputs: [.builtIn], output: [.headphones]) == [.builtIn, .worn])
        #expect(MicSetup.options(inputs: [.builtIn, .worn], output: [.room]) == [.builtIn, .worn])
        #expect(MicSetup.options(inputs: [.builtIn], output: [.room]) == [.builtIn])
    }

    @Test func swipesRotate() {
        #expect(MicSetup.next(after: .builtIn, among: [.builtIn, .worn]) == .worn)
        #expect(MicSetup.next(after: .worn, among: [.builtIn, .worn]) == .builtIn)
        #expect(MicSetup.next(after: .other, among: [.builtIn, .worn]) == .builtIn)
        #expect(MicSetup.next(after: .builtIn, among: [.builtIn]) == nil)
    }
}

@Suite struct MicSwipeTests {
    @Test func aSidewaysSwipeSwitchesTheMic() {
        var press = MicPress()
        _ = press.pressed()
        press.moved(dx: -60, dy: 10)
        #expect(press.heldLongEnough() == nil)
        let action = press.released()
        #expect(action == .switchMic)
    }

    @Test func wobblesAndUpDownMovesStayTaps() {
        var press = MicPress()
        _ = press.pressed()
        press.moved(dx: 12, dy: 4)
        press.moved(dx: 50, dy: 80)
        let action = press.released()
        #expect(action == .toggle)
    }

    @Test func aHoldIsNotTurnedIntoASwipe() {
        var press = MicPress()
        _ = press.pressed()
        _ = press.heldLongEnough()
        press.moved(dx: 90, dy: 0)
        let action = press.released()
        #expect(action == .endHold)
    }

    @Test func aNewPressForgetsTheLastSwipe() {
        var press = MicPress()
        _ = press.pressed()
        press.moved(dx: 60, dy: 0)
        _ = press.released()
        _ = press.pressed()
        let action = press.released()
        #expect(action == .toggle)
    }
}
