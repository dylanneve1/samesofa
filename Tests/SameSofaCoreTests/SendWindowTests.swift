import XCTest
@testable import SameSofaCore

/// A link with a bottleneck rate and a round trip, fed by a sender that keeps
/// `window` bytes outstanding (queued + in flight), in-order like SCTP.
final class SendWindowTests: XCTestCase {
    /// Returns (throughput bytes/s over the last half, worst queue delay seconds over the last half).
    func simulate(rate: Double, rtt: Double, seconds: Double = 20, fixed: Int? = nil) -> (Double, Double) {
        var window = SendWindow()
        let dt = 0.001
        var queued = 0.0              // waiting to go onto the link (what bufferedAmount shows)
        var inFlight: [(Double, Double)] = []  // (acked at, bytes)
        var totalSent: Int64 = 0, delivered = 0.0, deliveredHalf = 0.0, worstDelay = 0.0
        var t = 0.0
        while t < seconds {
            // Acks return: in-flight bytes leave the window.
            inFlight.removeAll { $0.0 <= t }
            let flying = inFlight.reduce(0) { $0 + $1.1 }
            let limit = Double(fixed ?? window.bytes)
            // The sender tops the queue up to the window (bufferedAmount counts queued + unacked in SCTP).
            let outstanding = queued + flying
            if outstanding < limit {
                let add = limit - outstanding
                queued += add; totalSent += Int64(add)
            }
            window.noteQueue(queued: Int(queued + flying), hadMoreToSend: true)
            // The link drains the queue at its rate.
            let out = min(queued, rate * dt)
            queued -= out
            if out > 0 { inFlight.append((t + rtt, out)); delivered += out }
            if t >= seconds / 2 {
                deliveredHalf += out
                worstDelay = max(worstDelay, queued / rate)
            }
            if fixed == nil { window.update(now: t, totalSent: totalSent, queued: Int(queued + flying)) }
            t += dt
        }
        return (deliveredHalf / (seconds / 2), worstDelay)
    }

    func testFixedWindowIsTheOldLimit() {
        let (rate, _) = simulate(rate: 60e6, rtt: 0.035, fixed: 256 * 1024)
        XCTAssertLessThan(rate, 8e6, "the old 256 KiB window caps a 35 ms path near 7 MB/s")
    }

    func testFastLinkWithDelayIsFilled() {
        for rtt in [0.01, 0.035, 0.08, 0.15] {
            let (rate, delay) = simulate(rate: 60e6, rtt: rtt)
            XCTAssertGreaterThan(rate, 60e6 * 0.8, "rtt \(rtt): \(rate / 1e6) MB/s")
            XCTAssertLessThan(delay, 0.3, "rtt \(rtt): film queued \(delay) s ahead of a control message")
        }
    }

    func testSlowLinkKeepsControlQuick() {
        for rtt in [0.02, 0.1] {
            let (rate, delay) = simulate(rate: 1e6, rtt: rtt)
            XCTAssertGreaterThan(rate, 1e6 * 0.8, "rtt \(rtt)")
            XCTAssertLessThan(delay, 0.3, "rtt \(rtt): film queued \(delay) s ahead of a control message on a slow link")
        }
    }
}
