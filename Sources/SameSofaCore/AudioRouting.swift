import Foundation

// Decisions about the sound path that need no audio hardware: what the
// output is (shown in the ⓘ panel only: the sound path is the same for
// speakers and headphones), how a surround track folds down to the
// two-channel echo reference, and how the reference is kept in step with
// what the output is playing.

/// What the film's sound comes out of.
public enum OutputKind: String, Sendable {
    /// Loudspeakers: the microphone hears the film.
    case speakers
    /// Headphones, AirPods, a headset: the microphone doesn't.
    case headphones
}

/// How the microphone is cleaned of what this Mac's speakers play.
public enum EchoCancellationMode: String, CaseIterable, Sendable {
    /// Apple's voice processing (as in FaceTime) on the call's own sound when
    /// the output is loudspeakers, then SameSofa's canceller (WebRTC AEC3)
    /// for the film and whatever voice processing leaves behind.
    case appleVoiceProcessing
    /// SameSofa's canceller only (as in 1.4.0).
    case sameSofaOnly

    public static let standard = EchoCancellationMode.appleVoiceProcessing

    /// Reads a stored setting; anything unknown is the standard choice.
    public init(stored: String?) {
        self = stored.flatMap(EchoCancellationMode.init(rawValue:)) ?? .standard
    }

    /// Whether Apple's voice processing runs for this output and microphone.
    /// Headphones: the microphone hears no voice to remove, and voice
    /// processing would only colour the microphone and the call's sound.
    public func usesVoiceProcessing(output: OutputKind, microphone: Bool) -> Bool {
        self == .appleVoiceProcessing && output == .speakers && microphone
    }
}

/// Which microphone a call records from. The system's default is never changed.
public enum MicrophoneChoice: Equatable, Hashable, Sendable {
    /// The default microphone, except that a Bluetooth headset's microphone
    /// (or one reached through a USB wireless-headset dongle)
    /// is passed over for a built-in one: recording from the headset switches
    /// it to its telephone mode (HFP), in which the film sounds poor and the
    /// microphone often doesn't work at all.
    case automatic
    /// Whatever macOS's default input is.
    case systemDefault
    /// This device (Core Audio UID); when it isn't there, automatic.
    case device(uid: String)

    public static let standard = MicrophoneChoice.automatic

    public init(stored: String?) {
        switch stored {
        case "system": self = .systemDefault
        case let value? where value.hasPrefix("uid:") && value.count > 4: self = .device(uid: String(value.dropFirst(4)))
        default: self = .automatic
        }
    }

    public var stored: String {
        switch self {
        case .automatic: return "automatic"
        case .systemDefault: return "system"
        case .device(let uid): return "uid:" + uid
        }
    }

    /// A microphone as far as the choice is concerned.
    public struct Candidate: Equatable, Sendable {
        public var id: UInt32
        public var uid: String
        public var transport: OutputRoute.Transport
        public var channels: Int
        /// The device's name, only used to recognise wireless-headset dongles.
        public var name: String
        public init(id: UInt32, uid: String, transport: OutputRoute.Transport, channels: Int, name: String = "") {
            self.id = id
            self.uid = uid
            self.transport = transport
            self.channels = channels
            self.name = name
        }

        /// Recording from this microphone puts a wireless headset into its
        /// telephone mode: a Bluetooth headset, or a USB dongle that carries
        /// one (EPOS BTD 800, Jabra Link 380, Poly BT700), which macOS sees
        /// as a plain USB device.
        public var relaysWirelessHeadset: Bool {
            if transport == .bluetooth { return true }
            guard transport == .usb else { return false }
            let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            return words.contains { Self.dongleWords.contains($0) }
        }

        static let dongleWords: Set<String> = ["btd", "link", "dongle", "bt600", "bt700", "bt800", "wireless", "bluetooth"]
    }

    /// The microphone to record from, given the system's default and every device that can record.
    public func pick(systemDefault current: Candidate?, all: [Candidate]) -> Candidate? {
        let usable = all.filter { $0.channels > 0 }
        switch self {
        case .systemDefault:
            return current.flatMap { $0.channels > 0 ? $0 : nil }
        case .device(let uid):
            if let chosen = usable.first(where: { $0.uid == uid }) { return chosen }
            return MicrophoneChoice.automatic.pick(systemDefault: current, all: all)
        case .automatic:
            guard let current, current.channels > 0 else { return usable.first { $0.transport == .builtIn } }
            guard current.relaysWirelessHeadset else { return current }
            return usable.first { $0.transport == .builtIn } ?? current
        }
    }
}

/// The current sound output, as Core Audio describes it.
public struct OutputRoute: Equatable, Sendable {
    public enum Transport: String, Sendable {
        case builtIn, bluetooth, usb, hdmi, displayPort, airPlay, thunderbolt, virtual, aggregate, other
    }

    public var name: String
    public var transport: Transport
    /// Core Audio data source code of a built-in output, e.g. "hdpn" (headphone jack) or "ispk".
    public var dataSource: String?
    /// The same device also has a microphone (a headset rather than a pair of speakers).
    public var hasInput: Bool

    public init(name: String, transport: Transport, dataSource: String? = nil, hasInput: Bool = false) {
        self.name = name
        self.transport = transport
        self.dataSource = dataSource
        self.hasInput = hasInput
    }

    public static let unknown = OutputRoute(name: "Unknown output", transport: .other)

    static let headphoneWords = ["headphone", "headset", "earphone", "earbud", "airpods", "buds", "earpods"]
    /// Whole words in the names of headsets and of the USB dongles that carry
    /// a wireless headset ("EPOS BTD 800 III", "Jabra Link 380", "Poly BT700").
    static let headsetNameWords: Set<String> = [
        "btd", "link", "epos", "jabra", "sennheiser", "plantronics", "poly", "evolve", "evolve2",
        "hyperx", "arctis", "steelseries", "corsair", "razer", "bt600", "bt700", "dongle", "wireless",
    ]
    static let speakerWords = ["speaker", "display", "monitor", "soundbar", "homepod"]

    /// The name says headphones or a headset.
    var saysHeadphones: Bool {
        let lower = name.lowercased()
        if Self.headphoneWords.contains(where: { lower.contains($0) }) { return true }
        let words = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return words.contains { Self.headsetNameWords.contains($0) }
    }

    public var kind: OutputKind {
        let lower = name.lowercased()
        let saysHeadphones = self.saysHeadphones
        let saysSpeakers = Self.speakerWords.contains { lower.contains($0) }
        switch transport {
        case .builtIn:
            return dataSource == "hdpn" || saysHeadphones ? .headphones : .speakers
        case .bluetooth:
            // Mostly AirPods and headsets; Bluetooth speakers usually say so.
            return saysSpeakers && !saysHeadphones ? .speakers : .headphones
        case .usb:
            // USB headsets have a microphone; DACs, docks and display speakers don't.
            if saysHeadphones { return .headphones }
            if saysSpeakers { return .speakers }
            return hasInput ? .headphones : .speakers
        default:
            return saysHeadphones ? .headphones : .speakers
        }
    }
}

/// How long to wait before trying to start the call's audio again after
/// `failures` failed attempts in a row: 1 s, 2 s, 4 s ... at most 30 s, so
/// that no device that refuses to start can keep Core Audio busy.
public enum RetryBackoff {
    public static let minimum = 1.0
    public static let maximum = 30.0

    public static func delay(afterFailures failures: Int) -> Double {
        guard failures > 0 else { return 0 }
        return min(maximum, minimum * pow(2, Double(min(failures - 1, 16))))
    }
}

/// Failures of something, remembered per key (a set of devices), with a
/// time before which it is not tried again: `base`, twice that, ... at most `maximum`.
public struct FailureMemory<Key: Hashable & Sendable>: Sendable {
    private struct Entry: Sendable {
        var failures: Int
        var retryAt: Double
    }

    private var entries: [Key: Entry] = [:]

    public init() {}

    /// It may be tried now.
    public func allowed(_ key: Key, now: Double) -> Bool { (entries[key]?.retryAt ?? 0) <= now }

    public func failures(_ key: Key) -> Int { entries[key]?.failures ?? 0 }

    /// Records a failure; returns how long until it may be tried again.
    @discardableResult
    public mutating func failed(_ key: Key, now: Double, base: Double, maximum: Double) -> Double {
        let failures = (entries[key]?.failures ?? 0) + 1
        let delay = min(maximum, base * pow(2, Double(min(failures - 1, 16))))
        entries[key] = Entry(failures: failures, retryAt: now + delay)
        return delay
    }

    public mutating func succeeded(_ key: Key) { entries[key] = nil }
    public mutating func removeAll() { entries.removeAll() }
}

/// Where one channel of a film's sound track sits in the room.
public enum ChannelRole: Sendable {
    case left, right, centre, lfe, leftSurround, rightSurround, centreSurround, mono, other
}

/// How much of one source channel goes to the left and right of a stereo fold-down.
public struct StereoGain: Equatable, Sendable {
    public var left: Float
    public var right: Float
    public init(left: Float, right: Float) {
        self.left = left
        self.right = right
    }
}

public enum Downmix {
    /// ITU-R BS.775 fold-down: centre and surrounds at -3 dB, no LFE.
    /// Used for the echo reference and the level meter; the audible downmix
    /// is done by the system's audio output.
    public static func stereoGains(for roles: [ChannelRole]) -> [StereoGain] {
        let half: Float = 0.70710678
        return roles.map { role in
            switch role {
            case .left: return StereoGain(left: 1, right: 0)
            case .right: return StereoGain(left: 0, right: 1)
            case .centre, .mono: return StereoGain(left: half, right: half)
            case .leftSurround: return StereoGain(left: half, right: 0)
            case .rightSurround: return StereoGain(left: 0, right: half)
            case .centreSurround: return StereoGain(left: 0.5, right: 0.5)
            case .lfe, .other: return StereoGain(left: 0, right: 0)
            }
        }
    }

    /// Fallback when the track does not say what its channels are.
    public static func assumedRoles(channelCount: Int) -> [ChannelRole] {
        switch channelCount {
        case 1: return [.mono]
        case 2: return [.left, .right]
        default: return [.left, .right] + Array(repeating: .other, count: max(0, channelCount - 2))
        }
    }
}

/// Keeps a reader in step with a timeline it does not own.
///
/// The echo reference has to be the sound the speakers are playing at the
/// moment the microphone block was recorded. The film's position comes from
/// the player's clock and the voice's from the output device's clock, while
/// blocks are counted on the microphone's clock; the three never agree
/// exactly. The cursor reads contiguously, bends its speed by a fraction of a
/// percent to stay on target, and jumps only when it is far off (seek, pause,
/// device change).
public struct ReferenceCursor: Sendable {
    public private(set) var position: Double?
    /// Samples per second of the timeline being read.
    public var sampleRate: Double
    /// Further off than this (seconds): jump instead of bending.
    public var jumpThreshold = 0.005
    /// Largest speed correction.
    public var maxBend = 0.003

    public init(sampleRate: Double) { self.sampleRate = sampleRate }

    public mutating func reset() { position = nil }

    /// `desired`: where the timeline says the block should start (samples).
    /// `step`: timeline samples per output sample at nominal speed.
    /// Returns where to start reading and the step to use for `frames` samples.
    public mutating func next(desired: Double, step: Double, frames: Int) -> (start: Double, step: Double) {
        guard let current = position, abs(current - desired) <= jumpThreshold * sampleRate else {
            position = desired + step * Double(frames)
            return (desired, step)
        }
        // Close the gap over about a second.
        let bend = min(maxBend, max(-maxBend, (desired - current) / sampleRate))
        let adjusted = step * (1 + bend)
        position = current + adjusted * Double(frames)
        return (current, adjusted)
    }
}
