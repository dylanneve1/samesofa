import Foundation

// Film helpers (1.7): "What did they just say?" and a spoiler-free "Previously…"
// when you come back to a film on another night. They look at the FILM only
// (its subtitles, or its own sound track run through on-device speech
// recognition on this Mac), never at the two of you, so they need no consent
// switch; nothing is sent anywhere and nothing is kept. The rules that keep
// them honest live here, where they can be tested: the window of the last
// words, and the cut-off that makes sure a catch-up never sees a word from
// after the point you stopped.

/// One subtitle (or recognised line) of the film, at its place in the film (seconds).
public struct FilmLine: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = max(start, end)
        self.text = text
    }
}

public enum FilmLines {
    /// How far back "What did they just say?" looks (seconds).
    public static let lastWordsWindow = 20.0

    /// The lines that were on screen in the `window` seconds before `position`, in order. Nothing after `position`.
    public static func lastWords(_ lines: [FilmLine], at position: Double, window: Double = lastWordsWindow) -> [FilmLine] {
        guard position.isFinite else { return [] }
        let from = max(0, position - window)
        return lines.filter { $0.start <= position && $0.end >= from && !$0.text.isEmpty }
            .sorted { $0.start < $1.start }
            .map { var l = $0; l.end = min(l.end, position); return l }
    }

    /// Everything said before `resumePoint`, cut there: a line that starts at or after it is left out, so a
    /// catch-up can't give anything away. Lines are de-duplicated (subtitles repeat across sample boundaries).
    public static func before(_ lines: [FilmLine], resumePoint: Double) -> [FilmLine] {
        guard resumePoint.isFinite, resumePoint > 0 else { return [] }
        var out: [FilmLine] = []
        for l in lines.sorted(by: { $0.start < $1.start }) where l.start < resumePoint {
            let text = clean(l.text)
            guard !text.isEmpty else { continue }
            if let last = out.last, last.text == text { continue }
            out.append(FilmLine(start: l.start, end: min(l.end, resumePoint), text: text))
        }
        return out
    }

    /// Subtitle text as words: styling tags and speaker dashes go, lines join up.
    public static func clean(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)   // ASS overrides
        t = t.replacingOccurrences(of: "\\N", with: " ").replacingOccurrences(of: "\n", with: " ")
        t = t.replacingOccurrences(of: "^[-–]\\s*", with: "", options: .regularExpression)
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A model's context is small: the transcript up to the cut-off, keeping the END (the most recent
    /// part matters most for "previously"), at most `limit` characters.
    public static func transcript(_ lines: [FilmLine], limit: Int = 6000) -> String {
        var parts: [String] = []
        var count = 0
        for l in lines.reversed() {
            if count + l.text.count + 1 > limit { break }
            parts.append(l.text)
            count += l.text.count + 1
        }
        return parts.reversed().joined(separator: "\n")
    }

    /// The text of one 3GPP timed-text (tx3g / mov_text) sample: a 16-bit big-endian length, then UTF-8 (or UTF-16 with a BOM).
    public static func tx3gText(_ data: Data) -> String? {
        guard data.count >= 2 else { return nil }
        let bytes = [UInt8](data)
        let length = Int(bytes[0]) << 8 | Int(bytes[1])
        guard length > 0, length <= bytes.count - 2 else { return length == 0 ? "" : nil }
        let body = Data(bytes[2..<(2 + length)])
        if body.count >= 2, body[body.startIndex] == 0xFE, body[body.startIndex + 1] == 0xFF {
            return String(data: body, encoding: .utf16BigEndian).map { $0.replacingOccurrences(of: "\u{FEFF}", with: "") }
        }
        return String(data: body, encoding: .utf8)
    }

    /// Lines from an .srt file's text (a sidecar next to the film).
    public static func parseSRT(_ text: String) -> [FilmLine] {
        var out: [FilmLine] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        for block in blocks {
            let rows = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timing = rows.firstIndex(where: { $0.contains("-->") }) else { continue }
            let ends = rows[timing].components(separatedBy: "-->")
            guard ends.count == 2, let a = srtTime(ends[0]), let b = srtTime(ends[1]) else { continue }
            let text = clean(rows[(timing + 1)...].joined(separator: "\n"))
            if !text.isEmpty { out.append(FilmLine(start: a, end: b, text: text)) }
        }
        return out.sorted { $0.start < $1.start }
    }

    static func srtTime(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = t.split(separator: ":")
        guard parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]),
              let sec = Double(parts[2].split(separator: " ").first ?? "") else { return nil }
        return h * 3600 + m * 60 + sec
    }
}

/// When to offer "Previously…": the film starts again well into it (a resumed film).
public enum CatchUpOffer {
    /// Offered only if you are at least this far in (seconds)...
    public static let minimumPosition = 300.0
    /// ...and not at the very end.
    public static let endMargin = 120.0

    public static func shouldOffer(position: Double, duration: Double) -> Bool {
        guard position.isFinite, position >= minimumPosition else { return false }
        return duration <= 0 || position < duration - endMargin
    }

    /// Without subtitles, only the last stretch before the resume point is recognised (on demand, on this Mac).
    public static let audioLookback = 180.0
}

/// What the on-device model is asked for a catch-up. It is only ever given lines from before the resume point.
public enum CatchUpPrompts {
    public static let instructions = """
        You help two people remember where they were in a film they stopped watching on an earlier night. \
        You are given the film's dialogue up to the point they stopped, and nothing after it. \
        Write a short, friendly "previously" recap of what happened so far, in two to four plain sentences. \
        Only use what is in the dialogue. Never guess or hint at what happens next. No spoilers.
        """

    public static func prompt(film: String?, dialogue: String, fromSubtitles: Bool) -> String {
        let title = film.map { "The film: \"\($0)\".\n" } ?? ""
        let source = fromSubtitles ? "The film's subtitles so far" : "The last few minutes of dialogue before they stopped (recognised from the sound, may have mistakes)"
        return "\(title)\(source):\n\(dialogue)\n\nWrite the recap."
    }

    /// Shown on every catch-up.
    public static let label = "Written on this Mac from the dialogue before this point only; may be wrong."
}

/// Speech recognition for the film helpers and the notes must run on this Mac. This is the one rule
/// every request goes through: if on-device recognition isn't there, the request is refused (no server fallback).
public enum OnDeviceRule {
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case notOnDevice
        case notAllowed
        public var description: String {
            switch self {
            case .notOnDevice: return "On-device speech recognition isn't available for this language on this Mac"
            case .notAllowed: return "macOS isn't letting SameSofa use speech recognition (System Settings ▸ Privacy & Security ▸ Speech Recognition)"
            }
        }
    }

    public static func check(supportsOnDevice: Bool, authorized: Bool) throws {
        guard supportsOnDevice else { throw Refusal.notOnDevice }
        guard authorized else { throw Refusal.notAllowed }
    }
}
