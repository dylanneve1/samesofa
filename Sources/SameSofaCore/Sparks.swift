import Foundation

// Sofa sparkles (1.6): small, opt-in fun from the Mac's on-device model (Apple
// Intelligence): a conversation spark, a bit of film trivia, and one sweet line
// about the evening in the report. Everything the model is told is built here
// (the film's title only; never the chat), so it can be tested without a model.

/// A film's title as people say it, from its file name.
public enum FilmTitle {
    /// Words that are about the file, not the film.
    static let noise: Set<String> = [
        "1080p", "720p", "2160p", "480p", "4k", "uhd", "hdr", "hdr10", "dv", "dolby", "vision", "bluray", "blu", "ray", "brrip", "bdrip",
        "webrip", "web", "webdl", "dl", "hdtv", "dvdrip", "dvd", "remux", "x264", "x265", "h264", "h265", "hevc", "avc", "av1", "aac",
        "ac3", "dts", "ddp5", "dd5", "atmos", "10bit", "8bit", "proper", "repack", "extended", "unrated", "imax", "yify", "yts", "rarbg",
        "multi", "subs", "sub", "dubbed", "hdrip", "amzn", "nf", "dsnp", "hmax", "atvp",
    ]

    /// "The.Grand.Budapest.Hotel.2014.1080p.BluRay.x264.mkv" → "The Grand Budapest Hotel (2014)".
    /// nil when nothing like a title is left.
    public static func clean(_ fileName: String) -> String? {
        var name = fileName
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, ext.count <= 4, ext.allSatisfy(\.isLetter) || ext == "mp4" || ext == "m4v" || ext == "mp3" {
            name = (name as NSString).deletingPathExtension
        }
        // Bracketed bits ("[YTS.MX]", "(1080p)") go, except a year.
        var year: String?
        let bracketed = try? NSRegularExpression(pattern: "[\\[\\(\\{]([^\\]\\)\\}]*)[\\]\\)\\}]")
        let ns = name as NSString
        for m in bracketed?.matches(in: name, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let inner = ns.substring(with: m.range(at: 1))
            if year == nil, isYear(inner) { year = inner }
        }
        name = bracketed?.stringByReplacingMatches(in: name, range: NSRange(location: 0, length: ns.length), withTemplate: " ") ?? name
        let words = name.split(whereSeparator: { $0 == "." || $0 == "_" || $0 == " " }).map(String.init)
        // Everything from the first word about the file on is not the title.
        var kept: [String] = []
        for w in words {
            let lower = w.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            if noise.contains(lower) || lower.range(of: "^(s\\d{1,2}e\\d{1,3}|\\d{3,4}p|x26[45]|ddp?\\d.*|aac\\d.*)$", options: .regularExpression) != nil {
                if !kept.isEmpty { break }
                continue
            }
            kept.append(w)
        }
        // The release year is the last year-like word (not the first word: "1917", "2012" are films).
        if let i = kept.indices.dropFirst().last(where: { isYear(kept[$0]) }), year == nil || kept[i] == year {
            year = kept[i]
            kept = Array(kept[..<i])
        }
        var title = kept.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        title = title.replacingOccurrences(of: "  ", with: " ")
        guard title.contains(where: \.isLetter) || (year != nil && !title.isEmpty), title.count <= 120 else { return nil }
        if let year { title += " (\(year))" }
        return title
    }

    static func isYear(_ s: String) -> Bool {
        guard s.count == 4, let n = Int(s) else { return false }
        return n >= 1888 && n <= 2100
    }
}

/// What the on-device model is asked, and what to say when it can't help.
public enum SparkPrompts {
    /// Cute things to talk about with no film (or when the model can't help).
    public static let generic = [
        "What's a small thing I did lately that made you smile?",
        "If we could teleport anywhere for tonight's film, where would our sofa be?",
        "What's the first thing you noticed about me?",
        "Which film should we watch together next, and who's making the snacks?",
        "What would our couple name be if we were a film duo?",
        "What's a tiny tradition you'd like us to start?",
        "If tonight were a film, what genre would it be?",
        "What song makes you think of us?",
        "What's a date we haven't done yet that you'd love to?",
        "What's your favourite memory of us from this year?",
        "If we swapped lives for a day, what would you do first?",
        "What's the cosiest place you've ever been?",
    ]

    /// The `n`th built-in prompt (wraps around).
    public static func fallback(_ n: Int) -> String {
        generic[((n % generic.count) + generic.count) % generic.count]
    }

    public static let sparkInstructions = """
        You help two partners in a long-distance relationship chat while they watch a film together on a video call. \
        Write one short, warm, light-hearted question they can ask each other. Keep it kind and playful, never \
        rude, never about money, politics or anything heavy. No spoilers. One sentence, under 25 words, no emoji at the start.
        """

    /// What the model is asked for a spark (`film`: the cleaned title, nil: no film). `variety` nudges it away from repeats.
    public static func sparkPrompt(film: String?, variety: Int) -> String {
        let angles = ["a favourite character", "what they would do in the story", "the setting", "the music or the mood",
                      "a scene they are looking forward to", "who would play them in a film", "a snack or a cosy detail"]
        let angle = angles[((variety % angles.count) + angles.count) % angles.count]
        if let film {
            return "They are watching \"\(film)\". Suggest a question about \(angle), related to the film, without spoilers."
        }
        return "They are hanging out without a film. Suggest a sweet, curious question about \(angle == angles[1] ? "their dreams" : "their life together")."
    }

    public static let triviaInstructions = """
        You share fun behind-the-scenes trivia about films. Only state facts you are confident about; if you don't \
        know the film, say so. No spoilers about the ending. Each fact is one short sentence.
        """

    public static func triviaPrompt(film: String) -> String {
        "Give two short fun facts about the film \"\(film)\" (its making, cast or release)."
    }

    public static let eveningInstructions = """
        You write one short, sweet line remembering an evening two partners spent together on a video call, \
        from their notes. Warm and simple, like a line in a scrapbook. Never invent things that aren't in the notes.
        """

    /// What the model is told about the evening: the summary if there is one, else the start of the transcript.
    public static func eveningPrompt(notes: ConversationNotes, partnerName: String) -> String {
        let films = notes.films.isEmpty ? "No film." : "Film: \(notes.films.joined(separator: ", "))."
        if let summary = notes.summary, !summary.isEmpty {
            return "\(films)\nSummary of the evening: \(summary)\nWrite one sentence, under 25 words."
        }
        let text = String(notes.transcriptText(partnerName: partnerName).prefix(4000))
        return "\(films)\nTheir notes:\n\(text)\nWrite one sentence, under 25 words."
    }

    /// The model's words made tidy for a bubble: one paragraph, no wrapping quotes, not too long.
    public static func tidy(_ text: String, limit: Int = 280) -> String {
        var t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' "))
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        if t.count > limit { t = String(t.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" }
        return t
    }

    /// The label every trivia card carries.
    public static let triviaLabel = "AI-generated on this Mac: may be wrong"
}
