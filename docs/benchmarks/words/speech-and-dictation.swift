import AVFoundation
import Foundation
import Speech

// Usage: both LOCALE WORDS FILE...  One analyzer with both modules; prints "speech | dictation | ms".
let args = CommandLine.arguments
let words = args[2] == "-" ? [] : args[2].split(separator: ",").map(String.init)
let requested = Locale(identifier: args[1])
guard let speechLocale = await SpeechTranscriber.supportedLocale(equivalentTo: requested),
      let dictationLocale = await DictationTranscriber.supportedLocale(equivalentTo: requested) else { print("unsupported"); exit(1) }
for module in [SpeechTranscriber(locale: speechLocale, transcriptionOptions: [], reportingOptions: [], attributeOptions: []) as any SpeechModule,
               DictationTranscriber(locale: dictationLocale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [], attributeOptions: [])] {
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await request.downloadAndInstall() }
}
func collect<S: AsyncSequence>(_ results: S, _ text: @escaping (S.Element) -> (String, Bool)) -> Task<String, Error> where S: Sendable, S.Element: Sendable {
    Task {
        var out = "", pending = ""
        for try await result in results { let (t, final) = text(result); if final { out += t; pending = "" } else { pending = t } }
        return out + pending
    }
}
for path in args.dropFirst(3) {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let speech = SpeechTranscriber(locale: speechLocale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])
    let dictation = DictationTranscriber(locale: dictationLocale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    let modules: [any SpeechModule] = words.isEmpty ? [speech] : [speech, dictation]
    let analyzer = SpeechAnalyzer(modules: modules)
    if !words.isEmpty {
        let context = AnalysisContext()
        context.contextualStrings[.general] = words
        try await analyzer.setContext(context)
    }
    if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) { try await analyzer.prepareToAnalyze(in: format) }
    let a = collect(speech.results) { (String($0.text.characters), $0.isFinal) }
    let b = words.isEmpty ? nil : collect(dictation.results) { (String($0.text.characters), $0.isFinal) }
    let began = ContinuousClock.now
    try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
    let s = try await a.value
    let d = try await b?.value ?? ""
    let ms = (ContinuousClock.now - began).components
    print("\(s.trimmingCharacters(in: .whitespaces)) | \(d.trimmingCharacters(in: .whitespaces)) | \(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000) ms")
}
