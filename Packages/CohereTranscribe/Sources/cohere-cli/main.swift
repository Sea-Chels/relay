import CohereTranscribe
import Foundation

// Usage: cohere-cli MODEL_DIR LANGUAGE [--snr DB] CLIP...   (LANGUAGE: en, ko, … or auto; clips 16 kHz mono)
// Prints each clip's time, mean and lowest token probability, and transcript, after one warm-up run.
// --snr mixes seeded white noise in at DB relative to the clip's RMS, as docs/benchmarks/misheard does.
var arguments = Array(CommandLine.arguments.dropFirst())
var snr: Double?
if let flag = arguments.firstIndex(of: "--snr"), arguments.indices.contains(flag + 1) {
    snr = Double(arguments[flag + 1])
    arguments.removeSubrange(flag...flag + 1)
}
guard arguments.count >= 3 else {
    print("usage: cohere-cli MODEL_DIR LANGUAGE [--snr DB] CLIP...")
    exit(2)
}

/// Deterministic, so a rerun mixes in the same noise.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func noisy(_ samples: [Float], snr: Double?) -> [Float] {
    guard let snr, !samples.isEmpty else { return samples }
    var generator = SplitMix(state: 42)
    let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    let noiseRMS = rms / Float(pow(10, snr / 20))
    return samples.map { sample in
        let u1 = Float.random(in: Float.ulpOfOne..<1, using: &generator), u2 = Float.random(in: 0..<1, using: &generator)
        return sample + noiseRMS * (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

let loadStart = Date()
let transcriber = try Transcriber(directory: URL(fileURLWithPath: arguments[0]))
print(String(format: "load %.0f ms", Date().timeIntervalSince(loadStart) * 1000))
let language = arguments[1] == "auto" ? nil : arguments[1]
let clips = try arguments.dropFirst(2).map { ($0, noisy(try Clip.samples(of: URL(fileURLWithPath: $0)), snr: snr)) }
_ = try transcriber.transcribe(clips[0].1, language: language)
for (path, audio) in clips {
    let start = Date()
    let reading = try transcriber.transcribe(audio, language: language)
    print(String(
        format: "%@\t%.0f ms\t%.3f\t%.3f\t%@", (path as NSString).lastPathComponent,
        Date().timeIntervalSince(start) * 1000, reading.confidence ?? 0, reading.lowestProbability ?? 0, reading.text
    ))
}
