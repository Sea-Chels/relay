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

@Suite struct LeftoverSecretsTests {
    @Test func aFreshInstallClearsLeftoverSecrets() {
        #expect(FirstLaunch.clearsLeftoverSecrets(cleared: nil, hasAppData: false))
    }

    @Test func anUpgradeKeepsItsPin() {
        #expect(!FirstLaunch.clearsLeftoverSecrets(cleared: nil, hasAppData: true))
    }

    @Test func aFailedClearIsRetriedAndADoneOneIsNot() {
        #expect(FirstLaunch.clearsLeftoverSecrets(cleared: false, hasAppData: true))
        #expect(!FirstLaunch.clearsLeftoverSecrets(cleared: true, hasAppData: false))
    }
}
