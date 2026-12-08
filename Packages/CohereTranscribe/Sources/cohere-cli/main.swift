import CohereTranscribe
import Foundation

// Usage: cohere-cli MODEL_DIR LANGUAGE CLIP...   (LANGUAGE: en, ko, … or auto; clips 16 kHz mono)
// Prints each clip's transcript and how long it took, after one warm-up run.
let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    print("usage: cohere-cli MODEL_DIR LANGUAGE CLIP...")
    exit(2)
}

let loadStart = Date()
let transcriber = try Transcriber(directory: URL(fileURLWithPath: arguments[1]))
print(String(format: "load %.0f ms", Date().timeIntervalSince(loadStart) * 1000))
let language = arguments[2] == "auto" ? nil : arguments[2]
let clips = try arguments.dropFirst(3).map { ($0, try Clip.samples(of: URL(fileURLWithPath: $0))) }
_ = try transcriber.transcribe(clips[0].1, language: language)
for (path, audio) in clips {
    let start = Date()
    let text = try transcriber.transcribe(audio, language: language)
    print(String(format: "%@\t%.0f ms\t%@", (path as NSString).lastPathComponent, Date().timeIntervalSince(start) * 1000, text))
}
