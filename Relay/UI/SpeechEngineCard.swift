import RelayCore
import SwiftUI

/// Settings: which model turns speech into text (see `SpeechEngine`), and what each choice costs.
struct SpeechEngineCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Speech recognition").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            Picker("Speech recognition", selection: Binding(get: { model.settings.speechEngine }, set: { model.setSpeechEngine($0) })) {
                ForEach(SpeechEngine.allCases) { engine in
                    Text(engine.label).tag(engine)
                }
            }
            .pickerStyle(.segmented)
            Text(detail)
                .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
        }
        .card()
    }

    private var detail: String {
        switch model.settings.speechEngine {
        case .standard:
            return "Apple's speech recognition. Fastest, and marks messages that may be misheard."
        case .higherAccuracy:
            guard AccurateTranscriber.isBundled() else {
                return "This build doesn't include the higher-accuracy model, so Standard is used."
            }
            let unsupported = model.seatLanguages.all.filter { $0.cohereCode == nil }
            guard unsupported.isEmpty else {
                let names = unsupported.map(\.info.englishName).joined(separator: " and ")
                return "\(names) isn't supported yet, so Standard is used while it's seated."
            }
            return "Makes about half as many mistakes in English and fewer in Korean, on this phone. Each message takes a moment longer, uses more battery, and doesn't use words to listen for or mark messages that may be misheard."
        }
    }
}
