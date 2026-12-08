import Foundation

/// The quietest level heard over the last `window` seconds, in `block`-long steps. Talking always has
/// short gaps between words that drop close to the room's own level; steady noise never drops below
/// itself. So this follows the background, not the voice, however long someone talks.
public struct QuietestRecent: Sendable {
    public let window: TimeInterval
    public let block: TimeInterval
    private var blocks: [Float] = []
    private var current: Float = .infinity
    private var currentFor: TimeInterval = 0

    public init(window: TimeInterval, block: TimeInterval = 0.1) {
        self.window = window
        self.block = block
    }

    /// Nil until something has been heard.
    public var level: Float? {
        let quietest = min(blocks.min() ?? .infinity, current)
        return quietest.isFinite ? quietest : nil
    }

    public mutating func add(_ level: Float, duration: TimeInterval) {
        current = min(current, level)
        currentFor += duration
        guard currentFor >= block else { return }
        blocks.append(current)
        let kept = max(1, Int((window / block).rounded()))
        if blocks.count > kept { blocks.removeFirst(blocks.count - kept) }
        (current, currentFor) = (.infinity, 0)
    }
}
