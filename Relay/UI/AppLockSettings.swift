import RelayCore
import SwiftUI

/// Settings for the app PIN and its kill switches. Changing or turning off the PIN asks for it first.
struct AppLockCard: View {
    @Environment(AppModel.self) private var model
    @State private var purpose: PinPurpose?

    private var lock: AppLock { model.lock }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("App lock").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            if lock.isOn {
                Button("Change PIN") { purpose = .change }
                    .touchTarget()
                Toggle(isOn: Binding(get: { lock.state.eraseAfterFailures }, set: { lock.setEraseAfterFailures($0) })) {
                    Text("Erase all conversations after \(PinLock.failureLimit) wrong PINs")
                        .font(Theme.Typography.status)
                }
                .tint(Theme.Palette.primary)
                if lock.state.eraseCode == nil {
                    Button("Set an erase code") { purpose = .eraseCode }
                        .touchTarget()
                } else {
                    Button("Remove the erase code") { lock.removeEraseCode() }
                        .touchTarget()
                }
                Text("An erase code is a second PIN. Entering it instead of your PIN silently erases every conversation, then opens Relay as usual. It works once.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
                Button("Turn off PIN", role: .destructive) { purpose = .turnOff }
                    .touchTarget()
            } else {
                Button("Set a PIN") { purpose = .new }
                    .touchTarget()
                Text("Asks for a \(PinLock.length)-digit PIN whenever Relay opens, separate from your phone's passcode.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
            }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .sheet(item: $purpose) { purpose in
            PinEntrySheet(purpose: purpose) { self.purpose = nil }
                .environment(model)
        }
    }
}

enum PinPurpose: String, Identifiable {
    case new, change, turnOff, eraseCode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .new: "Set a PIN"
        case .change: "Change PIN"
        case .turnOff: "Turn off PIN"
        case .eraseCode: "Set an erase code"
        }
    }

    /// The steps, in order: the current PIN when changing or turning off, then the new code twice.
    var steps: [PinStep] {
        switch self {
        case .new, .eraseCode: [.new, .confirm]
        case .change: [.current, .new, .confirm]
        case .turnOff: [.current]
        }
    }
}

enum PinStep {
    case current, new, confirm
}

private struct PinEntrySheet: View {
    let purpose: PinPurpose
    let onDone: () -> Void
    @Environment(AppModel.self) private var model
    @State private var step = 0
    @State private var code = ""
    @State private var chosen = ""
    @State private var message: String?
    @FocusState private var focused: Bool

    private var current: PinStep { purpose.steps[step] }

    private var prompt: String {
        switch (current, purpose) {
        case (.current, _): "Enter your current PIN"
        case (.new, .eraseCode): "Choose an erase code, different from your PIN"
        case (.new, _): "Choose a \(PinLock.length)-digit PIN"
        case (.confirm, _): "Enter it again"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.l) {
                Text(prompt)
                    .font(Theme.Typography.title)
                    .multilineTextAlignment(.center)
                PinField(label: prompt, code: $code)
                    .focused($focused)
                    .onChange(of: code) { _, entered in
                        if entered.count == PinLock.length { Task { await advance(with: entered) } }
                    }
                if let message {
                    Text(message)
                        .font(Theme.Typography.status)
                        .foregroundStyle(Theme.Palette.danger)
                        .multilineTextAlignment(.center)
                }
                Spacer()
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: .infinity)
            .background(Theme.Palette.canvas.ignoresSafeArea())
            .navigationTitle(purpose.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDone)
                }
            }
            .onAppear { focused = true }
        }
    }

    private func advance(with entered: String) async {
        code = ""
        switch current {
        case .current:
            guard await model.lock.isPin(entered) else { return show("That's not your PIN.") }
        case .new:
            chosen = entered
        case .confirm:
            guard entered == chosen else {
                step = purpose.steps.firstIndex(of: .new) ?? 0
                return show("Those didn't match. Start again.")
            }
        }
        message = nil
        if step + 1 < purpose.steps.count {
            step += 1
        } else {
            await finish()
        }
    }

    private func finish() async {
        switch purpose {
        case .new, .change:
            await model.lock.setPin(chosen)
        case .turnOff:
            model.lock.removePin()
        case .eraseCode:
            guard await model.lock.setEraseCode(chosen) else {
                step = 0
                return show("The erase code has to be different from your PIN.")
            }
        }
        onDone()
    }

    private func show(_ text: String) {
        message = text
        Announcer.say(text)
    }
}
