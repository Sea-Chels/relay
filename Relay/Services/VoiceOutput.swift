@preconcurrency import AVFoundation
import Synchronization

/// Plays Relay's spoken translations through the mic's own audio engine. With echo cancellation on, the
/// engine knows exactly what it played and subtracts it from what the mic hears. Safe to call from any
/// thread: speech audio arrives on the synthesizer's.
final class VoiceOutput: @unchecked Sendable {
    let player = AVAudioPlayerNode()
    /// What the player is connected with; every buffer is converted to it.
    let format: AVAudioFormat
    /// One converter per incoming format; voices differ.
    private let converters = Mutex<[AVAudioFormat: BufferConverter]>([:])

    init(format: AVAudioFormat) {
        self.format = format
    }

    /// `played` runs once the sound has actually left the speaker, not just been handed over. False when
    /// the buffer couldn't be converted (and `played` won't run).
    func play(_ buffer: AVAudioPCMBuffer, played: @escaping @Sendable () -> Void) -> Bool {
        let converted: AVAudioPCMBuffer? = converters.withLock { converters in
            if converters[buffer.format] == nil {
                converters[buffer.format] = try? BufferConverter(from: buffer.format, to: format)
            }
            return converters[buffer.format]?.convert(buffer)
        }
        // Playing a node that's off its engine, or on a stopped one, raises an Objective-C exception
        // Swift can't catch. Listening can stop or restart while a reading's buffers are still coming.
        guard let converted, converted.frameLength > 0, player.engine?.isRunning == true else { return false }
        player.scheduleBuffer(converted, completionCallbackType: .dataPlayedBack) { _ in played() }
        if !player.isPlaying { player.play() }
        return true
    }

    func stop() {
        player.stop()
    }
}
