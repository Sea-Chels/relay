import CohereTranscribe
import MLX
import os
import SwiftUI

/// Transcribes the bundled clips and logs, per clip, whether the text matches the Mac's and how long it
/// took. Logs carry no transcript text.
@main
struct ProbeApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Cohere probe: see the log").task { await Probe.run() }
        }
    }
}

enum Probe {
    static let log = Logger(subsystem: "com.seachels.relay.cohereprobe", category: "probe")
    /// What mlx-audio on the Mac gave for the same clips and model.
    static let expected = [
        "en": "Please ask Thibaut whether the train to Busan leaves at 7 15 tomorrow morning.",
        "ko": "내일 아침 7시 15분에 부산으로 가는 기차가 출발하는지 물어봐 주세요.",
    ]
    static let runs = 5

    static func run() async {
        do {
            let bundle = Bundle.main.bundleURL
            let loadStart = ContinuousClock.now
            let transcriber = try Transcriber(directory: bundle.appending(path: "Model"))
            log.info("load \(ms(since: loadStart)) ms, memory \(Memory.activeMemory / 1_000_000) MB")
            for language in ["en", "ko"] {
                let audio = try Clip.samples(of: bundle.appending(path: "Clips/\(language).wav"))
                var times: [Int] = []
                var matches = true
                for _ in 0...runs {
                    let start = ContinuousClock.now
                    let text = try transcriber.transcribe(audio, language: language)
                    times.append(ms(since: start))
                    matches = matches && text == expected[language]
                }
                // The first run warms up.
                let timed = times.dropFirst().sorted()
                log.info("""
                    \(language, privacy: .public): matches Mac \(matches), \(audio.count / 16) ms of audio, \
                    first \(times[0]) ms, median \(timed[timed.count / 2]) ms, slowest \(timed.last!) ms
                    """)
            }
            log.info("peak memory \(Memory.peakMemory / 1_000_000) MB")
        } catch {
            log.error("failed: \(String(describing: error), privacy: .public)")
        }
    }

    static func ms(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}
