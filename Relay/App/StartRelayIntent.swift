import AppIntents

/// "Start Relay": opens the app listening. Reachable from Siri, Shortcuts, the Action button and the
/// Control Center control. With an app PIN, listening starts once it's entered; before setup is finished,
/// the setup screen shows instead.
///
/// Also compiled into the controls extension (`RELAY_CONTROLS`), which only needs the type to name it:
/// a foreground intent always runs in the app, where the model is.
struct StartRelayIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Relay"
    static let description = IntentDescription("Opens Relay with the microphone on, ready to translate.")
    static let supportedModes: IntentModes = .foreground

    #if !RELAY_CONTROLS
    @Dependency private var model: AppModel
    #endif

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !RELAY_CONTROLS
        model.requestListening()
        #endif
        return .result()
    }
}
