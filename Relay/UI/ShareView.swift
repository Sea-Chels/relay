import CoreImage.CIFilterBuiltins
import RelayCore
import SwiftUI
import VisionKit

/// One conversation across several phones: host it (show a code), join one (scan or type its code), and
/// see who's in it. Each phone listens for its owner and shows everyone's messages in its owner's language.
struct ShareView: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var model
    @State private var nameDraft = ""
    @State private var typedCode = ""
    @State private var enteringCode = false

    private var link: PeerLink { model.link }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    if model.settings.name.isEmpty {
                        nameCard
                    } else {
                        content
                    }
                    if let notice = model.notice {
                        NoticeText(notice)
                    }
                    Text("Phones connect directly over Wi-Fi or Bluetooth with encryption; nothing goes through the internet. Your name is sent only inside that encrypted link. Everyone keeps a copy of the conversation on their own phone.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.muted)
                }
                .padding(Theme.Spacing.l)
            }
            .background(Theme.Palette.canvas.ignoresSafeArea())
            .onChange(of: model.joinLinks.code, initial: true) { model.settleLinkedJoin() }
            .onChange(of: model.settings.name) { model.settleLinkedJoin() }
            .navigationTitle("Shared conversation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close", action: onClose)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch link.role {
        case .alone:
            if enteringCode { joinCard } else { startCard }
        case .hosting(let code):
            hostCard(code: code)
        case .joining:
            searchingCard(Text("Looking for the conversation nearby…"))
        case .waiting:
            searchingCard(Text("Waiting for the host to let you in…"))
        case .guest:
            peopleCard
            Button("Leave", role: .destructive) { model.stopSharing() }
                .touchTarget()
        }
    }

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("What should others call you?")
                .font(Theme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("Your name goes on your messages on everyone's phone.")
                .font(Theme.Typography.status)
                .foregroundStyle(Theme.Palette.muted)
            TextField("Your name", text: $nameDraft)
                .textContentType(.givenName)
                .submitLabel(.continue)
                .onSubmit(saveName)
                .padding(Theme.Spacing.m)
                .background(Theme.Palette.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.field))
            Button("Continue", action: saveName)
                .buttonStyle(.borderedProminent)
                .tint(Theme.Palette.primary)
                .disabled(AppSettings.cleanName(nameDraft).isEmpty)
        }
        .card()
    }

    private var startCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Everyone on their own phone")
                .font(Theme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("Each phone listens for its owner in their language and shows everyone's messages, with names, translated into theirs.")
                .font(Theme.Typography.status)
                .foregroundStyle(Theme.Palette.muted)
            Button {
                Task { await model.hostSharedConversation() }
            } label: {
                Label("Start one and show a code", systemImage: "qrcode")
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.Palette.primary)
            Button {
                enteringCode = true
            } label: {
                Label("Join with a code", systemImage: "qrcode.viewfinder")
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            }
            .buttonStyle(.bordered)
            Text("Starting one begins a new conversation; the current one stays in History.")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.muted)
        }
        .card()
    }

    private func hostCard(code: String) -> some View {
        VStack(spacing: Theme.Spacing.l) {
            Text("Scan to join")
                .font(Theme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            JoinCodeImage(code: code)
            Text(Self.spaced(code))
                .font(Theme.Typography.code)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
            Text("The code works only while this screen is open, and you choose who gets in.")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.muted)
                .multilineTextAlignment(.center)
            ForEach(link.requests, id: \.phone) { request in
                JoinRequestRow(person: request)
            }
            peopleList
            Button("Stop sharing", role: .destructive) { model.stopSharing() }
                .touchTarget()
        }
        .frame(maxWidth: .infinity)
        .card()
        .onAppear { link.setAdvertising(true) }
        .onDisappear { link.setAdvertising(false) }
    }

    private var joinCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Join a conversation")
                .font(Theme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            if CodeScanner.isAvailable {
                CodeScanner { model.joinSharedConversation(code: $0) }
                    .frame(height: Theme.Size.scanner)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.field))
                    .accessibilityLabel("Camera. Point it at the code on the other phone.")
                Text("Or type the code shown under it:")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            } else {
                Text("Type the code shown on the other phone:")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            TextField("Code", text: $typedCode)
                .font(Theme.Typography.code)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.join)
                .onSubmit(joinTyped)
                .padding(Theme.Spacing.m)
                .background(Theme.Palette.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.field))
            HStack {
                Button("Cancel") { enteringCode = false }
                Spacer()
                Button("Join", action: joinTyped)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.Palette.primary)
                    .disabled(JoinCode.parse(typedCode) == nil)
            }
            .touchTarget()
        }
        .card()
    }

    private func searchingCard(_ status: Text) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            ProgressView()
            status
                .font(Theme.Typography.status)
            Spacer()
            Button("Cancel") { model.stopSharing() }
        }
        .touchTarget()
        .card()
    }

    private var peopleCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("In this conversation")
                .font(Theme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            peopleList
        }
        .card()
    }

    private var peopleList: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            person(name: "\(model.settings.name) (you)", language: model.seatLanguages.near, color: model.settings.personColor)
            if link.people.isEmpty {
                Text("Waiting for others to join…")
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            ForEach(link.people, id: \.phone) { participant in
                person(
                    name: participant.name, language: participant.language, color: participant.color,
                    isHost: participant.phone == link.hostPhone
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A guest sees which person is hosting, to check they joined who they meant to.
    private func person(name: String, language: LanguageID, color: PersonColor?, isHost: Bool = false) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "person.fill")
                .foregroundStyle(color.map(Theme.Palette.person) ?? Theme.Palette.muted)
                .accessibilityHidden(true)
            Text(name).font(Theme.Typography.status)
            if isHost {
                Text("host")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.muted)
            }
            Spacer()
            Text(language.info.nativeName)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func saveName() {
        guard !AppSettings.cleanName(nameDraft).isEmpty else { return }
        model.setName(nameDraft)
    }

    private func joinTyped() {
        guard let code = JoinCode.parse(typedCode) else { return }
        model.joinSharedConversation(code: code)
    }

    /// "K7M2QX" → "K7M 2QX": easier to read aloud.
    private static func spaced(_ code: String) -> String {
        let middle = code.index(code.startIndex, offsetBy: code.count / 2)
        return "\(code[..<middle]) \(code[middle...])"
    }
}

/// Someone asking to join, for the host's owner to let in or keep out.
struct JoinRequestRow: View {
    let person: Participant
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("\(person.name) wants to join · \(person.language.info.nativeName)")
                .font(Theme.Typography.status)
                .foregroundStyle(Theme.Palette.ink)
            HStack {
                Button("Don't allow", role: .destructive) { model.link.decline(person.phone) }
                Spacer()
                Button("Allow") { model.link.allow(person.phone) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.Palette.primary)
            }
            .touchTarget()
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.field))
    }
}

/// The join code as a QR code: dark on light whatever the theme, because scanners need the contrast.
private struct JoinCodeImage: View {
    let code: String
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
            }
        }
        .frame(width: Theme.Size.joinCode, height: Theme.Size.joinCode)
        .padding(Theme.Spacing.m)
        .background(Theme.Palette.scanLight, in: RoundedRectangle(cornerRadius: Theme.Radius.field))
        .accessibilityHidden(true)
        .task(id: code) { image = Self.render(code) }
    }

    private static func render(_ code: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(JoinCode.link(for: code).utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// The camera, reading QR codes until it finds a join code.
private struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .fast,
            recognizesMultipleItems: false, isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        guard !scanner.isScanning else { return }
        do {
            try scanner.startScanning()
        } catch {
            Diagnostics.link.error("couldn't start the code scanner: \(error.localizedDescription)")
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onCode: (String) -> Void
        /// The scanner keeps reporting the same code; join once.
        private var delivered = false

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            for item in addedItems {
                guard !delivered, case .barcode(let barcode) = item,
                      let code = barcode.payloadStringValue.flatMap(JoinCode.parse)
                else { continue }
                delivered = true
                onCode(code)
            }
        }
    }
}
