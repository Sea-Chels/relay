import RelayCore
import SwiftUI
import UIKit

/// A multi-line text field that opens on the keyboard for `language`, when the phone has one installed
/// (see `KeyboardChoice`). SwiftUI's TextField always opens on the last keyboard used.
struct LanguageTextView: UIViewRepresentable {
    @Binding var text: String
    let language: LanguageID
    var minLines = 2
    var maxLines = 8

    /// Whether the phone has a keyboard for the language; when it doesn't, the current one opens.
    static func hasKeyboard(for language: LanguageID) -> Bool {
        KeyboardChoice.keyboard(for: language, installed: installedTags) != nil
    }

    private static var installedTags: [String] {
        UITextInputMode.activeInputModes.compactMap(\.primaryLanguage)
    }

    func makeUIView(context: Context) -> KeyboardTextView {
        let view = KeyboardTextView()
        view.font = Theme.Typography.transcriptUIKit
        view.adjustsFontForContentSizeCategory = true
        view.textColor = UIColor(Theme.Palette.ink)
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.text = text
        view.keyboardTag = KeyboardChoice.keyboard(for: language, installed: Self.installedTags)
        view.accessibilityLabel = "Message"
        // Focus once the sheet is on screen; before that, the view can't become first responder.
        Task { @MainActor in view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: KeyboardTextView, context: Context) {
        if view.text != text { view.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: KeyboardTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let line = view.font?.lineHeight ?? 0
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let height = min(max(fitted, line * CGFloat(minLines)), line * CGFloat(maxLines))
        view.isScrollEnabled = fitted > height
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
        private let text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textViewDidChange(_ view: UITextView) {
            text.wrappedValue = view.text
        }
    }
}

/// A text view that asks iOS for the keyboard tagged `keyboardTag`.
final class KeyboardTextView: UITextView {
    var keyboardTag: String?

    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == keyboardTag } ?? super.textInputMode
    }
}
