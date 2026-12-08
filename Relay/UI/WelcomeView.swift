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
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text("Welcome to Relay")
                    .font(Theme.Typography.display)
                    .accessibilityAddTraits(.isHeader)
                Text("Lay your phone between you and talk. Each of you reads the other in your own language.")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            VStack(spacing: Theme.Spacing.l) {
                FaceToFacePreview(languages: model.seatLanguages)
                VStack(spacing: Theme.Spacing.xs) {
                    languageRow("They speak", seat: .far)
                    swapButton
                    languageRow("You speak", seat: .near)
                }
            }
            .card()
            promises
        } action: {
            Button { showingDownloads = true } label: { buttonLabel("Continue") }
                .buttonStyle(.borderedProminent)
        }
    }

    private var downloads: some View {
        let report = model.readiness.report
        let ready = report.isReadyOffline
        let done = report.requirements.filter { report.status(of: $0) == .ready }.count
        return page {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Image(systemName: ready ? "airplane.circle.fill" : "arrow.down.circle.fill")
                    .font(Theme.Icon.hero)
                    .foregroundStyle(ready ? Theme.Palette.success : Theme.Palette.primary)
                    .accessibilityHidden(true)
                Text(ready ? "Ready offline" : "Get ready for offline")
                    .font(Theme.Typography.display)
                    .accessibilityAddTraits(.isHeader)
                Text(ready
                     ? "Everything is on this phone. You can switch to airplane mode."
                     : "Download these once while you're online. Downloads keep going if you leave this screen.")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                ProgressView(value: Double(done), total: Double(max(report.requirements.count, 1)))
                    .tint(ready ? Theme.Palette.success : Theme.Palette.primary)
                Text("\(done) of \(report.requirements.count) ready")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.muted)
            }
            .accessibilityElement(children: .combine)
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

    /// Trades the two languages, for when the phone's owner set it up from the other side.
    private var swapButton: some View {
        Button {
            let languages = model.seatLanguages
            model.setLanguage(languages.far, for: .near)
            model.setLanguage(languages.near, for: .far)
            Announcer.say("You speak \(languages.far.info.englishName), they speak \(languages.near.info.englishName)")
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(Theme.Icon.toolbar)
                .foregroundStyle(Theme.Palette.primary)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .background(Theme.Palette.canvas, in: Circle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Swap languages")
    }

    /// What Relay promises, said once before anything is downloaded.
    private var promises: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            promise("lock.fill", "Saved conversations stay on this phone, encrypted.")
            promise("airplane", "Works in airplane mode once set up.")
            promise("person.crop.circle.badge.xmark", "No account, and nothing is tracked.")
        }
        .padding(.horizontal, Theme.Spacing.xs)
    }

    private func promise(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text)
                .font(Theme.Typography.status)
                .foregroundStyle(Theme.Palette.ink)
        } icon: {
            Image(systemName: symbol)
                .font(Theme.Icon.inline)
                .foregroundStyle(Theme.Palette.primary)
                .frame(width: Theme.Size.minTouchTarget)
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
                .background(Theme.Palette.canvas)
        }
        .background(Theme.Palette.canvas.ignoresSafeArea())
    }
}
