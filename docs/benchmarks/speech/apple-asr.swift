import AVFoundation
import Foundation
import Speech

// Usage: apple-asr LOCALE LISTFILE OUTPUT
// LISTFILE: one audio path per line. Writes one transcript per line to OUTPUT, and per clip
// "setup_ms<TAB>transcribe_ms<TAB>audio_seconds" to OUTPUT.ms. Same transcriber setup as Relay's
// LanguageStream: no transcription or reporting options, confidence attributes on.
let args = CommandLine.arguments
let requested = Locale(identifier: args[1])
let files = try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n").map(String.init)

func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
    print("unsupported locale \(requested.identifier)"); exit(1)
}
let probe = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])
if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
    print("installing assets for \(locale.identifier)")
    try await request.downloadAndInstall()
}
print("assets ready for \(locale.identifier)")

var transcripts: [String] = []
var timings: [String] = []
for path in files {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let seconds = Double(file.length) / file.processingFormat.sampleRate
    let setupStart = ContinuousClock.now
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) {
        try await analyzer.prepareToAnalyze(in: format)
    }
    let setup = ContinuousClock.now - setupStart
    let start = ContinuousClock.now
    let collector = Task {
        var text = ""
        for try await result in transcriber.results where result.isFinal {
            text += String(result.text.characters)
        }
        return text
    }
    try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
    let text = try await collector.value
    let elapsed = ContinuousClock.now - start
    transcripts.append(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " "))
    timings.append(String(format: "%.1f\t%.1f\t%.2f", milliseconds(setup), milliseconds(elapsed), seconds))
}
try transcripts.joined(separator: "\n").write(toFile: args[3], atomically: true, encoding: .utf8)
try timings.joined(separator: "\n").write(toFile: args[3] + ".ms", atomically: true, encoding: .utf8)
print("done \(transcripts.count)")
