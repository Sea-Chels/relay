import RelayCore
import SwiftUI
@preconcurrency import Translation

/// Settings: one-time offline setup (permission plus every model and pack, with a clear "ready offline"
/// state), layout, and how long conversations are kept. Downloads belong to `ReadinessModel`, so closing
/// this sheet never stops them.
struct SetupView: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var model
    @State private var confirmingErase = false
    @State private var nameDraft = ""
    @State private var wordsDraft = ""

    private var readiness: ReadinessModel { model.readiness }
    private var report: ReadinessReport { readiness.report }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    statusCard
                    RequirementsList()
                        .card()
                    if let error = readiness.lastError {
                        NoticeText(error)
                    }
                    Text("Downloads need an internet connection once and keep going if you close this screen. After that, listening, translating, and saved conversations all stay on this phone.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.muted)
                    nameCard
                    wordsCard
                    SpeechEngineCard()
                    if model.seatLanguages.all.contains(.korean) { koreanCard }
                    layoutCard
                    ThemeCard()
                    historyCard
                    AppLockCard()
                    Button("Erase all saved conversations", role: .destructive) { confirmingErase = true }
                        .font(Theme.Typography.status)
                        .touchTarget()
                }
                .padding(Theme.Spacing.l)
            }
            .background(Theme.Palette.canvas.ignoresSafeArea())
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close", action: onClose)
                }
            }
            .confirmationDialog(
                "Erase all saved conversations?", isPresented: $confirmingErase, titleVisibility: .visible
            ) {
                Button("Erase", role: .destructive) { Task { await model.eraseAllConversations() } }
            } message: {
                Text("The encryption key is deleted too, so this can't be undone.")
            }
            .translationPrompts(from: readiness, active: true)
            .onAppear {
                nameDraft = model.settings.name
                wordsDraft = WordList.text(of: model.settings.listenFor)
            }
            .onDisappear {
                model.setName(nameDraft)
                model.setListenFor(wordsDraft)
            }
        }
    }

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Your name").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            TextField("Name", text: $nameDraft)
                .textContentType(.givenName)
                .submitLabel(.done)
                .onSubmit { model.setName(nameDraft) }
                .padding(Theme.Spacing.m)
                .background(Theme.Palette.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.field))
            Text("Goes on your messages when phones share a conversation.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
            PersonColorPicker()
        }
        .card()
    }

    private var wordsCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Words to listen for").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            TextField("Seoyeon, Haeundae, Kubernetes", text: $wordsDraft, axis: .vertical)
                .lineLimit(2...6)
                .autocorrectionDisabled()
                .padding(Theme.Spacing.m)
                .background(Theme.Palette.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.field))
            Text("Names, places and terms that get misheard, one per line or separated by commas. Helps English and Spanish; needs a one-time download while online. Kept only on this phone.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
        }
        .card()
    }

    private var statusCard: some View {
        let ready = report.isReadyOffline
        return HStack(spacing: Theme.Spacing.m) {
            Image(systemName: ready ? "checkmark.seal.fill" : "icloud.and.arrow.down")
                .font(Theme.Icon.hero)
                .foregroundStyle(ready ? Theme.Palette.success : Theme.Palette.warning)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(ready ? "Ready offline" : "Almost there")
                    .font(Theme.Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text(ready ? "You can switch to airplane mode." : "Download the items below while you're online.")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    private var layoutCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Layout").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            Picker("Layout", selection: Binding(get: { model.settings.layout }, set: { model.settingsStore.setLayout($0) })) {
                ForEach(ConversationLayout.allCases) { layout in
                    Text(layout.label).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            Text(model.settings.layout.detail)
                .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
        }
        .card()
    }

    private var koreanCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Korean speech level").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            Picker("Korean speech level", selection: Binding(get: { model.settings.koreanLevel }, set: { model.setKoreanLevel($0) })) {
                ForEach(HonorificLevel.allCases) { level in
                    Text(level.label).tag(level)
                }
            }
            .pickerStyle(.segmented)
            Text(model.canPolishKorean
                 ? "How Korean translations address the listener, as in \(model.settings.koreanLevel.example). Apple Intelligence rewrites each translation on this iPhone; when it can't, the translation stays as it was."
                 : "Needs Apple Intelligence, which is off or still downloading on this iPhone. Until then, Korean translations mix levels.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
        }
        .card()
    }

    private var historyCard: some View {
        HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("Auto-delete conversations").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
                Text("Counted from each conversation's last message.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
            }
            Spacer(minLength: Theme.Spacing.s)
            Picker("Auto-delete conversations", selection: Binding(get: { model.settings.retention }, set: { model.setRetention($0) })) {
                ForEach(Retention.allCases) { retention in
                    Text(retention == .forever ? retention.label : "After \(retention.label)").tag(retention)
                }
            }
            .labelsHidden()
            .tint(Theme.Palette.primary)
        }
        .touchTarget()
        .card()
    }
}

extension View {
    /// Hosts Apple's translation-download prompt. Only the frontmost screen may host it (`active`),
    /// because a covered view can't present the system sheet and the prompt would never appear.
    func translationPrompts(from readiness: ReadinessModel, active: Bool) -> some View {
        translationTask(active ? readiness.translationPrompt : nil) { session in
            do {
                try await session.prepareTranslation()
                readiness.translationPromptFinished(accepted: true)
            } catch {
                readiness.translationPromptFinished(accepted: false)
            }
        }
    }
}
