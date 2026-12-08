import Combine
import Darwin
import Foundation
import SameSofaCore
import SameSofaVideo

/// Watches the call: once every few seconds a light reading (round trip,
/// loss, path) for the evening's report, and, only while "Stats for nerds"
/// is on screen, a full reading once a second (both video streams, audio,
/// the film transfer, playback sync, the echo canceller, CPU, effects).
/// Nothing is kept beyond the call except what the session report sums up.
public final class CallMonitor: ObservableObject {
    /// Everything the overlay shows, at one moment.
    public struct Readout: Equatable {
        public var figures = CallFigures()
        /// This Mac's film against the shared timeline (ms, + ahead), nil when not playing.
        public var timelineOffsetMs: Double?
        /// Guest: the two Macs' films apart, from the host's last heartbeat (ms, + this Mac ahead).
        public var partnerOffsetMs: Double?
        /// The sync clock's best round trip (ms; the guest measures it).
        public var clockRoundTripMs: Double?
        /// Film transfer (bytes per second) and what is left (seconds), when one is running.
        public var transferRate: Double = 0
        public var transferFraction: Double = 1
        public var transferETA: Double?
        public var sending = false
        public var echoReductionDb: Double?
        public var echoDelayMs: Int?
        public var voiceProcessingOn = false
        public var output: String?
        public var microphone: String?
        /// The app's CPU use (100% = one core).
        public var cpuPercent: Double?
        /// Camera effects, per frame (ms), nil when off.
        public var effectsMs: Double?
        public var effectsLevel: String?
        public var updated = Date()
    }

    @Published public private(set) var readout = Readout()
    /// The overlay is on screen: full readings once a second.
    public var detailed = false {
        didSet { if detailed != oldValue { reschedule(); if detailed { sample() } } }
    }
    /// Every light reading (and every full one): for the evening's report.
    public var onSample: ((CallFigures) -> Void)?
    /// Seconds between light readings.
    public var lightInterval: Double = 5 {
        didSet { reschedule() }
    }

    private weak var party: Party?
    private var reader = CallStatsReader()
    private var timer: Timer?
    private var running = false
    private var lastCPU: (cpu: Double, wall: Double)?
    /// How many full readings were made (tests: none while the overlay is hidden).
    public private(set) var detailedSamples = 0
    public private(set) var lightSamples = 0

    init(party: Party) {
        self.party = party
    }

    /// The call is up (or down): readings start (or stop).
    public func setRunning(_ on: Bool) {
        guard on != running else { return }
        running = on
        if !on { reader = CallStatsReader() }
        reschedule()
    }

    private func reschedule() {
        timer?.invalidate()
        timer = nil
        guard running || detailed else { return }
        let t = Timer(timeInterval: detailed ? 1 : lightInterval, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { timer?.invalidate() }

    private func sample() {
        guard let party else { return }
        let full = detailed
        if full { fillLocal(party) }
        guard running || full, let call = party.call else {
            if full { readout.updated = Date() }
            return
        }
        call.statistics { [weak self] entries in
            guard let self, !entries.isEmpty else { return }
            let figures = self.reader.read(entries)
            if full {
                self.detailedSamples += 1
                self.readout.figures = figures
                self.readout.updated = Date()
            } else {
                self.lightSamples += 1
            }
            self.onSample?(figures)
        }
    }

    /// The figures that don't come from WebRTC.
    private func fillLocal(_ party: Party) {
        let playback = party.playback
        var r = readout
        let playing = playback.isLoaded && playback.intendsToPlay && !playback.isHeld
        r.timelineOffsetMs = playing ? (playback.currentTime - playback.engine.outputLatency - playback.engine.targetPosition(at: playback.sharedNow)) * 1000 : nil
        r.clockRoundTripMs = party.clockRoundTrip > 0 ? party.clockRoundTrip * 1000 : nil
        r.partnerOffsetMs = nil
        if playing, party.role == .guest, let remote = playback.remoteActual {
            let age = playback.sharedNow - remote.sharedTime
            if age >= 0, age < 3 {
                let partnerNow = remote.position + age + party.clockRoundTrip / 2
                r.partnerOffsetMs = (playback.currentTime - playback.engine.outputLatency - partnerNow) * 1000
            }
        }
        r.transferFraction = party.sharedFilm == nil ? 1 : party.transferFraction
        r.sending = party.role == .host
        r.transferRate = r.transferFraction < 1 ? party.transferRate : 0
        if r.transferFraction < 1, r.transferRate > 0, let film = party.sharedFilm {
            r.transferETA = (1 - r.transferFraction) * Double(film.size) / r.transferRate
        } else {
            r.transferETA = nil
        }
        let hub = party.hub
        let audio = hub.diagnostics()
        r.echoReductionDb = audio.echoReductionDb
        r.echoDelayMs = audio.echoDelayMs
        r.voiceProcessingOn = hub.voiceProcessingActive
        r.output = hub.mode == .live ? "\(hub.outputRoute.kind.rawValue) (\(hub.outputRoute.transport.rawValue))" : "synthetic"
        r.microphone = hub.mode == .live ? audio.inputDevice : "synthetic"
        r.cpuPercent = cpu()
        if let engine = party.settings.videoEffects, engine.settings.isActive {
            let s = engine.stats
            r.effectsMs = s.active ? s.averageMs : nil
            r.effectsLevel = s.active ? s.levelName : nil
        } else {
            r.effectsMs = nil
            r.effectsLevel = nil
        }
        readout = r
    }

    /// CPU time used by the whole app since the last reading, as a share of the wall time.
    private func cpu() -> Double? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        let used = seconds(usage.ru_utime) + seconds(usage.ru_stime)
        let wall = ProcessInfo.processInfo.systemUptime
        defer { lastCPU = (used, wall) }
        guard let last = lastCPU, wall - last.wall > 0.2 else { return nil }
        return (used - last.cpu) / (wall - last.wall) * 100
    }
}
