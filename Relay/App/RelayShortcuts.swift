import AppIntents

struct RelayShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartRelayIntent(),
            phrases: ["Start \(.applicationName)", "Translate with \(.applicationName)"],
            shortTitle: "Start Relay",
            systemImageName: "mic.fill"
        )
    }
}
