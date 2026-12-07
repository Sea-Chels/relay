import RelayCore
import SwiftUI
@preconcurrency import Translation

/// One-time setup: permission plus every speech model and translation pack, with a clear "ready offline" state.
struct SetupView: View {
    let onDone: () -> Void
    @Environment(AppModel.self) private var model
    @State private var translationDownload: TranslationSession.Configuration?
    @State private var pendingTranslation: Requirement?
    @State private var confirmingErase = false

    private var readiness: ReadinessModel { model.readiness }
    private var report: ReadinessReport { readiness.report }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    statusBanner
                }
                Section("Needed on this phone") {
                    ForEach(report.requirements, id: \.self) { requirement in
                        RequirementRow(requirement: requirement, status: report.status(of: requirement)) {
                            act(on: requirement)
                        }
                    }
                }
                if let error = readiness.lastError {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Text("Downloads need an internet connection once. After that everything — listening, translating, and saved conversations — stays on this phone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Privacy") {
                    Button("Erase all saved conversations", role: .destructive) { confirmingErase = true }
                        .frame(minHeight: Theme.Size.minTouchTarget)
                }
            }
            .navigationTitle("Offline setup")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone).disabled(!report.isReadyOffline)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Recheck") { Task { await refresh() } }
                }
            }
            .confirmationDialog(
                "Erase all saved conversations?", isPresented: $confirmingErase, titleVisibility: .visible
            ) {
                Button("Erase", role: .destructive) { Task { await model.eraseAllConversations() } }
            } message: {
                Text("The encryption key is deleted too, so this can't be undone.")
            }
            .translationTask(translationDownload) { session in
                try? await session.prepareTranslation()
                if let requirement = pendingTranslation {
                    await readiness.recheck(requirement)
                    pendingTranslation = nil
                }
                translationDownload = nil
                model.readinessChanged()
            }
            .task { await refresh() }
        }
    }

    private var statusBanner: some View {
        Label {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(report.isReadyOffline ? "Ready offline" : "Not ready yet")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(report.isReadyOffline
                     ? "You can switch to airplane mode."
                     : "Finish the items below while you're online.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: report.isReadyOffline ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(report.isReadyOffline ? .green : .orange)
        }
        .accessibilityElement(children: .combine)
    }

    private func refresh() async {
        await readiness.refresh(for: model.seatLanguages.all)
        model.readinessChanged()
    }

    private func act(on requirement: Requirement) {
        switch requirement {
        case .microphone:
            Task { await readiness.requestMicrophone() }
        case .speech(let language):
            Task {
                await readiness.downloadSpeech(language)
                model.readinessChanged()
            }
        case .translation(let source, let target):
            readiness.markWorking(requirement)
            pendingTranslation = requirement
            translationDownload = TranslationSession.Configuration(
                source: source.info.translationLanguage, target: target.info.translationLanguage
            )
        }
    }
}

private struct RequirementRow: View {
    let requirement: Requirement
    let status: RequirementStatus
    let action: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            trailing
        }
        .frame(minHeight: Theme.Size.minTouchTarget)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var trailing: some View {
        switch status {
        case .checking, .working:
            ProgressView()
        case .ready:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Ready")
        case .needsAction:
            Button(actionTitle, action: action).buttonStyle(.borderedProminent)
        case .unavailable:
            Text(unavailableText).font(.caption).foregroundStyle(.red)
        }
    }

    private var title: String {
        switch requirement {
        case .microphone: "Microphone"
        case .speech(let language): "\(language.info.englishName) speech recognition"
        case .translation(let source, let target): "\(source.info.englishName) → \(target.info.englishName) translation"
        }
    }

    private var detail: String {
        switch requirement {
        case .microphone: "Used only while you hold the talk button"
        case .speech: "On-device speech model"
        case .translation: "On-device translation pack"
        }
    }

    private var actionTitle: String {
        requirement == .microphone ? "Allow" : "Download"
    }

    private var unavailableText: String {
        requirement == .microphone ? "Allow in Settings" : "Not supported"
    }
}
