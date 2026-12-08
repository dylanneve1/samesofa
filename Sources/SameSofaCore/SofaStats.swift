import Foundation

// "Our sofa": what the two of you did together, kept on this Mac only.
//
// Every call becomes one `SessionRecord` when it ends. The records live in a
// small versioned JSON file in Application Support (`SofaStatsStore`) and
// nowhere else: nothing about them is ever sent, not to the partner and not
// to the server. `SofaSummary` turns the records into what the "Our sofa"
// window shows; `SessionVerdict` is the one line under each evening.

/// One film during one call.
public struct FilmWatch: Codable, Equatable, Sendable {
    public var title: String
    /// Time it was playing while the two of you were together (seconds).
    public var watchedSeconds: Double
    /// The furthest point reached (seconds into the film).
    public var furthest: Double
    /// The film's length (seconds; 0: not known).
    public var duration: Double

    public init(title: String, watchedSeconds: Double = 0, furthest: Double = 0, duration: Double = 0) {
        self.title = title
        self.watchedSeconds = watchedSeconds
        self.furthest = furthest
        self.duration = duration
    }

    /// How far into the film you got (0...1; 0 when the length is not known).
    public var fraction: Double { duration > 0 ? min(1, max(0, furthest / duration)) : 0 }

    enum CodingKeys: String, CodingKey { case title, watchedSeconds, furthest, duration }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "A film"
        watchedSeconds = try c.decodeIfPresent(Double.self, forKey: .watchedSeconds) ?? 0
        furthest = try c.decodeIfPresent(Double.self, forKey: .furthest) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
    }
}

/// How good the connection is, in one word.
public enum QualityGrade: String, Codable, Sendable, Comparable {
    case excellent, good, fair, poor, unknown

    /// From a round trip (ms) and a packet loss (percent).
    public static func of(rttMs: Double, lossPercent: Double) -> QualityGrade {
        if rttMs > 400 || lossPercent > 5 { return .poor }
        if rttMs > 200 || lossPercent > 2 { return .fair }
        if rttMs > 80 || lossPercent > 0.5 { return .good }
        return .excellent
    }

    private var rank: Int { [.excellent: 0, .good: 1, .fair: 2, .poor: 3, .unknown: -1][self] ?? -1 }
    public static func < (a: QualityGrade, b: QualityGrade) -> Bool { a.rank < b.rank }

    public var word: String {
        switch self {
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .fair: return "Fair"
        case .poor: return "Poor"
        case .unknown: return "Not measured"
        }
    }
}

/// How the call's packets travel between the two Macs.
public enum ConnectionPath: String, Codable, Sendable {
    /// Both on the same network.
    case lan
    /// Straight across the internet.
    case internet
    /// Through a TURN relay server.
    case relay

    public var words: String {
        switch self {
        case .lan: return "Direct, same network"
        case .internet: return "Direct over the internet"
        case .relay: return "Through a relay server (TURN)"
        }
    }
}

/// The call's connection over a whole call: sums for averages, and the worst moments.
public struct QualitySummary: Codable, Equatable, Sendable {
    public var samples = 0
    public var rttSumMs = 0.0
    public var worstRttMs = 0.0
    public var lossSum = 0.0
    public var worstLoss = 0.0
    public var jitterSumMs = 0.0
    /// How the call travelled most of the time.
    public var path: ConnectionPath?
    /// The worst grade seen in a single sample.
    public var worstGrade: QualityGrade = .unknown

    public init() {}

    public mutating func add(rttMs: Double, lossPercent: Double, jitterMs: Double, path: ConnectionPath?) {
        guard rttMs.isFinite, lossPercent.isFinite, jitterMs.isFinite else { return }
        samples += 1
        rttSumMs += rttMs
        worstRttMs = max(worstRttMs, rttMs)
        lossSum += lossPercent
        worstLoss = max(worstLoss, lossPercent)
        jitterSumMs += jitterMs
        if let path { self.path = path }
        let grade = QualityGrade.of(rttMs: rttMs, lossPercent: lossPercent)
        worstGrade = worstGrade == .unknown ? grade : max(worstGrade, grade)
    }

    public var averageRttMs: Double { samples > 0 ? rttSumMs / Double(samples) : 0 }
    public var averageLoss: Double { samples > 0 ? lossSum / Double(samples) : 0 }
    public var averageJitterMs: Double { samples > 0 ? jitterSumMs / Double(samples) : 0 }
    public var grade: QualityGrade { samples > 0 ? QualityGrade.of(rttMs: averageRttMs, lossPercent: averageLoss) : .unknown }

    enum CodingKeys: String, CodingKey { case samples, rttSumMs, worstRttMs, lossSum, worstLoss, jitterSumMs, path, worstGrade }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        samples = try c.decodeIfPresent(Int.self, forKey: .samples) ?? 0
        rttSumMs = try c.decodeIfPresent(Double.self, forKey: .rttSumMs) ?? 0
        worstRttMs = try c.decodeIfPresent(Double.self, forKey: .worstRttMs) ?? 0
        lossSum = try c.decodeIfPresent(Double.self, forKey: .lossSum) ?? 0
        worstLoss = try c.decodeIfPresent(Double.self, forKey: .worstLoss) ?? 0
        jitterSumMs = try c.decodeIfPresent(Double.self, forKey: .jitterSumMs) ?? 0
        path = (try? c.decodeIfPresent(String.self, forKey: .path)).flatMap { $0.flatMap(ConnectionPath.init(rawValue:)) }
        worstGrade = (try? c.decodeIfPresent(String.self, forKey: .worstGrade)).flatMap { $0.flatMap(QualityGrade.init(rawValue:)) } ?? .unknown
    }
}

/// Something worth saying about a call, noticed while it ran.
public enum SessionNote: String, Codable, Sendable, CaseIterable {
    /// The microphone changed to or from a Bluetooth one during the call.
    case bluetoothMicSwitched
    /// The microphone couldn't be used for part of the call.
    case microphoneTrouble
    /// On loudspeakers, the echo canceller had a lot of film and voice to remove.
    case echoWorkingHard
    /// The film often waited for the transfer to catch up.
    case filmWaited
}

/// One call, from "together" to its end.
public struct SessionRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    /// The partner's name at the time (from pairing), if known.
    public var partnerName: String?
    public var films: [FilmWatch]
    /// Reactions sent and received, by emoji.
    public var reactionsSent: [String: Int]
    public var reactionsReceived: [String: Int]
    /// How often the call had to be set up again.
    public var reconnects: Int
    public var quality: QualitySummary
    public var notes: [SessionNote]
    /// Conversation notes, if both of you switched them on (see ConversationNotes.swift).
    public var conversation: ConversationNotes?
    /// The sofa diary (1.7): a recap of each film of the evening (see SofaMoments.swift). Empty: none.
    public var recaps: [FilmRecap]
    /// When the call dropped and how long it took to come back (1.7; nil: an older record).
    public var drops: [DropRecord]?

    public init(id: UUID = UUID(), start: Date, end: Date, partnerName: String? = nil, films: [FilmWatch] = [],
                reactionsSent: [String: Int] = [:], reactionsReceived: [String: Int] = [:], reconnects: Int = 0,
                quality: QualitySummary = QualitySummary(), notes: [SessionNote] = [], conversation: ConversationNotes? = nil,
                recaps: [FilmRecap] = [], drops: [DropRecord]? = nil) {
        self.conversation = conversation
        self.recaps = recaps
        self.drops = drops
        self.id = id
        self.start = start
        self.end = end
        self.partnerName = partnerName
        self.films = films
        self.reactionsSent = reactionsSent
        self.reactionsReceived = reactionsReceived
        self.reconnects = reconnects
        self.quality = quality
        self.notes = notes
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
    /// Time a film was playing during the call.
    public var watchSeconds: Double { films.reduce(0) { $0 + $1.watchedSeconds } }
    public var heartsSent: Int { reactionsSent["❤️"] ?? 0 }
    public var heartsReceived: Int { reactionsReceived["❤️"] ?? 0 }
    public var verdict: SessionVerdict { SessionVerdict.make(self) }

    enum CodingKeys: String, CodingKey {
        case id, start, end, partnerName, films, reactionsSent, reactionsReceived, reconnects, quality, notes, conversation, recaps, drops
    }

    /// The connection, told in a few sentences (ConnectionStory.swift).
    public var connectionStory: [String] { ConnectionStory.sentences(self) }

    // Every field but the two dates may be missing (an older file) and an unknown note (a newer one) is skipped.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end) ?? start
        partnerName = try? c.decodeIfPresent(String.self, forKey: .partnerName)
        films = (try? c.decodeIfPresent([FilmWatch].self, forKey: .films)) ?? []
        reactionsSent = (try? c.decodeIfPresent([String: Int].self, forKey: .reactionsSent)) ?? [:]
        reactionsReceived = (try? c.decodeIfPresent([String: Int].self, forKey: .reactionsReceived)) ?? [:]
        reconnects = (try? c.decodeIfPresent(Int.self, forKey: .reconnects)) ?? 0
        quality = (try? c.decodeIfPresent(QualitySummary.self, forKey: .quality)) ?? QualitySummary()
        notes = ((try? c.decodeIfPresent([String].self, forKey: .notes)) ?? []).compactMap(SessionNote.init(rawValue:))
        conversation = try? c.decodeIfPresent(ConversationNotes.self, forKey: .conversation)
        recaps = (try? c.decodeIfPresent([FilmRecap].self, forKey: .recaps)) ?? []
        drops = try? c.decodeIfPresent([DropRecord].self, forKey: .drops)
    }

    // An evening without recaps is written as before (no empty "recaps" key), so older copies read the file unchanged.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encodeIfPresent(partnerName, forKey: .partnerName)
        try c.encode(films, forKey: .films)
        try c.encode(reactionsSent, forKey: .reactionsSent)
        try c.encode(reactionsReceived, forKey: .reactionsReceived)
        try c.encode(reconnects, forKey: .reconnects)
        try c.encode(quality, forKey: .quality)
        try c.encode(notes, forKey: .notes)
        try c.encodeIfPresent(conversation, forKey: .conversation)
        if !recaps.isEmpty { try c.encode(recaps, forKey: .recaps) }
        try c.encodeIfPresent(drops, forKey: .drops)
    }
}

/// The one line under a call: how it went, in plain English.
public struct SessionVerdict: Equatable, Sendable {
    public enum Tone: String, Sendable { case good, note, trouble }
    public var headline: String
    public var tone: Tone
    /// An SF Symbol for it.
    public var symbol: String

    public static func make(_ r: SessionRecord) -> SessionVerdict {
        let q = r.quality
        if r.notes.contains(.microphoneTrouble) {
            return .init(headline: "Your microphone had trouble: check it in System Settings ▸ Sound", tone: .trouble, symbol: "mic.slash")
        }
        if r.reconnects >= 2 || q.grade == .poor {
            let what = r.reconnects >= 2 ? "\(r.reconnects) reconnects" : "a lot of lost packets"
            return .init(headline: "Shaky connection (\(what)): try being nearer the Wi-Fi", tone: .trouble, symbol: "wifi.exclamationmark")
        }
        if r.notes.contains(.bluetoothMicSwitched) {
            return .init(headline: "Bluetooth mic switched mid-call", tone: .note, symbol: "headphones")
        }
        if r.notes.contains(.echoWorkingHard) {
            return .init(headline: "Echo canceller working hard: try headphones", tone: .note, symbol: "speaker.wave.3")
        }
        if r.reconnects == 1 {
            return .init(headline: "One short drop, back within seconds", tone: .note, symbol: "arrow.triangle.2.circlepath")
        }
        if r.notes.contains(.filmWaited) {
            return .init(headline: "The film waited for the transfer now and then", tone: .note, symbol: "hourglass")
        }
        if q.grade == .fair {
            return .init(headline: q.path == .relay ? "Fine call, through a relay server" : "Fine call, a little laggy", tone: .note, symbol: "checkmark.circle")
        }
        return .init(headline: "Smooth call", tone: .good, symbol: "checkmark.seal")
    }
}

// MARK: The file

/// What is on disk: a version and the calls, oldest first.
public struct SofaStatsFile: Codable, Sendable {
    /// Raised whenever the meaning of a field changes; new optional fields don't need it.
    public static let currentVersion = 1
    public var version: Int
    public var sessions: [SessionRecord]

    public init(version: Int = SofaStatsFile.currentVersion, sessions: [SessionRecord]) {
        self.version = version
        self.sessions = sessions
    }

    enum CodingKeys: String, CodingKey { case version, sessions }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        // One damaged entry doesn't cost the others.
        var list = try c.nestedUnkeyedContainer(forKey: .sessions)
        var sessions: [SessionRecord] = []
        while !list.isAtEnd {
            if let s = try? list.decode(SessionRecord.self) { sessions.append(s) } else if (try? list.decode(Skip.self)) == nil { break }
        }
        self.sessions = sessions
    }

    /// Steps over an entry that can't be read, whatever it is.
    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }
}

/// The calls on this Mac: a JSON file in Application Support, or memory only.
///
/// Safe across versions: a file written by a newer SameSofa (a higher
/// version) is read as far as possible and never overwritten; a file that
/// can't be read at all is moved aside (`stats-unreadable-<date>.json`), not
/// deleted, and a fresh one is started.
public final class SofaStatsStore {
    /// nil: memory only (tests, screenshots, stats switched off).
    public let url: URL?
    public private(set) var sessions: [SessionRecord] = []
    /// The file is from a newer SameSofa: shown, but left untouched.
    public private(set) var readOnly = false
    /// Calls kept at most (the oldest go first): years of evenings.
    public static let maxSessions = 3000

    // Dates as ISO 8601 with milliseconds ("2026-11-29T20:15:03.250Z"); ones without are read too.
    private static let withMilliseconds: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()
    static let dateEncoding = JSONEncoder.DateEncodingStrategy.custom { date, encoder in
        var c = encoder.singleValueContainer()
        try c.encode(withMilliseconds.string(from: date))
    }
    static let dateDecoding = JSONDecoder.DateDecodingStrategy.custom { decoder in
        let c = try decoder.singleValueContainer()
        let text = try c.decode(String.self)
        guard let date = withMilliseconds.date(from: text) ?? plain.date(from: text) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an ISO 8601 date: \(text)")
        }
        return date
    }

    public static var defaultURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SameSofa/Stats/stats.json")
    }

    public init(url: URL?) {
        self.url = url
        load()
    }

    public func load() {
        sessions = []
        readOnly = false
        guard let url, let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = Self.dateDecoding
        if let file = try? decoder.decode(SofaStatsFile.self, from: data) {
            sessions = file.sessions.sorted { $0.start < $1.start }
            readOnly = file.version > SofaStatsFile.currentVersion
        } else {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let aside = url.deletingLastPathComponent().appendingPathComponent("stats-unreadable-\(stamp).json")
            try? FileManager.default.moveItem(at: url, to: aside)
        }
    }

    public func add(_ session: SessionRecord) {
        sessions.append(session)
        sessions.sort { $0.start < $1.start }
        if sessions.count > Self.maxSessions { sessions.removeFirst(sessions.count - Self.maxSessions) }
        save()
    }

    /// Replaces the call with the same id (its notes were summed up, or deleted).
    public func update(_ session: SessionRecord) {
        guard let i = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[i] = session
        save()
    }

    /// Forgets one call's conversation notes; the rest of the evening stays.
    public func deleteNotes(of id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), sessions[i].conversation != nil else { return }
        sessions[i].conversation = nil
        save()
    }

    /// Forgets every call's conversation notes.
    public func deleteAllNotes() {
        guard sessions.contains(where: { $0.conversation != nil }) else { return }
        for i in sessions.indices { sessions[i].conversation = nil }
        save()
    }

    /// Forgets one evening's sofa diary entry (its film recaps); the rest of the evening stays.
    public func deleteRecaps(of id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), !sessions[i].recaps.isEmpty else { return }
        sessions[i].recaps = []
        save()
    }

    /// The one button in Settings: every recap, every kept quote and every conversation note goes;
    /// the plain evenings (times, films, connection) stay.
    public func deleteAllInsights() {
        guard sessions.contains(where: { $0.conversation != nil || !$0.recaps.isEmpty }) else { return }
        for i in sessions.indices {
            sessions[i].conversation = nil
            sessions[i].recaps = []
        }
        save()
    }

    /// Anything the AI features kept (recaps or notes)?
    public var hasInsights: Bool { sessions.contains { $0.conversation != nil || !$0.recaps.isEmpty } }

    /// Forgets everything: the file goes too.
    public func clear() {
        sessions = []
        readOnly = false
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    @discardableResult
    public func save() -> Bool {
        guard let url, !readOnly else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = Self.dateEncoding
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(SofaStatsFile(sessions: sessions)) else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            try data.write(to: url, options: [.atomic])
            return true
        } catch {
            return false
        }
    }
}

// MARK: Adding it up

/// Everything the "Our sofa" window shows, worked out from the calls.
public struct SofaSummary: Sendable {
    public struct FilmEntry: Identifiable, Equatable, Sendable {
        public var id: String { title }
        public var title: String
        public var firstWatched: Date
        public var lastWatched: Date
        /// Calls it was on in.
        public var times: Int
        public var watchedSeconds: Double
        /// The furthest you got in any one go (0...1).
        public var bestFraction: Double
    }

    public struct Week: Equatable, Sendable {
        public var calls = 0
        public var together: TimeInterval = 0
        public var watching: Double = 0
        public var films = 0
        public var hearts = 0
    }

    public let sessions: [SessionRecord]
    public let totalTogether: TimeInterval
    public let totalWatching: Double
    public let longest: SessionRecord?
    /// Newest first.
    public let films: [FilmEntry]
    /// Weeks in a row with at least one call, up to this week (or last week, if this one has none yet).
    public let weekStreak: Int
    public let favouriteReaction: (emoji: String, count: Int)?
    public let heartsSent: Int
    public let heartsReceived: Int
    /// Seconds together per day (start of the day).
    public let dayTotals: [Date: TimeInterval]
    public let thisWeek: Week
    public let lastWeek: Week
    let calendar: Calendar
    let now: Date

    public init(sessions: [SessionRecord], now: Date = Date(), calendar: Calendar = .current) {
        self.sessions = sessions.sorted { $0.start < $1.start }
        self.now = now
        self.calendar = calendar
        totalTogether = sessions.reduce(0) { $0 + $1.duration }
        totalWatching = sessions.reduce(0) { $0 + $1.watchSeconds }
        longest = sessions.max { $0.duration < $1.duration }

        var films: [String: FilmEntry] = [:]
        for s in self.sessions {
            for f in s.films where f.watchedSeconds >= 30 || f.fraction > 0.02 {
                if var e = films[f.title] {
                    e.lastWatched = max(e.lastWatched, s.start)
                    e.firstWatched = min(e.firstWatched, s.start)
                    e.times += 1
                    e.watchedSeconds += f.watchedSeconds
                    e.bestFraction = max(e.bestFraction, f.fraction)
                    films[f.title] = e
                } else {
                    films[f.title] = FilmEntry(title: f.title, firstWatched: s.start, lastWatched: s.start, times: 1,
                                               watchedSeconds: f.watchedSeconds, bestFraction: f.fraction)
                }
            }
        }
        self.films = films.values.sorted { $0.lastWatched > $1.lastWatched }

        var reactions: [String: Int] = [:]
        for s in sessions {
            for (k, v) in s.reactionsSent { reactions[k, default: 0] += v }
            for (k, v) in s.reactionsReceived { reactions[k, default: 0] += v }
        }
        favouriteReaction = reactions.filter { $0.value > 0 }
            .max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }.map { ($0.key, $0.value) }
        heartsSent = sessions.reduce(0) { $0 + $1.heartsSent }
        heartsReceived = sessions.reduce(0) { $0 + $1.heartsReceived }

        var days: [Date: TimeInterval] = [:]
        for s in sessions { days[calendar.startOfDay(for: s.start), default: 0] += s.duration }
        dayTotals = days

        weekStreak = Self.streak(sessions: sessions, now: now, calendar: calendar)
        let thisStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let lastStart = calendar.date(byAdding: .weekOfYear, value: -1, to: thisStart) ?? thisStart
        thisWeek = Self.week(sessions, from: thisStart, to: calendar.date(byAdding: .weekOfYear, value: 1, to: thisStart) ?? now)
        lastWeek = Self.week(sessions, from: lastStart, to: thisStart)
    }

    static func week(_ sessions: [SessionRecord], from: Date, to: Date) -> Week {
        var w = Week()
        var titles = Set<String>()
        for s in sessions where s.start >= from && s.start < to {
            w.calls += 1
            w.together += s.duration
            w.watching += s.watchSeconds
            w.hearts += s.heartsSent + s.heartsReceived
            for f in s.films where f.watchedSeconds >= 30 { titles.insert(f.title) }
        }
        w.films = titles.count
        return w
    }

    /// Weeks in a row with a call, counted back from this week; a week
    /// without a call *yet* (this one) doesn't break the streak.
    public static func streak(sessions: [SessionRecord], now: Date, calendar: Calendar) -> Int {
        let weeks = Set(sessions.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0.start)?.start })
        guard var week = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        if !weeks.contains(week) {
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { return 0 }
            week = previous
        }
        var count = 0
        while weeks.contains(week) {
            count += 1
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { break }
            week = previous
        }
        return count
    }

    /// The heatmap: `weeks` columns (oldest first) of 7 days (in the calendar's week order), seconds together each.
    /// Days after today are nil.
    public func heatmap(weeks: Int) -> [[(day: Date, seconds: TimeInterval)?]] {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        let today = calendar.startOfDay(for: now)
        return (0..<weeks).reversed().map { back in
            let start = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek) ?? thisWeek
            return (0..<7).map { d in
                guard let day = calendar.date(byAdding: .day, value: d, to: start).map({ calendar.startOfDay(for: $0) }), day <= today else { return nil }
                return (day, dayTotals[day] ?? 0)
            }
        }
    }
}

/// "1 h 52 min", "45 min", "less than a minute".
public enum DurationText {
    public static func short(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 60 else { return seconds >= 1 ? "under a minute" : "0 min" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        if h >= 100 || m == 0 { return "\(h) h" }
        return "\(h) h \(m) min"
    }
}
