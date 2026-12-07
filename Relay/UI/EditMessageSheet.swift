import RelayCore
import SwiftUI

/// Fixes the words of a misheard message, on the keyboard for its language; saving translates it again.
struct EditMessageSheet: View {
    let original: String
    let language: LanguageID
    let onSave: (String) -> Void
    let onCancel: () -> Void
    @State private var text: String

    init(original: String, language: LanguageID, onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.original = original
        self.language = language
        self.onSave = onSave
        self.onCancel = onCancel
        _text = State(initialValue: original)
    }

    private var footer: String {
        let resend = "Relay translates it again. Phones you're linked with get the fix too."
        guard !LanguageTextView.hasKeyboard(for: language) else { return resend }
        return "To type in \(language.info.englishName), add its keyboard in Settings → General → Keyboard → Keyboards. " + resend
    }

    private var cleaned: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LanguageTextView(text: $text, language: language)
                } footer: {
                    Text(footer)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Palette.canvas.ignoresSafeArea())
            .navigationTitle("Edit message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(cleaned) }
                        .disabled(cleaned.isEmpty || cleaned == original)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
