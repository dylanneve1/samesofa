import Foundation

// MARK: Settings

/// Settings ▸ Sounds ▸ Interface sounds, each person's own. Off is
/// silence: no Classic sounds and no festive ones either.
public enum InterfaceSoundSet: String, CaseIterable, Sendable {
    case off, classic

    /// Classic unless this person chose Off.
    public init(stored: String?) { self = stored.flatMap(Self.init(rawValue:)) ?? .classic }
}

/// Settings ▸ Sounds ▸ Volume.
public enum InterfaceSoundLevel: String, CaseIterable, Sendable {
    case quiet, normal

    public init(stored: String?) { self = stored.flatMap(Self.init(rawValue:)) ?? .normal }

    public var gain: Double { self == .quiet ? 0.5 : 1 }
}

// MARK: Rules

/// Something this Mac already knows has happened. Nothing here is ever sent.
public enum InterfaceEvent: Equatable, Sendable {
    /// The first screen shows for the first time since the app opened.
    case appOpened(festiveWelcomeDue: Bool)
    case partnerJoined, partnerLeft, callConnected
    case filmLoaded, play, pause, seek, filmFinished
    case chatSent, chatReceived
    case reaction(emoji: String, fromPartner: Bool)
    /// "Can't do that": a code that doesn't work, a server out of reach, a picture this Mac can't read.
    case refused
    case connectionDropped, reconnected
}

/// Where the call is, as far as the sounds care.
public enum CallStage: Equatable, Sendable {
    case other, waiting, connecting, together
    /// The guest's room ended because the partner left or closed it.
    case partnerGone
    /// The room ended with a problem to tell ("That code doesn't look right", "Couldn't reach the server").
    case failed
}

public struct InterfaceSoundState: Equatable, Sendable {
    public var set: InterfaceSoundSet
    public var level: InterfaceSoundLevel
    /// The seasonal theme is on now and its "Festive sounds" switch is on.
    public var festive: Bool
    /// The system's "Play user interface sound effects".
    public var systemUISounds: Bool
    public var outputMuted: Bool
    /// A film is on screen and playing (just before the event).
    public var filmPlaying: Bool

    public init(set: InterfaceSoundSet = .classic, level: InterfaceSoundLevel = .normal, festive: Bool = false,
                systemUISounds: Bool = true, outputMuted: Bool = false, filmPlaying: Bool = false) {
        self.set = set
        self.level = level
        self.festive = festive
        self.systemUISounds = systemUISounds
        self.outputMuted = outputMuted
        self.filmPlaying = filmPlaying
    }
}

public enum InterfaceSound: Hashable, Sendable {
    case classic(ClassicSound)
    case festive(FestiveSound)

    public var name: String {
        switch self {
        case .classic(let s): return s.rawValue
        case .festive(let s): return "festive " + s.rawValue
        }
    }
}

/// A sound to play now, and how loud (1: the set's normal level).
public struct InterfaceCue: Equatable, Sendable {
    public let sound: InterfaceSound
    public let gain: Double
}

public enum InterfaceSoundRules {
    /// While a film plays the few sounds that may still play are this much quieter.
    public static let duringFilmGain = 0.5
    /// The call connecting right after the partner arrived says nothing more.
    public static let connectedQuietAfterJoin = 3.0

    /// The one place that decides whether an event makes a sound, which, and how loud.
    public static func cue(for event: InterfaceEvent, in state: InterfaceSoundState) -> InterfaceCue? {
        guard state.set != .off, state.systemUISounds, !state.outputMuted else { return nil }
        if state.filmPlaying, !allowedDuringFilm(event) { return nil }
        var gain = state.level.gain
        if state.filmPlaying { gain *= duringFilmGain }
        return InterfaceCue(sound: sound(for: event, festive: state.festive), gain: gain)
    }

    /// The film is the point: while it plays only a reaction, a message from the
    /// partner, the connection dropping and coming back, and a pause click.
    public static func allowedDuringFilm(_ event: InterfaceEvent) -> Bool {
        switch event {
        case .reaction, .chatReceived, .connectionDropped, .reconnected, .pause: return true
        default: return false
        }
    }

    /// Classic everywhere; with the festive sounds on, the festive set takes the
    /// welcome (once a day), the partner arriving and the six festive reactions.
    public static func sound(for event: InterfaceEvent, festive: Bool) -> InterfaceSound {
        switch event {
        case .appOpened(let welcomeDue):
            return festive && welcomeDue ? .festive(.welcome) : .classic(.hello)
        case .partnerJoined: return festive ? .festive(.partnerJoined) : .classic(.knock)
        case .reaction(let emoji, _):
            if festive, let f = FestiveSoundPolicy.sound(forReaction: emoji) { return .festive(f) }
            return .classic(.boing)
        case .partnerLeft: return .classic(.bye)
        case .callConnected: return .classic(.link)
        case .filmLoaded: return .classic(.reel)
        case .play: return .classic(.play)
        case .pause: return .classic(.pause)
        case .seek: return .classic(.tick)
        case .filmFinished: return .classic(.fin)
        case .chatSent: return .classic(.send)
        case .chatReceived: return .classic(.receive)
        case .refused: return .classic(.nope)
        case .connectionDropped: return .classic(.drop)
        case .reconnected: return .classic(.back)
        }
    }

    /// The event, if any, when the call moves from one stage to another.
    public static func event(from old: CallStage, to new: CallStage) -> InterfaceEvent? {
        switch (old, new) {
        case (.waiting, .connecting), (.waiting, .together): return .partnerJoined
        case (.connecting, .together): return .callConnected
        case (.together, .waiting), (.together, .partnerGone), (.connecting, .partnerGone): return .partnerLeft
        case (_, .failed) where old != .failed: return .refused
        default: return nil
        }
    }

    /// The host hears the partner arrive; the "connected" a moment later would be one sound too many.
    public static func connectedSoundWanted(secondsSincePartnerJoined: Double?) -> Bool {
        guard let s = secondsSincePartnerJoined else { return true }
        return s >= connectedQuietAfterJoin
    }
}

// MARK: The Classic sounds

/// The Classic set: little beeps, boings, clicks and chimes in the
/// spirit of a 1980s desktop computer. All made here, note by note, from
/// square, pulse, triangle and sine waves, a two-operator FM tone and a
/// little noise; none is a recording or a copy of any computer's own sounds.
/// Each is drawn at 22,050 Hz, rounded to 8 bits (the gentle grain on the
/// tails is that), then doubled to 44,100 Hz with straight-line steps between
/// samples and brought to its peak level. Mono.
public enum ClassicSound: String, CaseIterable, Sendable {
    /// The app opens: a rolled G–D–A–B over a small "power on" blip.
    case hello
    /// The partner arrives: two pulse-wave blips up a sixth.
    case knock
    /// The partner leaves: two triangle notes down a fifth.
    case bye
    /// The call connects: an FM "bloop" sliding up, then a little ting.
    case link
    /// A film is loaded: three projector ticks and a ping.
    case reel
    case play, pause
    /// A seek or a skip while paused.
    case tick
    case send, receive
    /// A reaction, sent or received: a spring.
    case boing
    /// The film reaches its end: a short "ta-da".
    case fin
    /// Can't do that: a low buzzy bonk, down a tritone.
    case nope
    /// The connection drops: a soft staircase down. Comes back: up again.
    case drop, back

    /// What each one is for, in a few words (the listening list, the PR).
    public var purpose: String {
        switch self {
        case .hello: return "the app opens"
        case .knock: return "your partner joins the room"
        case .bye: return "your partner leaves"
        case .link: return "the call connects"
        case .reel: return "a film is chosen and loaded"
        case .play: return "play"
        case .pause: return "pause"
        case .tick: return "a seek or skip (while paused)"
        case .send: return "you send a chat message"
        case .receive: return "a chat message arrives"
        case .boing: return "a reaction, sent or received"
        case .fin: return "the film reaches its end"
        case .nope: return "can't do that (an error)"
        case .drop: return "the connection drops"
        case .back: return "the connection is back"
        }
    }

    /// What the app plays.
    public static let sampleRate = 44_100.0
    /// What the sounds are drawn at, before the 8-bit rounding.
    public static let synthRate = 22_050.0

    /// Peak level of the file. Low: these play next to a film and a call, and on
    /// speakers can reach the microphone.
    public var peakDBFS: Double {
        switch self {
        case .tick: return -28
        case .play, .pause: return -26
        case .drop, .bye, .hello: return -23
        case .nope: return -25
        case .fin, .back, .reel: return -22
        default: return -21
        }
    }

    public var duration: Double { Double(samples().count) / Self.sampleRate }

    /// The samples at 44.1 kHz, -1 ... 1, peak-normalised to `peakDBFS`.
    public func samples() -> [Float] {
        var s = Synth()
        switch self {
        case .hello:
            s.length(1.3)
            // A tiny power-on blip, then G4 D5 A5 B5 rolled 75 ms apart and left to ring.
            s.tone(at: 0, length: 0.035, wave: .pulse(0.25), freq: { _ in 1568 }, decay: 0.02, gain: 0.35)
            for (i, f) in [392.0, 587.33, 880.0, 987.77].enumerated() {
                let at = 0.05 + 0.075 * Double(i)
                s.tone(at: at, length: 1.25 - at, wave: .triangle, freq: { t in f * (1 + 0.004 * sin(2 * .pi * 5.5 * t) * min(1, t / 0.3)) },
                       decay: 0.42 - 0.04 * Double(i), gain: 0.55)
            }
            // A quiet square an octave under the first note, for body.
            s.tone(at: 0.05, length: 0.6, wave: .square, freq: { _ in 196 }, decay: 0.14, gain: 0.12)
        case .knock:
            s.length(0.34)
            s.tone(at: 0, length: 0.075, wave: .pulse(0.25), freq: { t in 659.25 * (1 + 0.03 * exp(-t / 0.01)) }, decay: 0.06, gain: 0.8)
            s.tone(at: 0.085, length: 0.24, wave: .pulse(0.25), freq: { t in 1108.73 * (1 + 0.03 * exp(-t / 0.01)) }, decay: 0.09, gain: 0.8)
        case .bye:
            s.length(0.4)
            s.tone(at: 0, length: 0.09, wave: .triangle, freq: { _ in 880 }, decay: 0.08, gain: 0.9)
            s.tone(at: 0.1, length: 0.28, wave: .triangle, freq: { _ in 587.33 }, decay: 0.12, gain: 0.9)
        case .link:
            s.length(0.32)
            s.fm(at: 0, length: 0.13, carrier: { t in 330 * pow(3, min(1, t / 0.11)) }, ratio: 2, index: { t in 3 * exp(-t / 0.05) }, decay: 0.08, gain: 0.8)
            s.tone(at: 0.13, length: 0.18, wave: .sine, freq: { _ in 1318.5 }, decay: 0.06, gain: 0.55)
        case .reel:
            s.length(0.46)
            for i in 0..<3 {
                s.tone(at: 0.06 * Double(i), length: 0.02, wave: .pulse(0.125), freq: { _ in 1760 }, decay: 0.008, gain: 0.5)
                s.noise(at: 0.06 * Double(i), length: 0.012, gain: 0.25, seed: UInt64(i + 1))
            }
            s.tone(at: 0.2, length: 0.25, wave: .triangle, freq: { _ in 1174.66 }, decay: 0.08, gain: 0.9)
        case .play:
            s.length(0.06)
            s.tone(at: 0, length: 0.05, wave: .square, freq: { t in 900 * pow(1.6, min(1, t / 0.03)) }, decay: 0.015, gain: 1)
        case .pause:
            s.length(0.09)
            s.noise(at: 0, length: 0.006, gain: 0.5, seed: 7)
            s.tone(at: 0, length: 0.02, wave: .square, freq: { _ in 700 }, decay: 0.008, gain: 0.8)
            s.noise(at: 0.045, length: 0.006, gain: 0.4, seed: 8)
            s.tone(at: 0.045, length: 0.03, wave: .square, freq: { _ in 520 }, decay: 0.01, gain: 0.7)
        case .tick:
            s.length(0.035)
            s.tone(at: 0, length: 0.015, wave: .square, freq: { _ in 2000 }, decay: 0.005, gain: 0.8)
            s.noise(at: 0, length: 0.005, gain: 0.4, seed: 3)
        case .send:
            s.length(0.14)
            s.tone(at: 0, length: 0.12, wave: .sine, freq: { t in 520 * pow(3, min(1, t / 0.09)) }, decay: 0.05, gain: 1)
        case .receive:
            s.length(0.3)
            s.tone(at: 0, length: 0.07, wave: .triangle, freq: { _ in 1318.5 }, decay: 0.05, gain: 0.85)
            s.tone(at: 0, length: 0.07, wave: .pulse(0.5), freq: { _ in 1318.5 }, decay: 0.03, gain: 0.12)
            s.tone(at: 0.075, length: 0.21, wave: .triangle, freq: { _ in 987.77 }, decay: 0.08, gain: 0.85)
            s.tone(at: 0.075, length: 0.08, wave: .pulse(0.5), freq: { _ in 987.77 }, decay: 0.03, gain: 0.12)
        case .boing:
            s.length(0.42)
            // A spring: a low triangle whose pitch wobbles fast and settles.
            s.tone(at: 0, length: 0.4, wave: .triangle, freq: { t in
                250 * (1 + 0.45 * exp(-t / 0.08)) * (1 + 0.09 * sin(2 * .pi * 15 * t) * exp(-t / 0.3))
            }, decay: 0.13, gain: 1)
        case .fin:
            s.length(0.78)
            s.tone(at: 0, length: 0.09, wave: .triangle, freq: { _ in 440 }, decay: 0.07, gain: 0.75)
            s.tone(at: 0.1, length: 0.09, wave: .triangle, freq: { _ in 587.33 }, decay: 0.07, gain: 0.75)
            for f in [739.99, 880.0] {
                s.tone(at: 0.21, length: 0.55, wave: .triangle, freq: { t in f * (1 + 0.005 * sin(2 * .pi * 6 * t) * min(1, t / 0.2)) }, decay: 0.2, gain: 0.55)
            }
            s.tone(at: 0.21, length: 0.3, wave: .pulse(0.25), freq: { _ in 293.66 }, decay: 0.1, gain: 0.12)
        case .nope:
            s.length(0.27)
            s.tone(at: 0, length: 0.09, wave: .square, freq: { t in 196 * (1 - 0.06 * min(1, t / 0.09)) }, decay: 0.07, gain: 0.8)
            s.tone(at: 0.1, length: 0.16, wave: .square, freq: { t in 138.59 * (1 - 0.06 * min(1, t / 0.16)) }, decay: 0.08, gain: 0.8)
        case .drop:
            s.length(0.5)
            // Eight steps down an octave, 55 ms each, fading.
            s.tone(at: 0, length: 0.48, wave: .triangle, freq: { t in 784 * pow(0.5, (min(7, (t / 0.055).rounded(.down))) / 7) },
                   decay: 0.22, gain: 1)
        case .back:
            s.length(0.46)
            s.tone(at: 0, length: 0.3, wave: .triangle, freq: { t in 392 * pow(2, (min(5, (t / 0.05).rounded(.down))) / 5) }, decay: 0.3, gain: 0.9)
            s.tone(at: 0.3, length: 0.15, wave: .sine, freq: { _ in 1568 }, decay: 0.05, gain: 0.35)
        }
        return s.render(peakDBFS: peakDBFS)
    }

    /// 16-bit PCM WAV of `samples()`, 44.1 kHz mono.
    public func wav() -> Data { pcm16Wav(samples(), rate: Self.sampleRate) }
}

/// 16-bit PCM WAV, mono.
public func pcm16Wav(_ samples: [Float], rate: Double) -> Data {
    let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32_767) }
    var d = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    let bytes = UInt32(pcm.count * 2)
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
    d.append(contentsOf: Array("WAVE".utf8))
    d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
    d.append(contentsOf: Array("data".utf8)); u32(bytes)
    for s in pcm { withUnsafeBytes(of: s.littleEndian) { d.append(contentsOf: $0) } }
    return d
}

/// A very small synthesiser at 22,050 Hz.
private struct Synth {
    enum Wave { case sine, triangle, square, pulse(Double) }

    static let rate = ClassicSound.synthRate
    private var out: [Double] = []

    mutating func length(_ seconds: Double) { out = Array(repeating: 0, count: Int(seconds * Self.rate)) }

    /// One note: a wave whose pitch may move (Hz at time t into the note), a 2 ms
    /// attack, an exponential decay (time constant), and a 4 ms release at its end.
    mutating func tone(at start: Double, length: Double, wave: Wave, freq: (Double) -> Double, decay: Double, gain: Double) {
        let s0 = Int(start * Self.rate), n = Int(length * Self.rate)
        var phase = 0.0
        for j in 0..<n where s0 + j < out.count {
            let t = Double(j) / Self.rate
            phase += freq(t) / Self.rate
            phase -= phase.rounded(.down)
            let v: Double
            switch wave {
            case .sine: v = sin(2 * .pi * phase)
            case .triangle: v = 1 - 4 * abs(phase - 0.5)
            case .square: v = phase < 0.5 ? 1 : -1
            // Zero-mean: the narrow pulse has no DC offset (no thump).
            case .pulse(let duty): v = phase < duty ? 2 * (1 - duty) : -2 * duty
            }
            out[s0 + j] += gain * envelope(j, n, decay) * v
        }
    }

    /// Two-operator FM: a sine carrier whose phase is pushed by a sine modulator at `ratio` × the carrier.
    mutating func fm(at start: Double, length: Double, carrier: (Double) -> Double, ratio: Double, index: (Double) -> Double,
                     decay: Double, gain: Double) {
        let s0 = Int(start * Self.rate), n = Int(length * Self.rate)
        var pc = 0.0, pm = 0.0
        for j in 0..<n where s0 + j < out.count {
            let t = Double(j) / Self.rate
            let f = carrier(t)
            pc += f / Self.rate
            pm += f * ratio / Self.rate
            let v = sin(2 * .pi * pc + index(t) * sin(2 * .pi * pm))
            out[s0 + j] += gain * envelope(j, n, decay) * v
        }
    }

    /// A short burst of white noise (a click's edge).
    mutating func noise(at start: Double, length: Double, gain: Double, seed: UInt64) {
        let s0 = Int(start * Self.rate), n = max(1, Int(length * Self.rate))
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        for j in 0..<n where s0 + j < out.count {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            let x = Double(state % 20_001) / 10_000 - 1
            out[s0 + j] += gain * (1 - Double(j) / Double(n)) * x
        }
    }

    private func envelope(_ j: Int, _ n: Int, _ decay: Double) -> Double {
        let attack = 0.002 * Self.rate, release = 0.004 * Self.rate
        let t = Double(j) / Self.rate
        return min(1, Double(j) / attack) * min(1, Double(n - j) / release) * exp(-t / decay)
    }

    /// 8-bit rounding, doubled to 44.1 kHz, ends faded, peak at `peakDBFS`.
    func render(peakDBFS: Double) -> [Float] {
        let peak = out.map(abs).max() ?? 0
        guard peak > 0 else { return Array(repeating: 0, count: out.count * 2) }
        // 8 bits: 127 steps each side of zero.
        let coarse = out.map { ($0 / peak * 127).rounded() / 127 }
        var fine = [Double](repeating: 0, count: coarse.count * 2)
        for i in coarse.indices {
            let next = i + 1 < coarse.count ? coarse[i + 1] : 0
            fine[2 * i] = coarse[i]
            fine[2 * i + 1] = (coarse[i] + next) / 2
        }
        // 8 ms fade at the end and 1 ms at the start so nothing clicks.
        let tail = min(fine.count, Int(0.008 * ClassicSound.sampleRate))
        for i in 0..<tail { fine[fine.count - 1 - i] *= Double(i) / Double(tail) }
        let head = min(fine.count, Int(0.001 * ClassicSound.sampleRate))
        for i in 0..<head { fine[i] *= Double(i) / Double(head) }
        let top = fine.map(abs).max() ?? 0
        let target = pow(10, peakDBFS / 20)
        return fine.map { Float(top > 0 ? $0 / top * target : 0) }
    }
}
