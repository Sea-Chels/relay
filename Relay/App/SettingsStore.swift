import Observation
import RelayCore

/// The user's settings (see `AppSettings`), saved on every change. Settings that only change how Relay
/// looks or reads are set here; ones with side effects (a name other phones see, read-aloud, words to
/// listen for, auto-delete) go through `AppModel`, which calls `update`.
@MainActor
@Observable
final class SettingsStore {
    private(set) var value: AppSettings

    init() {
        value = Preferences.load(AppSettings.self, .settings) ?? AppSettings()
    }

    func update(_ change: (inout AppSettings) -> Void) {
        var next = value
        change(&next)
        guard next != value else { return }
        value = next
        Preferences.save(value, .settings)
    }

    func setLayout(_ layout: ConversationLayout) {
        update { $0.layout = layout }
    }

    func setColorTheme(_ theme: ColorTheme) {
        update { $0.colorTheme = theme }
    }
}
