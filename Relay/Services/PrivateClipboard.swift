import UIKit
import UniformTypeIdentifiers

/// Copies message text for this phone only: it never reaches the owner's other devices through Universal
/// Clipboard, and clears itself after `lifetime`, so conversations don't linger where any app can read them.
enum PrivateClipboard {
    static let lifetime: TimeInterval = 120

    static func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(lifetime)]
        )
    }
}
