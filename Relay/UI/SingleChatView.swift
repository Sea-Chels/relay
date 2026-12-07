import RelayCore
import SwiftUI

/// The one-chat layout: both languages in a single conversation, each message with its translation.
/// For when both people read the same screen, or one person follows along.
struct SingleChatView: View {
    @Environment(AppModel.self) private var model

    private var languages: SeatLanguages { model.seatLanguages }
    private var awaiting: [LanguageID] { model.activeLanguages }

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            // Same order as the chat below: the other person's messages sit on the left, yours on the right.
            // Linked, the other people choose their own languages on their phones.
            HStack(spacing: Theme.Spacing.s) {
                if !model.link.isLinked {
                    LanguagePicker(seat: .far, selection: languages.far) { model.setLanguage($0, for: .far) }
                    Image(systemName: "arrow.left.arrow.right")
                        .foregroundStyle(Theme.Palette.muted)
                        .accessibilityHidden(true)
                }
                LanguagePicker(seat: .near, selection: languages.near) { model.setLanguage($0, for: .near) }
            }
            .frame(maxWidth: .infinity)
            ForEach(awaiting, id: \.self) { language in
                DownloadBanner(language: language)
            }
            chat
            if let notice = model.notice {
                Text(notice)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.m)
    }

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                let names = model.conversation.showsSpeakerNames
                LazyVStack(spacing: Theme.Spacing.m) {
                    ForEach(model.conversation.utterances) { utterance in
                        MessageCard(
                            utterance: utterance, speakerName: names ? utterance.speakerName : nil,
                            awaiting: awaiting, failed: failed(for: utterance)
                        )
                            .id(utterance.id)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if model.listener.state == .hearing {
                        HearingIndicator(label: languages.near.info.prompts.listening).id(Self.bottomID)
                    } else {
                        Color.clear.frame(height: 1).id(Self.bottomID)
                    }
                }
                .padding(.vertical, Theme.Spacing.s)
                .animation(Theme.Motion.settle, value: model.conversation.utterances.count)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .overlay {
                if model.conversation.utterances.isEmpty && model.listener.state != .hearing {
                    Text("Tap the mic and start talking")
                        .font(Theme.Typography.status)
                        .foregroundStyle(Theme.Palette.muted)
                }
            }
            .onChange(of: model.conversation.utterances.count) {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onChange(of: model.listener.state) {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func failed(for utterance: Utterance) -> Set<LanguageID> {
        Set(awaiting.filter { model.failedTranslations.contains(TranslationKey(utteranceID: utterance.id, target: $0)) })
    }

    private static let bottomID = "chat-bottom"
}
