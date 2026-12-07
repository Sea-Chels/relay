import AppIntents

/// "Start Relay": opens the app listening. Reachable from Siri, Shortcuts and the Action button. With an
/// app PIN, listening starts once it's entered; before setup is finished, the setup screen shows instead.
struct StartRelayIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Relay"
    static let description = IntentDescription("Opens Relay with the microphone on, ready to translate.")
    static let supportedModes: IntentModes = .foreground

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.requestListening()
        return .result()
    }
}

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
