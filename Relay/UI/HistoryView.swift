import RelayCore
import SwiftUI

/// Saved conversations, newest first. Each opens to every message with its original and its translations.
struct HistoryView: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var model
    @State private var loaded = false
    @State private var deleteError: String?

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
                        deleteError = nil
                        for id in ids {
                            do {
                                try await model.deleteFromHistory(id)
                            } catch {
                                deleteError = "Couldn't delete a conversation: \(error.localizedDescription)"
                            }
                        }
                        if let deleteError { AccessibilityNotification.Announcement(deleteError).post() }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    if let deleteError { NoticeText(deleteError) }
                    Text(model.settings.retention == .forever
                         ? "Kept until you delete them. Change this in Settings."
                         : "Deleted automatically \(model.settings.retention.label) after the last message. Change this in Settings.")
                        .font(Theme.Typography.caption)
                }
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
            let names = conversation.showsSpeakerNames
            LazyVStack(spacing: Theme.Spacing.m) {
                ForEach(conversation.utterances) { utterance in
                    MessageCard(utterance: utterance, speakerName: names ? utterance.speakerName : nil)
                }
            }
            .padding(Theme.Spacing.l)
        }
        .background(Theme.Palette.canvas.ignoresSafeArea())
        .navigationTitle(conversation.createdAt.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
    }
}
