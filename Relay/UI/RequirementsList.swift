import RelayCore
import SwiftUI

/// Everything that must be on the phone before it works offline, each with its own Get or Allow button,
/// and one button for all of it. Shown in Settings and on the welcome's second screen.
struct RequirementsList: View {
    @Environment(AppModel.self) private var model

    private var readiness: ReadinessModel { model.readiness }
    private var report: ReadinessReport { readiness.report }
    private var hasPendingDownloads: Bool {
        report.requirements.contains { report.status(of: $0) == .needsAction }
    }

    var body: some View {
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
                .tint(Theme.Palette.primary)
            }
        }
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
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title).font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
                Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
            }
            Spacer(minLength: Theme.Spacing.s)
            trailing
        }
        .touchTarget()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var trailing: some View {
        switch status {
        case .checking:
            ProgressRing(progress: nil, tint: Theme.Palette.muted)
        case .working(let progress):
            ProgressRing(progress: progress, tint: Theme.Palette.primary)
        case .ready:
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.Icon.inline)
                .foregroundStyle(Theme.Palette.success)
                .accessibilityLabel("Ready")
        case .needsAction:
            Button(requirement == .microphone ? "Allow" : "Get", action: action)
                .font(Theme.Typography.chip)
                .buttonStyle(.bordered)
                .tint(Theme.Palette.primary)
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
        }
    }

    private var title: String {
        switch requirement {
        case .microphone: "Microphone"
        case .speech(let language): "\(language.info.englishName) speech"
        case .translation(let source, let target): "\(source.info.englishName) → \(target.info.englishName)"
        }
    }

    private var detail: String {
        switch requirement {
        case .microphone: "On only while listening is on"
        case .speech: "On-device recognition model"
        case .translation: "On-device translation pack"
        }
    }
}
