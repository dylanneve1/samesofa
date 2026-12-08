import Foundation

/// Settings ▸ Appearance ▸ Seasonal theme (1.7). Each person's own: it is
/// never sent to the partner, and the two Macs may well differ.
public enum SeasonalThemeSetting: String, CaseIterable, Sendable {
    /// On from 1 December to 6 January (the Mac's own calendar and time zone).
    case automatic
    case alwaysOn
    case off

    /// From what UserDefaults holds (anything unknown or missing: automatic).
    public init(stored: String?) {
        self = stored.flatMap(SeasonalThemeSetting.init(rawValue:)) ?? .automatic
    }
}

/// When the winter look is on, and what the first screen says.
public enum SeasonalTheme {
    /// 1 December to 6 January, both included, on `calendar`'s local date.
    public static func isSeason(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.month, .day], from: date)
        guard let month = c.month, let day = c.day else { return false }
        return month == 12 || (month == 1 && day <= 6)
    }

    public static func isActive(_ setting: SeasonalThemeSetting, on date: Date, calendar: Calendar = .current) -> Bool {
        switch setting {
        case .alwaysOn: return true
        case .off: return false
        case .automatic: return isSeason(date, calendar: calendar)
        }
    }

    /// A small line under the name on the first screen, for the day it is.
    public static func greeting(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        switch (c.month ?? 0, c.day ?? 0) {
        case (12, 1...23): return "Happy December, you two"
        case (12, 24): return "Happy Christmas Eve, you two"
        case (12, 25...26): return "Happy Christmas, you two"
        case (12, 31): return "Happy New Year's Eve, you two"
        case (1, 1...6): return "Happy New Year, you two"
        default: return "Cosy evenings, you two"
        }
    }

    /// Nights left before Christmas Day, from 1 to 24 December (on the 24th: 1),
    /// on `calendar`'s local date; nil on any other day (Christmas has come, or
    /// it isn't December). Counted by calendar day, so a change of clocks or a
    /// late hour makes no difference.
    public static func sleepsUntilChristmas(_ date: Date, calendar: Calendar = .current) -> Int? {
        let c = calendar.dateComponents([.month, .day], from: date)
        guard c.month == 12, let day = c.day, (1...24).contains(day) else { return nil }
        return 25 - day
    }

    /// "12 sleeps till Christmas", "One more sleep", or nil.
    public static func countdown(for date: Date, calendar: Calendar = .current) -> String? {
        guard let n = sleepsUntilChristmas(date, calendar: calendar) else { return nil }
        return n == 1 ? "one more sleep" : "\(n) sleeps till Christmas"
    }

    /// 25 December on `calendar`'s local date.
    public static func isChristmasDay(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.month, .day], from: date)
        return c.month == 12 && c.day == 25
    }
}

/// The reactions that can be sent and shown. The festive ones (1.7) are offered
/// only while this person's seasonal theme is on, but are always accepted from a
/// partner, whatever their theme. Every version drops a reaction it doesn't know
/// (1.4 to 1.6 accept only `standard`, 1.7.0 `standard` + `festive170`), so a
/// newer one sent to them is simply not shown there: the wire message is the
/// same `reaction(emoji:)` as a heart.
public enum Reactions {
    public static let standard = ["❤️", "😂", "😮", "😢", "👏", "🍿"]
    /// The four that 1.7.0 knows: a tree, a snowman, a present, a snowflake.
    public static let festive170 = ["🎄", "⛄", "🎁", "❄️"]
    /// 1.7.1 adds a bell and a hot chocolate (1.7.0 and older don't show them).
    public static let festive = festive170 + ["🔔", "☕"]

    /// Can be sent, and is shown when it arrives.
    public static func isKnown(_ emoji: String) -> Bool {
        standard.contains(emoji) || festive.contains(emoji)
    }

    /// What the reactions row offers.
    public static func offered(festiveTheme: Bool) -> [String] {
        festiveTheme ? standard + festive : standard
    }
}

/// What a festive reaction does of its own kind on its way across the screen
/// (the standard six only float up). Pure numbers, so it can be tested.
public enum ReactionFlourish: String, CaseIterable, Sendable {
    /// ❄️ appears high up, then drifts and spins down.
    case snowflake
    /// 🎁 hops up, lands with a squash and pops a few sparkles.
    case present
    /// 🎄 rises and its lights come on, with a star sparkle on top.
    case tree
    /// ⛄ rises with a wobble that settles.
    case snowman
    /// 🔔 rises swinging from its top, rings drawn around it.
    case bell
    /// ☕ rises slowly, steaming.
    case cocoa

    public init?(emoji: String) {
        switch emoji {
        case "❄️": self = .snowflake
        case "🎁": self = .present
        case "🎄": self = .tree
        case "⛄": self = .snowman
        case "🔔": self = .bell
        case "☕": self = .cocoa
        default: return nil
        }
    }
}

/// Where a festive reaction is `t` seconds after it appeared, relative to
/// where an ordinary one starts (its bottom), in points and degrees.
public struct ReactionPose: Equatable, Sendable {
    /// How far up, as a fraction of the distance an ordinary reaction rises.
    public var lift: Double = 0
    /// Sideways, in points (positive: right).
    public var dx: Double = 0
    public var scaleX: Double = 1
    public var scaleY: Double = 1
    /// Degrees, clockwise.
    public var rotation: Double = 0
    /// 0 (top) or 1 (bottom): which end it swings or wobbles about.
    public var anchorY: Double = 0.5
    public var opacity: Double = 1
    /// 0 ... 1: the extra drawing (sparkles, lights, rings, steam), 0 when there is none.
    public var effect: Double = 0

    public init() {}
}

public enum ReactionMotion {
    /// The whole life of a reaction on screen (Party.reactionLifetime).
    public static let lifetime = 3.2

    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    private static func easeOut(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 2.4) }
    private static func easeInOut(_ x: Double) -> Double { let u = clamp(x); return u * u * (3 - 2 * u) }

    /// Fades in over the first 0.2 s and out from 2.2 s to 2.9 s, like the others.
    private static func fade(_ t: Double) -> Double {
        clamp(t / 0.2) * (1 - easeInOut((t - 2.2) / 0.7))
    }

    public static func pose(_ kind: ReactionFlourish, at t: Double, drift: Double = 0) -> ReactionPose {
        var p = ReactionPose()
        let t = min(max(0, t), lifetime)
        p.opacity = fade(t)
        let grow = 0.4 + 0.6 * easeOut(t / 0.5)
        switch kind {
        case .snowflake:
            // Appears near the top of the rise, then drifts down, spinning and swaying.
            p.lift = 1.0 - 0.8 * easeInOut(t / 2.9)
            p.dx = 22 * sin(t * 2.3) + drift * 0.3
            p.rotation = t * 140
            p.scaleX = 0.6 + 0.4 * easeOut(t / 0.4)
            p.scaleY = p.scaleX
            p.effect = clamp(t / 0.6) * (1 - clamp((t - 2.4) / 0.6))
        case .present:
            // A quick hop up, a landing squash at about 0.9 s, sparkles from 1.0 s.
            let hop = easeOut(t / 0.85) * 0.55
            let land = (t - 0.85) / 0.45
            let squash = (0...1).contains(land) ? sin(.pi * land) : 0
            p.lift = hop + (t > 0.85 ? 0.22 * easeOut((t - 0.85) / 2.0) : 0) + 0.05 * squash
            p.scaleX = grow * (1 + 0.16 * squash)
            p.scaleY = grow * (1 - 0.2 * squash)
            p.anchorY = 1
            p.dx = drift * 0.5 * easeOut(t / 3)
            p.effect = clamp((t - 0.95) / 1.15)
        case .tree:
            p.lift = 0.65 * easeOut(t / 1.3)
            p.scaleX = grow
            p.scaleY = grow
            p.dx = drift * 0.4 * easeOut(t / 3)
            // Lights come on from 0.5 s to 1.4 s.
            p.effect = clamp((t - 0.5) / 0.9)
        case .snowman:
            p.lift = 0.6 * easeOut(t / 1.4)
            p.scaleX = grow
            p.scaleY = grow
            p.anchorY = 1
            p.rotation = 13 * sin(t * 7.5) * exp(-0.9 * t)
            p.dx = drift * 0.5 * easeOut(t / 3)
        case .bell:
            p.lift = 0.62 * easeOut(t / 1.3)
            p.scaleX = grow
            p.scaleY = grow
            p.anchorY = 0
            p.rotation = 24 * sin(t * 6.8) * exp(-0.55 * t)
            p.dx = drift * 0.4 * easeOut(t / 3)
            // The rings show while it still swings.
            p.effect = clamp(t / 0.3) * (1 - clamp((t - 1.6) / 0.8))
        case .cocoa:
            p.lift = 0.5 * easeOut(t / 2.2)
            p.scaleX = grow
            p.scaleY = grow
            p.dx = drift * 0.3 * easeOut(t / 3)
            // Steam rises the whole time (the drawing loops on t itself).
            p.effect = clamp((t - 0.3) / 0.5)
        }
        return p
    }
}

// MARK: Festive sounds

/// Settings ▸ Appearance ▸ Festive sounds (1.7.1), each person's own.
public enum FestiveSoundPolicy {
    /// A festive sound is played only when every one of these allows it.
    public static func shouldPlay(themeOn: Bool, soundsSwitch: Bool, systemUISounds: Bool, outputMuted: Bool) -> Bool {
        themeOn && soundsSwitch && systemUISounds && !outputMuted
    }

    /// The sound for a reaction that has just appeared (sent or received), nil for the standard six.
    public static func sound(forReaction emoji: String) -> FestiveSound? {
        switch ReactionFlourish(emoji: emoji) {
        case .snowflake?: return .sparkle
        case .present?: return .pop
        case .tree?: return .treeChime
        case .snowman?: return .crunch
        case .bell?: return .sleighBells
        case .cocoa?: return .clink
        case nil: return nil
        }
    }

    /// The day key of the lobby's once-a-day welcome ("2026-12-08", local date).
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The welcome jingle plays the first time the lobby shows on a given day.
    public static func welcomeDue(lastPlayed: String?, now: Date, calendar: Calendar = .current) -> Bool {
        lastPlayed != dayKey(now, calendar: calendar)
    }
}

/// Short, soft sounds made here from sine partials and filtered noise; no
/// recordings. Mono, 44.1 kHz.
public enum FestiveSound: String, CaseIterable, Sendable {
    case sparkle, pop, treeChime, crunch, sleighBells, clink
    /// The partner arrives on the waiting screen.
    case partnerJoined
    /// The first time the lobby opens on a day.
    case welcome

    public static let sampleRate = 44_100.0

    /// The samples, -1 ... 1, peak-normalised to `peakDBFS`.
    public func samples() -> [Float] {
        var out: [Double]
        switch self {
        case .sparkle:
            // Four tiny bell pings climbing C7 E7 G7 C8, 60 ms apart.
            out = Self.silence(0.42)
            for (i, f) in [2093.0, 2637.0, 3136.0, 4186.0].enumerated() {
                Self.bell(&out, at: 0.06 * Double(i), freq: f, decay: 0.09, partials: [(1, 1), (2.76, 0.18)], gain: 1 - 0.12 * Double(i))
            }
        case .pop:
            // A soft cork pop (a falling sine, 45 ms) and a two-ping sparkle after it.
            out = Self.silence(0.34)
            Self.sweep(&out, at: 0, from: 820, to: 210, length: 0.045, gain: 1)
            Self.bell(&out, at: 0.085, freq: 3136, decay: 0.07, partials: [(1, 1)], gain: 0.32)
            Self.bell(&out, at: 0.13, freq: 4186, decay: 0.06, partials: [(1, 1)], gain: 0.26)
        case .treeChime:
            // Three soft chime tones, G5 B5 D6, 90 ms apart, ringing out.
            out = Self.silence(0.95)
            for (i, f) in [783.99, 987.77, 1174.66].enumerated() {
                Self.bell(&out, at: 0.09 * Double(i), freq: f, decay: 0.32, partials: [(1, 1), (2.0, 0.22), (3.01, 0.08)], gain: 0.85)
            }
        case .crunch:
            // Two soft steps in snow: low-passed noise grains.
            out = Self.silence(0.36)
            Self.grains(&out, at: 0.0, length: 0.11, cutoff: 1800, seed: 3, gain: 1)
            Self.grains(&out, at: 0.18, length: 0.12, cutoff: 1600, seed: 9, gain: 0.85)
        case .sleighBells:
            // Six little jingle-bell hits (inharmonic partials and a breath of noise), unevenly spaced.
            out = Self.silence(0.55)
            for (i, at) in [0.0, 0.055, 0.12, 0.17, 0.245, 0.30].enumerated() {
                let g = [1.0, 0.7, 0.9, 0.6, 0.8, 0.55][i]
                Self.jingle(&out, at: at, gain: g, seed: UInt64(i + 1))
            }
        case .clink:
            // A spoon on a mug: two short high partials.
            out = Self.silence(0.3)
            Self.bell(&out, at: 0, freq: 2960, decay: 0.07, partials: [(1, 1), (1.73, 0.6), (2.9, 0.25)], gain: 1)
            Self.bell(&out, at: 0.11, freq: 2960, decay: 0.05, partials: [(1, 1), (1.73, 0.6)], gain: 0.45)
        case .partnerJoined:
            // A quiet two-note chime, rising a fourth (C6 then F6).
            out = Self.silence(1.0)
            Self.bell(&out, at: 0, freq: 1046.5, decay: 0.35, partials: [(1, 1), (2.0, 0.2), (3.0, 0.06)], gain: 0.9)
            Self.bell(&out, at: 0.16, freq: 1396.9, decay: 0.42, partials: [(1, 1), (2.0, 0.2), (3.0, 0.06)], gain: 0.9)
        case .welcome:
            // A soft celesta-like arpeggio, C6 E6 G6 C7, over a breath of sleigh bells.
            out = Self.silence(1.3)
            for (i, f) in [1046.5, 1318.5, 1568.0, 2093.0].enumerated() {
                Self.bell(&out, at: 0.12 * Double(i), freq: f, decay: 0.38, partials: [(1, 1), (4.0, 0.1)], gain: 0.8)
            }
            for (i, at) in [0.0, 0.12, 0.24, 0.36, 0.48].enumerated() {
                Self.jingle(&out, at: at, gain: 0.18, seed: UInt64(20 + i))
            }
        }
        // Gentle fade at the very end so nothing clicks.
        let tail = min(out.count, Int(0.02 * Self.sampleRate))
        for i in 0..<tail { out[out.count - 1 - i] *= Double(i) / Double(tail) }
        let peak = out.map(abs).max() ?? 0
        let target = pow(10, peakDBFS / 20)
        return out.map { Float(peak > 0 ? $0 / peak * target : 0) }
    }

    /// Peak level of the file. Kept low: these play next to a film and a call.
    public var peakDBFS: Double {
        switch self {
        case .partnerJoined, .welcome: return -24
        case .crunch: return -22
        default: return -20
        }
    }

    public var duration: Double { Double(samples().count) / Self.sampleRate }

    // MARK: Building blocks

    private static func silence(_ seconds: Double) -> [Double] { Array(repeating: 0, count: Int(seconds * sampleRate)) }

    /// A struck tone: sine partials (ratio, level) with an exponential decay (time constant in s).
    private static func bell(_ out: inout [Double], at start: Double, freq: Double, decay: Double, partials: [(Double, Double)], gain: Double) {
        let s0 = Int(start * sampleRate)
        let attack = 0.003 * sampleRate
        for i in s0..<out.count {
            let t = Double(i - s0) / sampleRate
            let env = min(1, Double(i - s0) / attack) * exp(-t / decay)
            if env < 1e-4 && t > 0.01 { break }
            var v = 0.0
            for (k, (ratio, level)) in partials.enumerated() {
                // Higher partials die away faster, as in a real bell.
                v += level * sin(2 * .pi * freq * ratio * t) * exp(-t * Double(k) / decay)
            }
            out[i] += gain * env * v
        }
    }

    /// A sine sliding from one pitch to another, with a quick decay.
    private static func sweep(_ out: inout [Double], at start: Double, from f0: Double, to f1: Double, length: Double, gain: Double) {
        let s0 = Int(start * sampleRate), n = Int(length * sampleRate)
        var phase = 0.0
        for j in 0..<n where s0 + j < out.count {
            let u = Double(j) / Double(n)
            phase += 2 * .pi * (f0 + (f1 - f0) * u) / sampleRate
            let env = min(1, Double(j) / (0.002 * sampleRate)) * pow(1 - u, 2)
            out[s0 + j] += gain * env * sin(phase)
        }
    }

    /// A little jingle bell: four inharmonic partials and a short noise burst.
    private static func jingle(_ out: inout [Double], at start: Double, gain: Double, seed: UInt64) {
        bell(&out, at: start, freq: 2900 + Double(seed % 5) * 90, decay: 0.045,
             partials: [(1, 1), (1.47, 0.7), (2.09, 0.5), (2.73, 0.3)], gain: gain * 0.8)
        grains(&out, at: start, length: 0.03, cutoff: 7000, seed: seed, gain: gain * 0.25)
    }

    /// Noise through a one-pole low-pass, in an envelope that rises and falls.
    private static func grains(_ out: inout [Double], at start: Double, length: Double, cutoff: Double, seed: UInt64, gain: Double) {
        let s0 = Int(start * sampleRate), n = Int(length * sampleRate)
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        let a = exp(-2 * .pi * cutoff / sampleRate)
        // Two low-pass stages (softer, less hiss) and a DC blocker (no thump).
        var y1 = 0.0, y2 = 0.0, last = 0.0, dc = 0.0
        for j in 0..<n where s0 + j < out.count {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            let x = Double(state % 20_001) / 10_000 - 1
            y1 = (1 - a) * x + a * y1
            y2 = (1 - a) * y1 + a * y2
            dc = y2 - last + 0.995 * dc
            last = y2
            let u = Double(j) / Double(n)
            let env = sin(.pi * u) * (0.6 + 0.4 * sin(.pi * 9 * u).magnitude)
            out[s0 + j] += gain * env * dc * 4
        }
    }

    /// 16-bit PCM WAV of `samples()`.
    public func wav() -> Data {
        let pcm = samples().map { Int16(max(-1, min(1, $0)) * 32_767) }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(pcm.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(Self.sampleRate)); u32(UInt32(Self.sampleRate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in pcm { withUnsafeBytes(of: s.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }
}
