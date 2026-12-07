import RelayCore
import SwiftUI

/// The first launch, in two screens: pick both languages, then get what they need to work offline.
/// Everything else waits in Settings; the name is asked the first time phones share a conversation.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showingDownloads = false

    var body: some View {
        NavigationStack {
            languages
                .navigationDestination(isPresented: $showingDownloads) { downloads }
        }
        .translationPrompts(from: model.readiness, active: true)
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-debugWelcomeDownloads") { showingDownloads = true } }
        #endif
    }

    private var languages: some View {
        page {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Image(systemName: "character.bubble")
                    .font(Theme.Icon.hero)
                    .foregroundStyle(Theme.Palette.primary)
                    .accessibilityHidden(true)
                Text("Welcome to Relay")
                    .font(Theme.Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text("Talk with someone in another language, face to face. Everything stays on this phone, and it works offline.")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            VStack(spacing: Theme.Spacing.m) {
                languageRow("You speak", seat: .near)
                languageRow("They speak", seat: .far)
            }
            .card()
        } action: {
            Button { showingDownloads = true } label: { buttonLabel("Continue") }
                .buttonStyle(.borderedProminent)
        }
    }

    private var downloads: some View {
        let ready = model.readiness.report.isReadyOffline
        return page {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text(ready ? "Ready offline" : "Get ready for offline")
                    .font(Theme.Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text(ready
                     ? "Everything is on this phone. You can switch to airplane mode."
                     : "Download these once while you're online. Downloads keep going if you leave this screen.")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            RequirementsList()
                .card()
        } action: {
            if ready {
                Button(action: model.welcome.finish) { buttonLabel("Start") }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(action: model.welcome.finish) { buttonLabel("Finish later") }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func languageRow(_ title: String, seat: Seat) -> some View {
        HStack {
            Text(title)
                .font(Theme.Typography.status)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityHidden(true)
            Spacer(minLength: Theme.Spacing.s)
            LanguagePicker(seat: seat, selection: model.seatLanguages[seat]) { model.setLanguage($0, for: seat) }
        }
    }

    private func buttonLabel(_ title: String) -> some View {
        Text(title)
            .font(Theme.Typography.chip)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
    }

    /// A scrolling page with its main button pinned to the bottom.
    private func page(@ViewBuilder _ content: () -> some View, @ViewBuilder action: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                content()
            }
            .padding(Theme.Spacing.l)
        }
        .safeAreaInset(edge: .bottom) {
            action()
                .tint(Theme.Palette.primary)
                .padding(Theme.Spacing.l)
        }
        .background(Theme.Palette.canvas.ignoresSafeArea())
    }
}
