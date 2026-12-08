import Foundation

// Sofa moments (1.7): with both partners' consent, each Mac listens to its own
// person's cleaned microphone for laughter (Apple's SoundAnalysis, on-device)
// and for how long they chat while the film plays. The two Macs swap the
// film positions of their laughs over the call's encrypted data channel, so
// the recap after the film can say "you both laughed at 0:42:10". Only the
// moments you BOTH laughed are ever shown; one person's laughs on their own
// are not shown to anyone, and talking time is only shown added up for the
// two of you (never who talked more). No audio is kept. Off unless both say
// yes, and either one switching it off stops it on both Macs at once (the
// same rule as conversation notes: `NotesState.active`).

/// A laugh, as a position in the film (seconds).
public struct LaughMark: Codable, Equatable, Sendable {
    public var film: String
    public var at: Double

    public init(film: String, at: Double) {
        self.film = film
        self.at = at
    }
}

/// The moments both of you laughed, from each side's laughs.
public enum SharedLaughs {
    /// How close (film seconds) two laughs must be to count as one shared laugh.
    public static let window = 4.0
    /// Shared laughs closer than this are one moment.
    public static let minimumGap = 20.0

    /// The film positions where both laughed (the earlier of the two laughs), oldest first.
    public static func match(mine: [Double], partner: [Double], window: Double = SharedLaughs.window,
                             minimumGap: Double = SharedLaughs.minimumGap) -> [Double] {
        let a = mine.filter(\.isFinite).sorted(), b = partner.filter(\.isFinite).sorted()
        var out: [Double] = []
        var j = 0
        for t in a {
            while j < b.count, b[j] < t - window { j += 1 }
            guard j < b.count, abs(b[j] - t) <= window else { continue }
            let moment = max(0, min(t, b[j]))
            if let last = out.last, moment - last < minimumGap { continue }
            out.append(moment)
        }
        return out
    }
}

/// Turns the classifier's "laughter" confidence, one reading per analysis window, into laughs:
/// a laugh is two readings in a row over the threshold, and the next one can't start within `gap` seconds.
public struct LaughGate: Sendable {
    public var threshold: Double
    public var gap: Double
    private var above = 0
    private var lastLaugh = -Double.infinity

    public init(threshold: Double = 0.6, gap: Double = 6) {
        self.threshold = threshold
        self.gap = gap
    }

    /// One reading at `time` (seconds, any clock that moves forward). Returns true when a laugh starts.
    public mutating func reading(confidence: Double, at time: Double) -> Bool {
        guard confidence.isFinite, confidence >= threshold else { above = 0; return false }
        above += 1
        guard above == 2, time - lastLaugh >= gap else { return false }
        lastLaugh = time
        return true
    }
}

/// Seconds someone is talking, from the peaks of short blocks of their cleaned microphone.
public struct TalkMeter: Sendable {
    public private(set) var seconds = 0.0
    /// A block whose peak is over this is talk (the same level conversation notes use for "speech").
    public var level: Float = 0.02
    /// A short pause inside a sentence still counts as talking.
    public var hangover = 0.6
    private var quietFor = Double.infinity

    public init() {}

    public mutating func block(peak: Float, duration: Double) {
        guard duration > 0, duration.isFinite else { return }
        if peak > level {
            quietFor = 0
            seconds += duration
        } else {
            if quietFor < hangover { seconds += min(duration, hangover - quietFor) }
            quietFor += duration
        }
    }
}

/// A line someone chose to keep from the evening (from the notes both agreed to).
public struct KeptQuote: Codable, Equatable, Sendable {
    public enum Speaker: String, Codable, Sendable { case me, partner, unknown }
    public var text: String
    public var speaker: Speaker

    public init(text: String, speaker: Speaker) {
        self.text = text
        self.speaker = speaker
    }

    enum CodingKeys: String, CodingKey { case text, speaker }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        speaker = (try? c.decodeIfPresent(String.self, forKey: .speaker)).flatMap { $0.flatMap(Speaker.init(rawValue:)) } ?? .unknown
    }
}

/// The recap of one film in one evening: a "sofa diary" entry, kept with the evening on this Mac.
public struct FilmRecap: Codable, Equatable, Sendable {
    public var film: String
    /// The film's length (seconds; 0: not known).
    public var duration: Double
    /// Film positions where you both laughed (only with Sofa moments on for both).
    public var sharedLaughs: [Double]
    /// Time the film was playing while you were together (seconds).
    public var playingSeconds: Double
    /// Time the film stood paused while you were together (seconds).
    public var pausedSeconds: Double
    /// You two together, talking while the film played (seconds; nil: Sofa moments weren't on).
    public var talkSeconds: Double?
    /// Sofa moments ran for this film (both said yes).
    public var momentsOn: Bool
    /// Quotes this person chose to keep.
    public var keptQuotes: [KeptQuote]

    public init(film: String, duration: Double = 0, sharedLaughs: [Double] = [], playingSeconds: Double = 0, pausedSeconds: Double = 0,
                talkSeconds: Double? = nil, momentsOn: Bool = false, keptQuotes: [KeptQuote] = []) {
        self.film = film
        self.duration = duration
        self.sharedLaughs = sharedLaughs
        self.playingSeconds = playingSeconds
        self.pausedSeconds = pausedSeconds
        self.talkSeconds = talkSeconds
        self.momentsOn = momentsOn
        self.keptQuotes = keptQuotes
    }

    enum CodingKeys: String, CodingKey { case film, duration, sharedLaughs, playingSeconds, pausedSeconds, talkSeconds, momentsOn, keptQuotes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        film = (try? c.decodeIfPresent(String.self, forKey: .film)) ?? "A film"
        duration = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0
        sharedLaughs = (try? c.decodeIfPresent([Double].self, forKey: .sharedLaughs)) ?? []
        playingSeconds = (try? c.decodeIfPresent(Double.self, forKey: .playingSeconds)) ?? 0
        pausedSeconds = (try? c.decodeIfPresent(Double.self, forKey: .pausedSeconds)) ?? 0
        talkSeconds = try? c.decodeIfPresent(Double.self, forKey: .talkSeconds)
        momentsOn = (try? c.decodeIfPresent(Bool.self, forKey: .momentsOn)) ?? false
        keptQuotes = (try? c.decodeIfPresent([KeptQuote].self, forKey: .keptQuotes)) ?? []
    }

    /// Share of the playing time the two of you were chatting (0...1; nil without Sofa moments).
    public var talkShare: Double? {
        guard let talkSeconds, playingSeconds >= 60 else { return nil }
        return min(1, max(0, talkSeconds / playingSeconds))
    }

    /// Where on the film's timeline each shared laugh is (0...1), for the marks.
    public var laughFractions: [Double] {
        guard duration > 0 else { return [] }
        return sharedLaughs.map { min(1, max(0, $0 / duration)) }
    }

    /// The recap in a few plain lines.
    public var lines: [String] {
        var out: [String] = []
        if momentsOn {
            switch sharedLaughs.count {
            case 0: out.append("No laughs together this time")
            case 1: out.append("You both laughed at \(Timecode.text(sharedLaughs[0]))")
            case 2...3: out.append("You both laughed at " + Timecode.list(sharedLaughs))
            default: out.append("You laughed together \(sharedLaughs.count) times, first at \(Timecode.text(sharedLaughs[0]))")
            }
        }
        if pausedSeconds >= 30 {
            out.append("Paused for \(DurationText.short(pausedSeconds)) in all")
        } else if playingSeconds > 0 {
            out.append("Watched straight through, hardly a pause")
        }
        if let share = talkShare {
            let percent = Int((share * 100).rounded())
            out.append(percent < 3 ? "You were glued to the screen: almost no chatting" : "You chatted for about \(percent)% of the film")
        }
        return out
    }
}

/// Film positions as people read them: "42:10", "1:42:10".
public enum Timecode {
    public static func text(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? seconds : 0))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "0:42:10, 1:02:00 and 1:30:05".
    public static func list(_ times: [Double]) -> String {
        let t = times.map(text)
        guard t.count > 1 else { return t.first ?? "" }
        return t.dropLast().joined(separator: ", ") + " and " + t[t.count - 1]
    }
}

/// What a recap offers to keep: the notes' favourite moments, else the longer lines of the transcript.
public enum QuoteCandidates {
    public static func from(_ notes: ConversationNotes?, limit: Int = 4) -> [KeptQuote] {
        guard let notes else { return [] }
        var out: [KeptQuote] = []
        for m in notes.moments {
            var text = m.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' "))
            // The model sometimes writes who said it first ("Me: …", "Nyika: …"): that goes, the words stay.
            var named: KeptQuote.Speaker?
            if let colon = text.firstIndex(of: ":"), text.distance(from: text.startIndex, to: colon) <= 20 {
                let who = text[..<colon].trimmingCharacters(in: .whitespaces)
                if !who.isEmpty, !who.contains(" ") || who.split(separator: " ").count <= 2 {
                    named = who.lowercased() == "me" ? .me : .partner
                    text = String(text[text.index(after: colon)...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' "))
                }
            }
            guard !text.isEmpty else { continue }
            // Which of you said it, when the line is in the transcript.
            let speaker = notes.transcript.first { $0.text.localizedCaseInsensitiveContains(text) || text.localizedCaseInsensitiveContains($0.text) }?.speaker
            out.append(KeptQuote(text: text, speaker: speaker.map { $0 == .me ? .me : .partner } ?? named ?? .unknown))
        }
        if out.isEmpty {
            for line in notes.transcript where (24...160).contains(line.text.count) {
                out.append(KeptQuote(text: line.text, speaker: line.speaker == .me ? .me : .partner))
            }
            // Spread over the evening rather than its first minutes.
            if out.count > limit {
                let step = Double(out.count) / Double(limit)
                out = (0..<limit).map { out[Int(Double($0) * step)] }
            }
        }
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0.text.lowercased()).inserted }.prefix(limit))
    }
}
