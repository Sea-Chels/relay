import Testing
import RelayCore

@Suite struct FirstLaunchTests {
    @Test func showsOnAFreshInstallUntilFinished() {
        #expect(FirstLaunch.needsWelcome(finished: nil, hasEarlierPreferences: false))
        #expect(FirstLaunch.needsWelcome(finished: false, hasEarlierPreferences: true), "languages picked mid-welcome don't skip it")
        #expect(!FirstLaunch.needsWelcome(finished: true, hasEarlierPreferences: false))
    }

    @Test func anUpgradeSkipsIt() {
        #expect(!FirstLaunch.needsWelcome(finished: nil, hasEarlierPreferences: true))
    }
}
