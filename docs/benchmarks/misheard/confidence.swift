import AVFoundation
import Foundation
import Speech

// Usage: conf LOCALE SNR_DB|clean FILE...  Mixes white noise in at SNR_DB (relative to the clip's RMS),
// transcribes with Relay's SpeechTranscriber settings, and prints "meanConfidence<TAB>minConfidence<TAB>text".
let args = CommandLine.arguments
let snr = Double(args[2])
guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: args[1])) else { exit(1) }
var generator = SystemRandomNumberGenerator()
func gaussian() -> Float {
    let u1 = Float.random(in: Float.ulpOfOne..<1, using: &generator), u2 = Float.random(in: 0..<1, using: &generator)
    return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
}
func noisy(_ url: URL) throws -> URL {
    guard let snr else { return url }
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    let samples = buffer.floatChannelData![0]
    let count = Int(buffer.frameLength)
    var energy: Float = 0
    for i in 0..<count { energy += samples[i] * samples[i] }
    let rms = sqrt(energy / Float(max(count, 1)))
    let noiseRMS = rms / Float(pow(10, snr / 20))
    for i in 0..<count { samples[i] += noiseRMS * gaussian() }
    let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + ".caf")
    try write(buffer, to: out, rate: file.processingFormat.sampleRate)
    return out
}
func write(_ buffer: AVAudioPCMBuffer, to out: URL, rate: Double) throws {
    let writer = try AVAudioFile(forWriting: out, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true], commonFormat: .pcmFormatFloat32, interleaved: false)
    try writer.write(from: buffer)
    writer.close()
}
for path in args.dropFirst(3) {
    let url = try noisy(URL(fileURLWithPath: path))
    let file = try AVAudioFile(forReading: url)
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let collector = Task {
        var text = AttributedString()
        for try await result in transcriber.results where result.isFinal { text += result.text }
        return text
    }
    try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
    let text = try await collector.value
    var weighted = 0.0, characters = 0, minimum = 1.0
    for run in text.runs {
        guard let confidence = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else { continue }
        let count = text[run.range].characters.count
        weighted += confidence * Double(count); characters += count
        if !String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { minimum = min(minimum, confidence) }
    }
    let mean = characters > 0 ? weighted / Double(characters) : -1
    print(String(format: "%.3f\t%.3f\t", mean, characters > 0 ? minimum : -1) + String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " "))
    if snr != nil { try? FileManager.default.removeItem(at: url) }
}
