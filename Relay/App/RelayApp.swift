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
                .fontDesign(.rounded)
                .tint(Theme.Palette.indigo)
                .task {
                    await model.launch()
                    showingSetup = !model.readiness.report.isReadyOffline
                    #if DEBUG
                    // Simulator screenshots: setup can never finish there, so its sheet would hide the conversation.
                    if ProcessInfo.processInfo.arguments.contains("-skipSetupSheet") { showingSetup = false }
                    await model.runDebugSharing(arguments: ProcessInfo.processInfo.arguments)
                    #endif
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: model.enteredBackground()
                    case .active: model.becameActive()
                    default: break
                    }
                }
        }
    }

    @ViewBuilder
    private var root: some View {
        Group {
            if model.readiness.report.requirements.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.Palette.canvas.ignoresSafeArea())
            } else {
                ConversationView { showingSetup = true }
                    .translationPrompts(from: model.readiness, active: !showingSetup)
                    .sheet(isPresented: $showingSetup) {
                        SetupView { showingSetup = false }
                            .environment(model)
                    }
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
            Theme.Palette.canvas
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(Theme.Palette.muted)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

enum AppInfo {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Relay"
}
