import AppIntents
import SwiftUI
import WidgetKit

@main
struct RelayControlsBundle: WidgetBundle {
    var body: some Widget {
        StartRelayControl()
    }
}

/// One press from Control Center, the Lock Screen or the Action button opens Relay listening.
struct StartRelayControl: ControlWidget {
    static let kind = "com.seachels.relay.start"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartRelayIntent()) {
                Label("Start Relay", systemImage: "mic.fill")
            }
        }
        .displayName("Start Relay")
        .description("Opens Relay with the microphone on, ready to translate.")
    }
}
