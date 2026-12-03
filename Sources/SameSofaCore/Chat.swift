import CryptoKit
import Foundation

// Chat (1.6): little messages and GIFs during a call, between the two Macs only.
// Text, typing and links travel on the "control" data channel; a GIF's bytes
// travel on a "chat" data channel of their own, in small parts, so they never
// sit in front of the playback messages. Partners before 1.6 can't decode any
// of it and ignore it; this copy only chats with a partner that said `chatHello`.

/// Sizes and timings of the chat.
public enum ChatLimits {
    /// The chat's own protocol version (in `chatHello`).
    public static let version = 1
    /// Longest message, in characters (longer is cut).
    public static let textMax = 1000
    /// Biggest GIF sent as data (bigger ones can only be shared as a link).
    public static let gifMaxBytes = 2 * 1024 * 1024
    /// One part of a GIF on the "chat" channel (well under any data channel's message size).
    public static let gifPartBytes = 32 * 1024
    /// Most parts a GIF may have.
    public static var gifMaxParts: Int { (gifMaxBytes + gifPartBytes - 1) / gifPartBytes }
    /// GIFs arriving at the same time (more are refused until one is done).
    public static let gifsInFlight = 4
    /// A GIF that stops arriving for this long is given up (s).
    public static let gifStall: TimeInterval = 30
    /// "Typing…" goes away by itself after this long without news (s).
    public static let typingTimeout: TimeInterval = 6
    /// While typing, "I'm typing" is said again at most this often (s).
    public static let typingRepeat: TimeInterval = 3
    /// Messages kept in a call's chat (older ones scroll away).
    public static let logMax = 300
    /// GIFs whose pictures are kept in memory (older ones say "GIF").
    public static let gifsKept = 40
    /// Messages a person may send in 10 seconds (a cap, so it stays a chat, not a flood).
    public static let burstMax = 20
}

/// What a partner's chat can do (it said so in `chatHello`).
public struct ChatFeatures: Codable, Equatable, Sendable {
    public var version: Int
    /// The biggest GIF it takes as data.
    public var gifMaxBytes: Int?

    public init(version: Int = ChatLimits.version, gifMaxBytes: Int? = ChatLimits.gifMaxBytes) {
        self.version = version
        self.gifMaxBytes = gifMaxBytes
    }

    enum CodingKeys: String, CodingKey { case version, gifMaxBytes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        gifMaxBytes = try? c.decodeIfPresent(Int.self, forKey: .gifMaxBytes)
    }
}

/// A GIF on its way: its bytes follow in `parts` parts on the "chat" channel.
public struct ChatGifInfo: Codable, Equatable, Sendable {
    public var bytes: Int
    public var parts: Int
    /// SHA-256 of the whole GIF (hex), to check what arrived.
    public var sha256: String
    /// Width over height, so the bubble has its shape before the picture arrives (nil: unknown).
    public var aspect: Double?
    /// Where it came from (a host name, e.g. "media.giphy.com"), shown small under it.
    public var source: String?

    public init(bytes: Int, parts: Int, sha256: String, aspect: Double? = nil, source: String? = nil) {
        self.bytes = bytes
        self.parts = parts
        self.sha256 = sha256
        self.aspect = aspect
        self.source = source
    }

    /// The description of `data` sent as a GIF.
    public static func describing(_ data: Data, aspect: Double? = nil, source: String? = nil) -> ChatGifInfo {
        ChatGifInfo(bytes: data.count, parts: max(1, (data.count + ChatLimits.gifPartBytes - 1) / ChatLimits.gifPartBytes),
                    sha256: GifData.sha256(data), aspect: aspect, source: source)
    }

    enum CodingKeys: String, CodingKey { case bytes, parts, sha256, aspect, source }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bytes = try c.decode(Int.self, forKey: .bytes)
        parts = try c.decode(Int.self, forKey: .parts)
        sha256 = try c.decode(String.self, forKey: .sha256)
        aspect = try? c.decodeIfPresent(Double.self, forKey: .aspect)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
    }
}

/// One chat message: words, a GIF, or a link (a GIF too big to send, or any web address).
public struct ChatMessage: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var text: String?
    public var gif: ChatGifInfo?
    /// A web address, shown as a link; the other Mac never fetches it by itself.
    public var link: String?
    public var sentAt: Date

    public init(id: String = UUID().uuidString, text: String? = nil, gif: ChatGifInfo? = nil, link: String? = nil, sentAt: Date = Date()) {
        self.id = id
        self.text = text
        self.gif = gif
        self.link = link
        self.sentAt = sentAt
    }

    enum CodingKeys: String, CodingKey { case id, text, gif, link, sentAt }

    /// Lenient: a newer partner may add things; what can't be read is left out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        gif = try? c.decodeIfPresent(ChatGifInfo.self, forKey: .gif)
        link = try? c.decodeIfPresent(String.self, forKey: .link)
        sentAt = (try? c.decodeIfPresent(Date.self, forKey: .sentAt)) ?? Date()
    }

    /// A message from a partner, made safe to show: ids and text of sane length, a link only if it is http(s),
    /// a GIF only within the limits. nil: nothing left worth showing.
    public func sanitized(now: Date = Date()) -> ChatMessage? {
        guard !id.isEmpty, id.count <= 64 else { return nil }
        var m = self
        if let t = text {
            let trimmed = String(t.prefix(ChatLimits.textMax)).trimmingCharacters(in: .whitespacesAndNewlines)
            m.text = trimmed.isEmpty ? nil : trimmed
        }
        if let l = link {
            m.link = ChatInput.webURL(l).map(\.absoluteString)
        }
        if let g = gif, !(g.bytes > 0 && g.bytes <= ChatLimits.gifMaxBytes && g.parts >= 1 && g.parts <= ChatLimits.gifMaxParts
                          && g.parts == (g.bytes + ChatLimits.gifPartBytes - 1) / ChatLimits.gifPartBytes && g.sha256.count == 64) {
            m.gif = nil
        }
        if let a = m.gif?.aspect, !(a.isFinite && a > 0.1 && a < 10) { m.gif?.aspect = nil }
        if let s = m.gif?.source { m.gif?.source = String(s.prefix(80)) }
        // A partner's clock may be off: never show a message from the future.
        if m.sentAt > now { m.sentAt = now }
        guard m.text != nil || m.gif != nil || m.link != nil else { return nil }
        return m
    }
}

/// What someone typed into the chat box.
public enum ChatInput: Equatable {
    case text(String)
    /// A web address alone: maybe a GIF (tried as one first on the sending Mac), else a link.
    case link(URL)
    case empty

    public static func parse(_ raw: String) -> ChatInput {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        if !text.contains(where: \.isWhitespace), let url = webURL(text) { return .link(url) }
        return .text(String(text.prefix(ChatLimits.textMax)))
    }

    /// `text` as an http(s) address with a host, or nil.
    public static func webURL(_ text: String) -> URL? {
        guard text.count <= 2048, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// The address to fetch a GIF from: a GIPHY page ("giphy.com/gifs/cute-cat-AbC123") becomes
    /// its GIF ("media.giphy.com/media/AbC123/giphy.gif"); anything else stays as it is.
    public static func gifURL(for url: URL) -> URL {
        guard let host = url.host?.lowercased(), host == "giphy.com" || host == "www.giphy.com" else { return url }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2, parts[0] == "gifs" || parts[0] == "stickers" else { return url }
        let slug = parts[1]
        let id = slug.split(separator: "-").last.map(String.init) ?? slug
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber }) else { return url }
        return URL(string: "https://media.giphy.com/media/\(id)/giphy.gif") ?? url
    }

    /// Does the address look like a GIF (worth fetching on the sending Mac)?
    public static func looksLikeGif(_ url: URL) -> Bool {
        let u = gifURL(for: url)
        if u.pathExtension.lowercased() == "gif" { return true }
        let host = u.host?.lowercased() ?? ""
        return host.hasSuffix("giphy.com") || host.hasSuffix("tenor.com") || host.hasSuffix("media.tenor.com")
    }
}

/// GIF bytes.
public enum GifData {
    /// Starts like a GIF ("GIF87a" or "GIF89a").
    public static func isGIF(_ data: Data) -> Bool {
        guard data.count >= 6 else { return false }
        let head = Array(data.prefix(6))
        return head == Array("GIF87a".utf8) || head == Array("GIF89a".utf8)
    }

    /// Width over height from the GIF's header (nil: not a GIF, or nonsense).
    public static func aspect(_ data: Data) -> Double? {
        guard isGIF(data), data.count >= 10 else { return nil }
        let b = Array(data[data.startIndex + 6 ..< data.startIndex + 10])
        let w = Int(b[0]) | Int(b[1]) << 8, h = Int(b[2]) | Int(b[3]) << 8
        guard w > 0, h > 0 else { return nil }
        return Double(w) / Double(h)
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Why `data` can't be sent as a GIF (nil: it can).
    public static func problem(_ data: Data) -> String? {
        if !isGIF(data) { return "That isn't a GIF" }
        if data.count > ChatLimits.gifMaxBytes { return "That GIF is too big to send (\(data.count / 1024 / 1024 + 1) MB; up to 2 MB)" }
        return nil
    }

    /// The parts `data` goes over the channel in.
    public static func parts(_ data: Data) -> [Data] {
        stride(from: 0, to: data.count, by: ChatLimits.gifPartBytes).map {
            data.subdata(in: data.startIndex + $0 ..< data.startIndex + min(data.count, $0 + ChatLimits.gifPartBytes))
        }
    }
}

/// Puts GIFs back together from their parts, refusing anything outside the limits.
public struct GifAssembler {
    struct Pending {
        var info: ChatGifInfo
        var parts: [Int: Data] = [:]
        var received = 0
        var lastNews: Date
    }

    public enum Outcome: Equatable {
        /// Taken; this share of the GIF has arrived.
        case progress(Double)
        case done(Data)
        /// The GIF can't be had (`reason` says why); its parts are dropped.
        case failed(String)
        /// Not about a GIF on its way (an unknown id, a repeat): ignored.
        case ignored
    }

    private var pending: [String: Pending] = [:]

    public init() {}

    public var inFlight: Int { pending.count }

    /// A GIF announced: its parts are taken from now on. false: refused (too many at once, or bad sizes).
    public mutating func expect(id: String, info: ChatGifInfo, now: Date = Date()) -> Bool {
        guard pending[id] == nil else { return true }
        guard pending.count < ChatLimits.gifsInFlight, info.bytes > 0, info.bytes <= ChatLimits.gifMaxBytes,
              info.parts == (info.bytes + ChatLimits.gifPartBytes - 1) / ChatLimits.gifPartBytes else { return false }
        pending[id] = Pending(info: info, lastNews: now)
        return true
    }

    public mutating func add(id: String, index: Int, data: Data, now: Date = Date()) -> Outcome {
        guard var p = pending[id] else { return .ignored }
        guard index >= 0, index < p.info.parts else { pending[id] = nil; return .failed("A part of the GIF didn't fit") }
        guard p.parts[index] == nil else { return .ignored }
        let expected = index == p.info.parts - 1 ? p.info.bytes - index * ChatLimits.gifPartBytes : ChatLimits.gifPartBytes
        guard data.count == expected else { pending[id] = nil; return .failed("A part of the GIF had the wrong size") }
        p.parts[index] = data
        p.received += data.count
        p.lastNews = now
        guard p.parts.count == p.info.parts else {
            pending[id] = p
            return .progress(Double(p.received) / Double(p.info.bytes))
        }
        pending[id] = nil
        var whole = Data(capacity: p.info.bytes)
        for i in 0..<p.info.parts { whole.append(p.parts[i]!) }
        guard GifData.sha256(whole) == p.info.sha256.lowercased() else { return .failed("The GIF arrived damaged") }
        guard GifData.isGIF(whole) else { return .failed("That wasn't a GIF") }
        return .done(whole)
    }

    /// GIFs that stopped arriving: given up, their ids returned.
    public mutating func dropStalled(now: Date = Date()) -> [String] {
        let stalled = pending.filter { now.timeIntervalSince($0.value.lastNews) > ChatLimits.gifStall }.map(\.key)
        for id in stalled { pending[id] = nil }
        return stalled.sorted()
    }

    /// The call is over (or reconnecting): whatever was on its way is gone.
    public mutating func reset() -> [String] {
        let ids = pending.keys.sorted()
        pending.removeAll()
        return ids
    }
}

/// One line in the chat as this Mac shows it.
public struct ChatEntry: Identifiable, Equatable {
    public enum Gif: Equatable {
        case none
        /// Arriving (or being sent): this share of it so far.
        case loading(Double)
        case ready(Data)
        /// Kept no longer (memory) or never arrived; `note` says which.
        case missing(String)
    }

    public var message: ChatMessage
    public var fromPartner: Bool
    public var gif: Gif
    /// A note from SameSofa itself (e.g. "Nyika's SameSofa needs 1.6 for chat"), not from either person.
    public var isSystem: Bool
    /// Made on this Mac by the on-device model and not sent (a spark or trivia card).
    public var isAI: Bool
    public var id: String { message.id }

    public init(message: ChatMessage, fromPartner: Bool, gif: Gif = .none, isSystem: Bool = false, isAI: Bool = false) {
        self.message = message
        self.fromPartner = fromPartner
        self.gif = gif
        self.isSystem = isSystem
        self.isAI = isAI
    }
}

/// The chat of one call, as this Mac shows it: the messages, unread ones, and whether the partner is typing.
public struct ChatLog: Equatable {
    public private(set) var entries: [ChatEntry] = []
    /// Messages from the partner that arrived while the chat was closed.
    public private(set) var unread = 0
    public var isOpen = false {
        didSet { if isOpen { unread = 0 } }
    }
    private var partnerTypingUntil: Date?

    public init() {}

    public func partnerIsTyping(now: Date = Date()) -> Bool {
        guard let until = partnerTypingUntil else { return false }
        return now < until
    }

    public mutating func partnerTyping(_ typing: Bool, now: Date = Date()) {
        partnerTypingUntil = typing ? now.addingTimeInterval(ChatLimits.typingTimeout) : nil
    }

    /// Adds a message (a repeat of one already here is ignored). true: added.
    @discardableResult
    public mutating func add(_ entry: ChatEntry) -> Bool {
        guard !entries.contains(where: { $0.id == entry.id }) else { return false }
        entries.append(entry)
        if entry.fromPartner {
            // Whatever the partner was typing has been sent.
            partnerTypingUntil = nil
            if !isOpen && !entry.isSystem { unread += 1 }
        }
        if entries.count > ChatLimits.logMax { entries.removeFirst(entries.count - ChatLimits.logMax) }
        // Keep the newest GIFs' pictures only.
        var kept = 0
        for i in entries.indices.reversed() {
            if case .ready = entries[i].gif {
                kept += 1
                if kept > ChatLimits.gifsKept { entries[i].gif = .missing("GIF") }
            }
        }
        return true
    }

    public mutating func setGif(_ id: String, _ gif: ChatEntry.Gif) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].gif = gif
    }

    public mutating func remove(_ id: String) {
        entries.removeAll { $0.id == id }
    }

    public func entry(_ id: String) -> ChatEntry? { entries.first { $0.id == id } }

    /// The last message from the partner (for a peek while the chat is closed).
    public var lastFromPartner: ChatEntry? { entries.last { $0.fromPartner && !$0.isSystem } }
}

/// When to tell the partner "typing…" and when to stop: at most once every few seconds while the box changes.
public struct TypingSignal {
    private var lastSaid: Date?
    public private(set) var typing = false

    public init() {}

    /// The box now holds `text`; returns what to send (nil: nothing).
    public mutating func changed(_ text: String, now: Date = Date()) -> Bool? {
        let has = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if has {
            if !typing || lastSaid.map({ now.timeIntervalSince($0) >= ChatLimits.typingRepeat }) ?? true {
                typing = true
                lastSaid = now
                return true
            }
            return nil
        }
        return stopped()
    }

    /// The message went (or the box emptied): send `false` if "typing" had been said.
    public mutating func stopped() -> Bool? {
        guard typing else { return nil }
        typing = false
        lastSaid = nil
        return false
    }
}

/// At most `ChatLimits.burstMax` messages in ten seconds.
public struct ChatBurst {
    private var sent: [Date] = []
    public init() {}
    public mutating func allow(now: Date = Date()) -> Bool {
        sent = sent.filter { now.timeIntervalSince($0) < 10 }
        guard sent.count < ChatLimits.burstMax else { return false }
        sent.append(now)
        return true
    }
}

/// "21:04" today, "Tue 21:04" this week, else a short date.
public enum ChatTime {
    public static func label(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            f.setLocalizedDateFormatFromTemplate("jmm")
        } else if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 6 {
            f.setLocalizedDateFormatFromTemplate("EEE jmm")
        } else {
            f.setLocalizedDateFormatFromTemplate("dMMM jmm")
        }
        return f.string(from: date)
    }
}
