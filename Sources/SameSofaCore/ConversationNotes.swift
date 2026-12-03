import Foundation

// Conversation notes (1.5): with both partners' consent, each Mac writes down
// what its own user says (Apple's on-device speech recognition only), the two
// exchange the lines over the call's encrypted data channel, and after the
// call the Mac's on-device model (Apple Intelligence, if this Mac has it)
// sums it up. Kept with the evening in the stats file; no audio, ever.

/// One thing said.
public struct TranscriptLine: Codable, Equatable, Sendable {
    public enum Speaker: String, Codable, Sendable { case me, partner }
    public var speaker: Speaker
    public var text: String
    public var at: Date

    public init(speaker: Speaker, text: String, at: Date) {
        self.speaker = speaker
        self.text = text
        self.at = at
    }
}

/// The notes of one call.
public struct ConversationNotes: Codable, Equatable, Sendable {
    public var transcript: [TranscriptLine]
    public var summary: String?
    public var topics: [String]
    /// Things either of you said you'd do.
    public var todos: [String]
    /// Favourite moments and quotes.
    public var moments: [String]
    /// The film(s) you watched, by title.
    public var films: [String]
    /// What wrote the summary ("Apple Intelligence, on this Mac").
    public var summarizer: String?
    /// Why there is no summary (no Apple Intelligence on this Mac, ...).
    public var summaryUnavailable: String?
    /// One sweet line about the evening by the on-device model (1.6, only with Sofa sparkles on).
    public var evening: String?

    public init(transcript: [TranscriptLine] = [], summary: String? = nil, topics: [String] = [], todos: [String] = [], moments: [String] = [],
                films: [String] = [], summarizer: String? = nil, summaryUnavailable: String? = nil, evening: String? = nil) {
        self.transcript = transcript
        self.summary = summary
        self.topics = topics
        self.todos = todos
        self.moments = moments
        self.films = films
        self.summarizer = summarizer
        self.summaryUnavailable = summaryUnavailable
        self.evening = evening
    }

    enum CodingKeys: String, CodingKey { case transcript, summary, topics, todos, moments, films, summarizer, summaryUnavailable, evening }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transcript = (try? c.decodeIfPresent([TranscriptLine].self, forKey: .transcript)) ?? []
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        topics = (try? c.decodeIfPresent([String].self, forKey: .topics)) ?? []
        todos = (try? c.decodeIfPresent([String].self, forKey: .todos)) ?? []
        moments = (try? c.decodeIfPresent([String].self, forKey: .moments)) ?? []
        films = (try? c.decodeIfPresent([String].self, forKey: .films)) ?? []
        summarizer = try? c.decodeIfPresent(String.self, forKey: .summarizer)
        summaryUnavailable = try? c.decodeIfPresent(String.self, forKey: .summaryUnavailable)
        evening = try? c.decodeIfPresent(String.self, forKey: .evening)
    }

    /// The transcript as the model (and a person) reads it: "Me: ...", "Sam: ...".
    public func transcriptText(partnerName: String) -> String {
        transcript.map { "\($0.speaker == .me ? "Me" : partnerName): \($0.text)" }.joined(separator: "\n")
    }
}

/// One side's word on conversation notes, sent over the data channel.
public struct NotesState: Codable, Equatable, Sendable {
    /// This person has switched notes on (and not stopped them in this call).
    public var on: Bool
    /// This Mac can transcribe on-device.
    public var available: Bool

    public init(on: Bool, available: Bool) {
        self.on = on
        self.available = available
    }

    /// Notes run only when both said yes and both Macs can do it on-device.
    /// A partner that said nothing (an older SameSofa, or not yet) is a no.
    public static func active(mine: NotesState, partner: NotesState?) -> Bool {
        guard let partner else { return false }
        return mine.on && mine.available && partner.on && partner.available
    }

    /// Why notes are not running, in a line (nil: they are).
    public static func reason(mine: NotesState, partner: NotesState?, partnerName: String) -> String? {
        if !mine.available { return "This Mac can't transcribe on-device" }
        if !mine.on { return "You haven't switched conversation notes on" }
        guard let partner else { return "\(partnerName)'s SameSofa hasn't agreed to notes" }
        if !partner.available { return "\(partnerName)'s Mac can't transcribe on-device" }
        if !partner.on { return "\(partnerName) hasn't switched conversation notes on" }
        return nil
    }
}

/// The words that come up most, for "What you talk about" without any model: plain counting, on this Mac.
public enum TopicAnalysis {
    static let stopwords: Set<String> = Set("""
    a about above after again against all also am an and any are aren't as at be because been before being below between both but by \
    can can't cannot could couldn't did didn't do does doesn't doing don't down during each few for from further get got gonna had hadn't \
    has hasn't have haven't having he he'd he'll he's her here here's hers herself him himself his how how's i i'd i'll i'm i've if in into \
    is isn't it it's its itself just know let let's like me mean more most mustn't my myself no nor not now of off oh ok okay on once only or \
    other ought our ours ourselves out over own really right said same say says see she she'd she'll she's should shouldn't so some such \
    than that that's the their theirs them themselves then there there's these they they'd they'll they're they've think this those \
    through to too under until up us very want was wasn't we we'd we'll we're we've well were weren't what what's when when's where where's \
    which while who who's whom why why's will with won't would wouldn't yeah yes you you'd you'll you're you've your yours yourself \
    yourselves going go thing things one two lot bit kind sort actually maybe something anything everything nothing still even back much \
    gonna wanna gotta um uh hmm haha ha good great nice sure thanks thank time way come came look looks looking make made take \
    talk talked talking tell told said
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    /// The `limit` most frequent meaningful words (lower case) in `texts`, with counts.
    public static func topWords(in texts: [String], limit: Int = 8, minimumCount: Int = 2) -> [(word: String, count: Int)] {
        var counts: [String: Int] = [:]
        for text in texts {
            let words = text.lowercased().components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
            for raw in words {
                let w = raw.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                guard w.count >= 3, !stopwords.contains(w) else { continue }
                counts[w, default: 0] += 1
            }
        }
        return counts.filter { $0.value >= minimumCount }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map { ($0.key, $0.value) }
    }

    /// Per month (oldest first): the topics the summaries named, or else the most frequent words.
    public static func byMonth(_ sessions: [SessionRecord], calendar: Calendar = .current, limit: Int = 5) -> [(month: Date, topics: [String])] {
        var months: [Date: [ConversationNotes]] = [:]
        for s in sessions {
            guard let notes = s.conversation, !notes.transcript.isEmpty || !notes.topics.isEmpty,
                  let month = calendar.dateInterval(of: .month, for: s.start)?.start else { continue }
            months[month, default: []].append(notes)
        }
        return months.keys.sorted().map { month in
            let notes = months[month] ?? []
            var named: [String: Int] = [:]
            var spelling: [String: String] = [:]   // as the summary first wrote it ("Lisbon", not "lisbon")
            for n in notes {
                for t in n.topics {
                    named[t.lowercased(), default: 0] += 1
                    if spelling[t.lowercased()] == nil { spelling[t.lowercased()] = t }
                }
            }
            var topics = named.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map { spelling[$0.key] ?? $0.key }
            if topics.count < limit {
                let words = topWords(in: notes.flatMap { $0.transcript.map(\.text) }, limit: limit * 2).map(\.word)
                for w in words where !topics.contains(where: { $0.lowercased().contains(w) }) && topics.count < limit { topics.append(w) }
            }
            return (month, topics)
        }
    }
}
