import Foundation

/// How much film the sender keeps queued inside WebRTC.
///
/// Throughput is at most window / round trip, so a fixed 256 KiB window
/// caps a 35 ms path at about 7 MB/s. A large window on a slow link, though,
/// is film queued ahead of play/pause/seek if the transport sends in order.
/// So: grow while the queue keeps running dry (the window, not the link, is
/// the limit), and never keep more queued than `maxQueueSeconds` of what
/// actually leaves the queue.
public struct SendWindow: Sendable {
    public static let minimum: Int = 256 * 1024
    public static let maximum: Int = 16 * 1024 * 1024
    /// Most film allowed in the queue, in seconds of the measured send rate.
    public let maxQueueSeconds: Double
    /// Bytes the sender may keep queued now.
    public private(set) var bytes: Int

    private var periodStart: Double?
    private var sentAtStart: Int64 = 0
    private var queuedAtStart: Int = 0
    private var ranDry = false

    public init(maxQueueSeconds: Double = 0.2, initial: Int = SendWindow.minimum) {
        self.maxQueueSeconds = maxQueueSeconds
        bytes = initial
    }

    /// The sender wanted to send but the queue was below a quarter of the window: the link was waiting on us.
    public mutating func noteQueue(queued: Int, hadMoreToSend: Bool) {
        if hadMoreToSend, queued < bytes / 4 { ranDry = true }
    }

    /// Call at least every few hundred ms with the total bytes handed to the
    /// transport and what is still queued. Returns the new window.
    @discardableResult
    public mutating func update(now: Double, totalSent: Int64, queued: Int, period: Double = 0.25) -> Int {
        guard let start = periodStart else {
            periodStart = now; sentAtStart = totalSent; queuedAtStart = queued; ranDry = false
            return bytes
        }
        let elapsed = now - start
        guard elapsed >= period else { return bytes }
        // What actually left the queue (onto the network) in this period.
        let drained = Double(totalSent - sentAtStart) - Double(queued - queuedAtStart)
        let rate = max(0, drained / elapsed)
        let cap = rate * maxQueueSeconds
        if ranDry {
            bytes = Int(min(Double(Self.maximum), max(Double(bytes) * 1.5, cap)))
        } else if rate > 0 {
            bytes = Int(max(Double(Self.minimum), min(Double(Self.maximum), cap)))
        }
        periodStart = now; sentAtStart = totalSent; queuedAtStart = queued; ranDry = false
        return bytes
    }
}
