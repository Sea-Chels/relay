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

    private var readiness: ReadinessModel { model.readiness }
    private var report: ReadinessReport { readiness.report }
    private var hasPendingDownloads: Bool {
        report.requirements.contains { report.status(of: $0) == .needsAction }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    statusCard
                    requirementsCard
                    if let error = readiness.lastError {
                        Text(error)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.Palette.danger)
                    }
                    Text("Downloads need an internet connection once and keep going if you close this screen. After that, listening, translating, and saved conversations all stay on this phone.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.muted)
                    nameCard
                    layoutCard
                    historyCard
                    Button("Erase all saved conversations", role: .destructive) { confirmingErase = true }
                        .font(Theme.Typography.status)
                        .frame(minHeight: Theme.Size.minTouchTarget)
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
            .onAppear { nameDraft = model.settings.name }
            .onDisappear { model.setName(nameDraft) }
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
        }
        .card()
    }

    private var statusCard: some View {
        let ready = report.isReadyOffline
        return HStack(spacing: Theme.Spacing.m) {
            Image(systemName: ready ? "checkmark.seal.fill" : "icloud.and.arrow.down")
                .font(.largeTitle)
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
            Picker("Layout", selection: Binding(get: { model.settings.layout }, set: { model.setLayout($0) })) {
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

    private var historyCard: some View {
        HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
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
            .tint(Theme.Palette.indigo)
        }
        .frame(minHeight: Theme.Size.minTouchTarget)
        .card()
    }

    private var requirementsCard: some View {
        VStack(spacing: Theme.Spacing.m) {
            ForEach(report.requirements, id: \.self) { requirement in
                RequirementRow(requirement: requirement, status: report.status(of: requirement)) {
                    readiness.download([requirement])
                }
            }
            if hasPendingDownloads {
                Button {
                    readiness.downloadEverything()
                } label: {
                    Label("Download everything", systemImage: "arrow.down.circle.fill")
                        .font(Theme.Typography.chip)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.Palette.indigo)
            }
        }
        .card()
    }
}

private struct RequirementRow: View {
    let requirement: Requirement
    let status: RequirementStatus
    let action: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.Palette.muted)
                .frame(width: Theme.Size.progressRing)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
                Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
            }
            Spacer(minLength: Theme.Spacing.s)
            trailing
        }
        .frame(minHeight: Theme.Size.minTouchTarget)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var trailing: some View {
        switch status {
        case .checking:
            ProgressRing(progress: nil, tint: Theme.Palette.muted)
        case .working(let progress):
            ProgressRing(progress: progress, tint: Theme.Palette.indigo)
        case .ready:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(Theme.Palette.success)
                .accessibilityLabel("Ready")
        case .needsAction:
            Button(requirement == .microphone ? "Allow" : "Get", action: action)
                .font(Theme.Typography.chip)
                .buttonStyle(.bordered)
                .tint(Theme.Palette.indigo)
        case .unavailable:
            Text(requirement == .microphone ? "Allow in Settings" : "Not supported")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.danger)
        }
    }

    private var symbol: String {
        switch requirement {
        case .microphone: "mic"
        case .speech: "waveform"
        case .translation: "character.bubble"
        case .spokenLanguageModel: "ear"
        }
    }

    private var title: String {
        switch requirement {
        case .microphone: "Microphone"
        case .speech(let language): "\(language.info.englishName) speech"
        case .translation(let source, let target): "\(source.info.englishName) → \(target.info.englishName)"
        case .spokenLanguageModel: "Language detection"
        }
    }

    private var detail: String {
        switch requirement {
        case .microphone: "On only while listening is on"
        case .speech: "On-device recognition model"
        case .translation: "On-device translation pack"
        case .spokenLanguageModel: "Optional · tells languages apart by sound · about 80 MB"
        }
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
