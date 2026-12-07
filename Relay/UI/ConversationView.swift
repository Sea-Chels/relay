import RelayCore
import SwiftUI

/// The split screen: the far seat is drawn upside down so the person across the table reads it.
struct ConversationView: View {
    let onOpenSetup: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            SeatPanel(seat: .far)
                .rotationEffect(.degrees(180))
            toolbar
            SeatPanel(seat: .near)
        }
        .background(Theme.screenBackground)
    }

    private var toolbar: some View {
        HStack {
            Button {
                model.startNewConversation()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: Theme.Size.toolbarIcon))
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
            }
            .accessibilityLabel("New conversation")
            .disabled(model.talk != .idle)

            Spacer()
            Text(AppInfo.displayName)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()

            Button(action: onOpenSetup) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: Theme.Size.toolbarIcon))
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
            }
            .accessibilityLabel("Offline setup")
        }
        .padding(.horizontal, Theme.Spacing.s)
        .overlay(alignment: .top) { Theme.divider.frame(height: 1) }
        .overlay(alignment: .bottom) { Theme.divider.frame(height: 1) }
    }
}
