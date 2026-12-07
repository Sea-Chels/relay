import Foundation
import RelayCore

/// Tags each message with who said it. Keeps the recent messages' audio in memory and diarizes it
/// together after every message, because voices are told apart far better across a conversation than
/// one message at a time. The audio lives only here: it is never saved or logged, and it goes when the
/// conversation does.
@MainActor
final class SpeakerTagger {
    /// Called with speaker numbers by message; earlier messages may be renumbered as more is heard.
    var onTags: (([UUID: Int]) -> Void)?

    /// Older messages drop out of the joined audio past this much speech, keeping runs quick. Their tags stay.
    static let windowSeconds: TimeInterval = 120

    private var load: Task<SpeakerTagModel?, Never>?
    private var clips: [(message: UUID, samples: [Float])] = []
    private var numbers: [UUID: Int] = [:]
    private var nextNumber = 1
    private var running: Task<Void, Never>?
    /// A message arrived during a run: run again afterwards with it included.
    private var stale = false
    /// Bumped by `reset`, so a run over the old conversation's audio can't tag the new one.
    private var generation = 0

    /// Starts loading the model if it's installed and not loaded yet.
    func prepare() {
        guard load == nil, SpeakerTagModel.isInstalled() else { return }
        load = Task {
            let began = ContinuousClock.now
            do {
                let model = try await SpeakerTagModel.load()
                Diagnostics.speech.info("speaker model loaded in \(Diagnostics.milliseconds(since: began)) ms")
                return model
            } catch {
                Diagnostics.speech.error("speaker model failed to load: \(error.localizedDescription)")
                return nil
            }
        }
    }

    /// Forgets the audio and numbering for a new conversation; `nextNumber` continues a resumed one.
    func reset(nextNumber: Int) {
        generation += 1
        clips = []
        numbers = [:]
        self.nextNumber = nextNumber
    }

    func add(_ message: UUID, samples: [Float]) {
        guard load != nil, !samples.isEmpty else { return }
        clips.append((message, samples))
        let limit = Int(Self.windowSeconds * SpokenLanguageDetector.sampleRate)
        while clips.count > 1, clips.reduce(0, { $0 + $1.samples.count }) > limit {
            clips.removeFirst()
        }
        schedule()
    }

    private func schedule() {
        guard running == nil else {
            stale = true
            return
        }
        running = Task {
            repeat {
                stale = false
                await tagOnce()
            } while stale
            running = nil
        }
    }

    private func tagOnce() async {
        guard let model = await load?.value else { return }
        let generation = generation
        let window = clips
        let began = ContinuousClock.now
        let (audio, spans) = SpeakerAttribution.join(window.map(\.samples), sampleRate: SpokenLanguageDetector.sampleRate)
        let segments: [SpeakerSpan]
        do {
            segments = try await model.speakers(in: audio)
        } catch {
            Diagnostics.speech.error("speaker tagging failed: \(error.localizedDescription)")
            return
        }
        guard generation == self.generation else { return }
        let clusters = zip(window, spans).compactMap { clip, span in
            SpeakerAttribution.mainSpeaker(in: span, segments: segments).map { (message: clip.message, cluster: $0) }
        }
        let tagged = SpeakerAttribution.stableNumbers(clusters: clusters, previous: numbers, nextNumber: &nextNumber)
        numbers.merge(tagged) { $1 }
        let order = window.map { numbers[$0.message].map(String.init) ?? "-" }.joined(separator: " ")
        Diagnostics.speech.info("""
            speakers: \(window.count) messages, \(Double(audio.count) / SpokenLanguageDetector.sampleRate, format: .fixed(precision: 1))s, \
            \(Set(segments.map(\.speaker)).count) voices in \(Diagnostics.milliseconds(since: began)) ms; \
            numbers \(order, privacy: .public)
            """)
        onTags?(tagged)
    }
}
