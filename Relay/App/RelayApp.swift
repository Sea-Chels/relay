import SwiftUI

@main
struct RelayApp: App {
    @State private var model = AppModel()
    @State private var showingSetup = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            root
                .environment(model)
                .task { await model.launch() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { model.enteredBackground() }
                }
        }
    }

    @ViewBuilder
    private var root: some View {
        let report = model.readiness.report
        Group {
            if report.requirements.isEmpty || (report.isChecking && !showingSetup) {
                ProgressView()
            } else if showingSetup || !report.isReadyOffline {
                SetupView { showingSetup = false }
            } else {
                ConversationView { showingSetup = true }
            }
        }
        // Covers the conversation whenever the app isn't frontmost, so the app-switcher snapshot shows nothing.
        .overlay {
            if scenePhase != .active {
                PrivacyShield()
            }
        }
    }
}

private struct PrivacyShield: View {
    var body: some View {
        ZStack {
            Theme.screenBackground
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

enum AppInfo {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Relay"
}
