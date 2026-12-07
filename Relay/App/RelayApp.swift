import AppIntents
import SwiftUI

@main
struct RelayApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var showingSetup = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        FreshInstall.clearLeftoverSecrets()
        let model = AppModel()
        _model = State(initialValue: model)
        // Lets Siri, Shortcuts and the Action button reach the running app (see `StartRelayIntent`).
        AppDependencyManager.shared.add(dependency: model)
    }

    var body: some Scene {
        WindowGroup {
            root
                .environment(model)
                .fontDesign(.rounded)
                .tint(Theme.Palette.primary)
                .task {
                    await model.launch()
                    // The welcome covers setup on a first launch; a join link opening the app puts sharing first.
                    showingSetup = !model.readiness.report.isReadyOffline && model.joinLinks.code == nil
                        && !model.welcome.isNeeded
                    #if DEBUG
                    // Simulator screenshots: setup can never finish there, so its sheet would hide the conversation.
                    if ProcessInfo.processInfo.arguments.contains("-skipSetupSheet") { showingSetup = false }
                    await model.runDebugHooks(arguments: ProcessInfo.processInfo.arguments)
                    // `-debugOpenLink URL`: opens a link as if the Camera app had, skipping iOS's confirmation.
                    let arguments = ProcessInfo.processInfo.arguments
                    if let index = arguments.firstIndex(of: "-debugOpenLink"), index + 1 < arguments.count,
                       let url = URL(string: arguments[index + 1]) {
                        try? await Task.sleep(for: .seconds(1))
                        open(url)
                    }
                    #endif
                }
                .onChange(of: model.settings.colorTheme, initial: true) { _, theme in ColorThemeTrait.apply(theme) }
                .onOpenURL(perform: open)
                .onChange(of: model.lock.isLocked) { _, locked in
                    if !locked { model.settleStartRequest() }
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

    private func open(_ url: URL) {
        if model.joinLinks.open(url) { showingSetup = false }
    }

    @ViewBuilder
    private var root: some View {
        Group {
            if model.lock.isLocked {
                LockView()
            } else if model.readiness.report.requirements.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.Palette.canvas.ignoresSafeArea())
            } else if model.welcome.isNeeded {
                WelcomeView()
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
                .font(Theme.Icon.hero)
                .foregroundStyle(Theme.Palette.muted)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Third-party keyboards with "full access" can send what's typed to their makers, so Relay accepts only
/// Apple's keyboards. iOS switches to one automatically while Relay is in front.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, shouldAllowExtensionPointIdentifier extensionPointIdentifier: UIApplication.ExtensionPointIdentifier
    ) -> Bool {
        extensionPointIdentifier != .keyboard
    }
}

enum AppInfo {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Relay"
}
