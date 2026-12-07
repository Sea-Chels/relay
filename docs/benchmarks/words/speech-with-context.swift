import AVFoundation
import Foundation
import Speech

// Usage: ctx LOCALE WORDS(comma-separated, or "-") FILE...  Prints one transcript per file.
let args = CommandLine.arguments
let words = args[2] == "-" ? [] : args[2].split(separator: ",").map(String.init)
guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: args[1])) else { exit(1) }
let probe = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
    FileHandle.standardError.write(Data("installing assets\n".utf8))
    try await request.downloadAndInstall()
}
for path in args.dropFirst(3) {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) {
        try await analyzer.prepareToAnalyze(in: format)
    }
    if !words.isEmpty {
        let context = AnalysisContext()
        context.contextualStrings[.general] = words
        try await analyzer.setContext(context)
    }
    let collector = Task {
        var text = ""
        for try await result in transcriber.results where result.isFinal { text += String(result.text.characters) }
        return text
    }
    try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
    print(try await collector.value.trimmingCharacters(in: .whitespacesAndNewlines))
}
