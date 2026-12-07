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
