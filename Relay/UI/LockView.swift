import RelayCore
import SwiftUI

/// Covers the whole app until the PIN is entered. Nothing behind it is drawn, so VoiceOver can't reach it.
struct LockView: View {
    @Environment(AppModel.self) private var model
    @State private var code = ""
    @State private var message: String?
    @State private var waitUntil: Date?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(Theme.Icon.hero)
                .foregroundStyle(Theme.Palette.muted)
                .accessibilityHidden(true)
            Text("Enter your PIN")
                .font(Theme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            PinField(label: "PIN", code: $code)
                .focused($focused)
                .disabled(waitUntil != nil)
                .onChange(of: code) { _, entered in
                    if entered.count == PinLock.length { submit(entered) }
                }
            Group {
                if let waitUntil {
                    Text("Try again in \(Text(timerInterval: Date.now...waitUntil, countsDown: true))")
                } else if let message {
                    Text(message)
                }
            }
            .font(Theme.Typography.status)
            .foregroundStyle(Theme.Palette.danger)
            Spacer()
            Spacer()
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Palette.canvas.ignoresSafeArea())
        .onAppear {
            focused = true
            waitUntil = model.lock.waitEnd
        }
        .task(id: waitUntil) {
            guard let waitUntil else { return }
            try? await Task.sleep(for: .seconds(waitUntil.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            self.waitUntil = nil
            focused = true
        }
    }

    private func submit(_ entered: String) {
        Task {
            let answer = await model.lock.unlock(with: entered)
            code = ""
            guard let answer else { return }
            switch answer {
            case .unlocked:
                message = nil
            case .wrong(let remaining):
                message = remaining.map { "Wrong PIN. \($0) more \($0 == 1 ? "try" : "tries") before everything is erased." }
                    ?? "Wrong PIN."
                waitUntil = model.lock.waitEnd
            case .mustWait(let until):
                waitUntil = until
            case .unreadable:
                message = "Couldn't check the PIN just now. Try again in a moment."
            }
            if let message { Announcer.say(message) }
        }
    }
}

/// A six-digit code field: digits only, Apple's number pad, never shown.
struct PinField: View {
    let label: String
    @Binding var code: String

    var body: some View {
        SecureField(label, text: $code)
            .keyboardType(.numberPad)
            .font(Theme.Typography.code)
            .multilineTextAlignment(.center)
            .padding(Theme.Spacing.m)
            .frame(maxWidth: Theme.Size.pinField)
            .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.field))
            .onChange(of: code) { _, entered in
                let digits = String(entered.filter(\.isNumber).filter(\.isASCII).prefix(PinLock.length))
                if digits != entered { code = digits }
            }
    }
}
