import RelayCore
import SwiftUI

/// Saved conversations, newest first. Each opens to every message with its original and its translations.
struct HistoryView: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var model
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Group {
                if loaded && model.history.isEmpty {
                    ContentUnavailableView(
                        "No saved conversations", systemImage: "clock",
                        description: Text("Conversations show up here after the first message.")
                    )
                } else {
                    list
                }
            }
            .background(Theme.Palette.canvas.ignoresSafeArea())
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { id in
                if let conversation = model.history.first(where: { $0.id == id }) {
                    ConversationDetailView(conversation: conversation)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close", action: onClose)
                }
            }
            .task {
                await model.loadHistory()
                loaded = true
            }
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(model.history) { conversation in
                    NavigationLink(value: conversation.id) {
                        HistoryRow(conversation: conversation, isCurrent: conversation.id == model.conversation.id)
                    }
                    .listRowBackground(Theme.Palette.card)
                }
                .onDelete { offsets in
                    let ids = offsets.map { model.history[$0].id }
                    Task {
                        for id in ids { await model.deleteFromHistory(id) }
                    }
                }
            } footer: {
                Text(model.settings.retention == .forever
                     ? "Kept until you delete them. Change this in Settings."
                     : "Deleted automatically \(model.settings.retention.label) after the last message. Change this in Settings.")
                    .font(Theme.Typography.caption)
            }
        }
        .scrollContentBackground(.hidden)
    }
}

private struct HistoryRow: View {
    let conversation: Conversation
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.s) {
                Text(conversation.lastActivity.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.Typography.title)
                    .foregroundStyle(Theme.Palette.ink)
                if isCurrent {
                    Text("Current")
                        .font(Theme.Typography.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Spacing.s)
                        .background(Theme.Palette.indigo, in: Capsule())
                }
            }
            Text(summary)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.muted)
            if let first = conversation.utterances.first {
                Text(first.sourceText)
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.ink)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        let languages = conversation.spokenLanguages.map(\.info.nativeName).joined(separator: " · ")
        let count = conversation.utterances.count
        return "\(languages) — \(count) \(count == 1 ? "message" : "messages")"
    }
}

/// One saved conversation, read-only. Messages sit on their speaker's side, as on the live screen.
private struct ConversationDetailView: View {
    let conversation: Conversation

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Spacing.m) {
                ForEach(conversation.utterances) { utterance in
                    MessageCard(utterance: utterance)
                }
            }
            .padding(Theme.Spacing.l)
        }
        .background(Theme.Palette.canvas.ignoresSafeArea())
        .navigationTitle(conversation.createdAt.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MessageCard: View {
    let utterance: Utterance

    private var isNear: Bool { utterance.seat == .near }
    private var translations: [(language: LanguageID, result: TranslationResult)] {
        utterance.translations
            .map { (language: $0.key, result: $0.value) }
            .sorted { $0.language.rawValue < $1.language.rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            labelled(utterance.sourceLanguage, time: utterance.spokenAt)
            Text(utterance.sourceText)
                .font(Theme.Typography.transcript)
                .foregroundStyle(Theme.Palette.ink)
            ForEach(translations, id: \.language) { translation in
                Theme.Palette.ink.opacity(Theme.Opacity.hairline).frame(height: 1)
                labelled(translation.language, time: nil)
                Text(translation.result.text)
                    .font(Theme.Typography.transcript)
                    .foregroundStyle(Theme.Palette.ink.opacity(Theme.Opacity.secondaryText))
            }
        }
        .bubble(isOwn: isNear, accent: Theme.accent(utterance.seat))
        .padding(isNear ? .leading : .trailing, Theme.Spacing.xl * 2)
        .frame(maxWidth: .infinity, alignment: isNear ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .textSelection(.enabled)
    }

    private func labelled(_ language: LanguageID, time: Date?) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(language.info.nativeName)
            if let time {
                Text("· \(time.formatted(date: .omitted, time: .shortened))")
            }
        }
        .font(Theme.Typography.caption)
        .foregroundStyle(Theme.Palette.muted)
    }
}
