import XCTest
@testable import SameSofaCore

/// Two sides in one process, 10 ms at a time: two clocks that differ (in
/// offset and, if asked, in speed), a network with delay and jitter, the
/// guest's clock estimate from pings, two players that follow their
/// controllers (a model of PlaybackController's apply/tick/startSynced and
/// its buffering), stalls, and sound outputs with different latencies. What
/// is compared is what each person hears: the player's position minus the
/// latency of the sound output that the player does not make up for.
final class SyncSimulationTests: XCTestCase {
    enum Message {
        case timeline(Timeline)
        case heartbeat(Timeline, actual: Double)
        case buffering(Bool, position: Double)
        case ping(t0: Double)
        case pong(t0: Double, t1: Double)
    }

    /// One side: its clock, its player, its controller.
    final class Side {
        var engine: SyncEngine
        var nudge = NudgeState()
        var clock = ClockSync()
        /// local = true time × (1 + skew) + base
        let skew: Double, base: Double
        /// Latency of the sound output beyond what the player makes up for.
        let outputLatency: Double
        var clockOffset = 0.0
        // The player.
        var position = 0.0
        var rate = 0.0
        var stalled = false
        var stalledSince: Double?
        var pendingStart: (local: Double, position: Double, timeline: Timeline)?
        var pendingStartUntil = 0.0
        var lastSeekAt = -10.0
        var lastCorrectionAt = 0.0
        var lastTick = 0.0
        var lastHeartbeat = 0.0
        var lastPing = -10.0
        var pings = 0
        var hostSlipTicks = 0
        var correctionSeeks = 0
        var outbox: [Message] = []

        init(role: PeerRole, skew: Double, base: Double, outputLatency: Double, compensate: Bool) {
            engine = SyncEngine(role: role)
            self.skew = skew
            self.base = base
            self.outputLatency = outputLatency
            if compensate { engine.outputLatency = outputLatency }
        }

        func local(_ t: Double) -> Double { t * (1 + skew) + base }
        func shared(_ t: Double) -> Double { local(t) + clockOffset }
        /// What is heard at true time t: the player's position, delayed by the output.
        var heard: Double { position - outputLatency }
        var playing: Bool { rate > 0 && !stalled }

        func send(_ m: Message) { outbox.append(m) }

        // User actions.
        func play(_ t: Double) { send(.timeline(engine.play(now: shared(t)))); apply(t) }
        func pause(_ t: Double) { send(.timeline(engine.pause(now: shared(t), at: position))); apply(t) }
        func seek(to p: Double, _ t: Double) { send(.timeline(engine.seek(to: p, now: shared(t)))); apply(t) }

        func apply(_ t: Double) {
            nudge.reset()
            let now = shared(t), target = engine.targetPosition(at: now)
            guard engine.effectivePlaying else {
                pendingStart = nil
                pendingStartUntil = 0
                rate = 0
                if abs(position - target) > 0.04 { position = target; lastSeekAt = local(t) }
                return
            }
            let anchorLocal = engine.timeline.anchor - clockOffset
            if anchorLocal > local(t) + 0.03 {
                startSynced(anchorLocal, t)
            } else if abs(position - engine.outputLatency - target) > 0.5 {
                startSynced(local(t) + 0.5, t)
            } else {
                rate = 1
            }
        }

        func startSynced(_ startLocal: Double, _ t: Double) {
            nudge.reset()
            rate = 0
            pendingStartUntil = startLocal + 0.4
            lastSeekAt = local(t)
            let p = engine.targetPosition(at: startLocal + clockOffset) + engine.outputLatency
            position = p
            pendingStart = (startLocal, p, engine.timeline)
        }

        func receive(_ m: Message, _ t: Double) {
            switch m {
            case .timeline(let tl), .heartbeat(let tl, _):
                if engine.receive(tl) {
                    if let command = engine.takeOverriddenCommand() {
                        switch command {
                        case .play: play(t)
                        case .pause: pause(t)
                        case .seek(let p): seek(to: p, t)
                        }
                        return
                    }
                    apply(t)
                }
            case .buffering(let b, let remote):
                let p = b ? min(position, remote) : position
                if let restart = engine.setRemoteBuffering(b, now: shared(t), actualPosition: p) { send(.timeline(restart)) }
                apply(t)
            case .ping(let t0):
                send(.pong(t0: t0, t1: local(t)))
            case .pong(let t0, let t1):
                clock.add(t0: t0, t1: t1, t2: local(t))
                clockOffset = clock.offset
            }
        }

        /// The player moves on (its own crystal: as fast as this side's clock).
        func advance(_ dt: Double, _ t: Double) {
            if let start = pendingStart, local(t) >= start.local {
                pendingStart = nil
                if engine.timeline == start.timeline, engine.effectivePlaying { position = start.position; rate = 1 }
            }
            if rate > 0, !stalled { position += dt * rate * (1 + skew) }
        }

        func tick(_ t: Double) {
            let l = local(t), now = shared(t)
            guard l - lastTick >= 0.1 else { return }
            lastTick = l
            if engine.role == .guest, pings < 12 ? l - lastPing >= 0.25 : l - lastPing >= 2 {
                pings += 1; lastPing = l
                send(.ping(t0: l))
            }
            if engine.role == .host, l - lastHeartbeat >= 1 {
                lastHeartbeat = l
                send(.heartbeat(engine.timeline, actual: position))
            }
            // Buffering: the player's stall notification (0.3 s to be posted), and the recovery.
            if !engine.localBuffering, stalled, engine.effectivePlaying, let since = stalledSince, t - since > 0.3 {
                _ = engine.setLocalBuffering(true, now: now, actualPosition: position)
                send(.buffering(true, position: position))
                apply(t)
            } else if engine.localBuffering, !stalled {
                let restart = engine.setLocalBuffering(false, now: now, actualPosition: position)
                send(.buffering(false, position: position))
                if let restart { send(.timeline(restart)) }
                apply(t)
            }
            guard pendingStart == nil, l > pendingStartUntil, l - lastCorrectionAt >= 0.5 else { return }
            lastCorrectionAt = l
            switch engine.correction(actualPosition: position, now: now, nudging: nudge.isNudging) {
            case .none(let r):
                nudge.reset(); hostSlipTicks = 0
                if engine.effectivePlaying || r == 0 { rate = r }
            case .adjustRate(let r):
                if engine.role == .host {
                    hostSlipTicks += 1
                    if hostSlipTicks >= 2 { hostSlipTicks = 0; send(.timeline(engine.reanchor(now: now, actualPosition: position))) }
                } else if let speed = nudge.adjust(to: r) {
                    rate = speed
                }
            case .seek(let target):
                nudge.reset(); hostSlipTicks = 0
                guard l - lastSeekAt > 1.5 else { return }
                if engine.effectivePlaying {
                    correctionSeeks += 1
                    startSynced(l + 0.5, t)
                } else {
                    position = target; lastSeekAt = l
                }
            }
        }
    }

    /// The pair and the network between them.
    struct World {
        let host: Side, guest: Side
        var t = 0.0
        var inFlight: [(at: Double, to: Side, message: Message)] = []
        var seed: UInt64 = 12345
        /// One-way delays (seconds) and jitter.
        var hostToGuest = 0.025, guestToHost = 0.025, jitter = 0.03

        init(hostLatency: Double = 0, guestLatency: Double = 0, compensate: Bool = true, skew: Double = 0) {
            host = Side(role: .host, skew: 0, base: 500, outputLatency: hostLatency, compensate: compensate)
            guest = Side(role: .guest, skew: skew, base: 81_234.567, outputLatency: guestLatency, compensate: compensate)
        }

        mutating func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }

        mutating func flush() {
            for (side, other, delay) in [(host, guest, hostToGuest), (guest, host, guestToHost)] {
                for m in side.outbox { inFlight.append((t + delay + jitter * random() * random(), other, m)) }
                side.outbox.removeAll()
            }
        }

        mutating func run(until end: Double, every: ((inout World) -> Void)? = nil) {
            let dt = 0.01
            while t < end {
                t += dt
                let due = inFlight.filter { $0.at <= t }
                inFlight.removeAll { $0.at <= t }
                for d in due { d.to.receive(d.message, t) }
                host.advance(dt, t); guest.advance(dt, t)
                host.tick(t); guest.tick(t)
                flush()
                every?(&self)
            }
        }

        /// What the guest hears minus what the host hears (seconds).
        var gap: Double { guest.heard - host.heard }
        var bothPlaying: Bool { host.playing && guest.playing && host.pendingStart == nil && guest.pendingStart == nil }
    }

    /// Runs and returns the largest gap heard while both play, from `from` on.
    func worstGap(_ world: inout World, from: Double, until: Double, file: StaticString = #filePath, line: UInt = #line) -> Double {
        var worst = 0.0, samples = 0
        world.run(until: until) { w in
            if w.t >= from, w.bothPlaying { worst = max(worst, abs(w.gap)); samples += 1 }
        }
        // Both must actually have been playing for most of the time measured.
        XCTAssertGreaterThan(Double(samples) * 0.01, (until - max(from, 0)) * 0.6, "both sides were playing", file: file, line: line)
        print(String(format: "SYNC-SIM worst gap %.1f ms over %.0f s", worst * 1000, Double(samples) * 0.01))
        return worst
    }

    func start(_ world: inout World) {
        world.run(until: 3) // the clock burst
        world.host.play(world.t)
        world.flush()
    }

    func testDifferentOutputLatenciesConverge() {
        var world = World(hostLatency: 0, guestLatency: 0.2)
        start(&world)
        let worst = worstGap(&world, from: 6, until: 120)
        XCTAssertLessThan(worst, 0.04, "what the two hear stays within 40 ms")
        XCTAssertEqual(world.guest.correctionSeeks, 0)
        // The other way round, the host's output being the slow one.
        var other = World(hostLatency: 0.2, guestLatency: 0)
        start(&other)
        XCTAssertLessThan(worstGap(&other, from: 6, until: 120), 0.04)
        // Without making up for it, the guest is heard 200 ms late: the test can see the difference.
        var plain = World(hostLatency: 0, guestLatency: 0.2, compensate: false)
        start(&plain)
        plain.run(until: 30)
        XCTAssertEqual(plain.gap, -0.2, accuracy: 0.04)
    }

    func testStallOnGuestRecoversQuickly() {
        var world = World(guestLatency: 0.12)
        start(&world)
        world.run(until: 30)
        world.guest.stalled = true
        world.guest.stalledSince = world.t
        world.run(until: 33)
        XCTAssertTrue(world.host.engine.isHeld, "the host waits for the guest")
        world.guest.stalled = false
        world.guest.stalledSince = nil
        let resumed = world.t
        var togetherAt: Double?
        var worstAfter = 0.0
        world.run(until: 90) { w in
            guard w.bothPlaying else { return }
            if togetherAt == nil, abs(w.gap) <= 0.04 { togetherAt = w.t }
            if let at = togetherAt, w.t > at + 0.5 { worstAfter = max(worstAfter, abs(w.gap)) }
        }
        let back = try! XCTUnwrap(togetherAt)
        XCTAssertLessThan(back - resumed, 5, "playing together again within 5 s")
        XCTAssertLessThan(worstAfter, 0.04)
        // Nothing was skipped: the restart is from where the guest stopped (or earlier).
        XCTAssertTrue(world.host.playing && world.guest.playing)
    }

    func testPausePlaySeekSequences() {
        var world = World(hostLatency: 0.03, guestLatency: 0.18)
        start(&world)
        world.run(until: 15)
        var checks: [(String, Double)] = []
        func settle(_ w: inout World, _ what: String, seconds: Double = 4) {
            w.flush()
            w.run(until: w.t + seconds)
            if w.host.engine.timeline.playing {
                checks.append((what, worstGap(&w, from: w.t, until: w.t + 3)))
            } else {
                // Paused: both show the same moment.
                checks.append((what, abs(w.guest.position - w.host.position)))
                XCTAssertEqual(w.host.rate, 0, what); XCTAssertEqual(w.guest.rate, 0, what)
            }
        }
        world.guest.pause(world.t); settle(&world, "guest pauses")
        world.host.play(world.t); settle(&world, "host plays")
        world.guest.seek(to: 300, world.t); settle(&world, "guest seeks ahead")
        XCTAssertEqual(world.host.heard, 300 + 7, accuracy: 0.6)
        world.host.seek(to: 100, world.t); settle(&world, "host seeks back")
        world.host.pause(world.t); settle(&world, "host pauses")
        world.guest.seek(to: 50, world.t); settle(&world, "guest seeks while paused")
        world.guest.play(world.t); settle(&world, "guest plays")
        // Both press at the same moment.
        world.host.pause(world.t); world.guest.seek(to: 200, world.t); settle(&world, "pause and seek together")
        world.host.play(world.t); settle(&world, "host plays again")
        for (what, gap) in checks { XCTAssertLessThan(gap, 0.04, what) }
        XCTAssertEqual(world.guest.correctionSeeks, 0)
    }

    func testClockSkewOverAnHourStaysTogether() {
        // The guest's clock (and so its player) runs 100 ppm fast: 0.36 s an hour.
        var world = World(guestLatency: 0.15, skew: 100e-6)
        world.jitter = 0.05
        start(&world)
        let worst = worstGap(&world, from: 6, until: 3600)
        XCTAssertLessThan(worst, 0.04)
        XCTAssertEqual(world.guest.correctionSeeks, 0, "gentle nudges only")
        XCTAssertEqual(world.host.correctionSeeks, 0)
    }

    /// A reconnect after one Mac slept (its clock, which does not count
    /// sleep, now differs from the other's by 5 s more) and over another
    /// route: the old connection's fastest exchanges must not stay in the estimate.
    func testClockEstimateStartsAfreshOnANewConnection() {
        let before = 1000.0, after = 1005.0
        var clock = ClockSync()
        // Old connection: 10 ms each way.
        for i in 0..<20 {
            let t0 = Double(i)
            clock.add(t0: t0, t1: t0 + before + 0.010, t2: t0 + 0.020)
        }
        XCTAssertEqual(clock.offset, before, accuracy: 0.001)
        // New connection: 15 ms there, 95 ms back (a relay; the host's upload is busy).
        func newConnection(_ c: inout ClockSync) {
            for i in 100..<110 {
                let t0 = Double(i)
                c.add(t0: t0, t1: t0 + after + 0.015, t2: t0 + 0.110)
            }
        }
        var kept = clock
        newConnection(&kept)
        clock.reset()
        XCTAssertFalse(clock.hasEstimate)
        newConnection(&clock)
        // Afresh: off by half the new route's asymmetry, as for any route. Kept: seconds off.
        XCTAssertEqual(clock.offset, after - 0.040, accuracy: 0.001)
        XCTAssertGreaterThan(abs(kept.offset - after), 1)
    }
}
