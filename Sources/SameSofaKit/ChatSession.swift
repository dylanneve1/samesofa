import Combine
import Foundation
import SameSofaCore

/// The chat of the call in progress (1.6): messages and GIFs between the two Macs, over the
/// call's own encrypted data channels and nothing else. Owned by the `Party`, which hands it
/// what arrives and gives it the channels to send on. Main thread only.
public final class ChatSession: ObservableObject {
    @Published public private(set) var log = ChatLog()
    /// What the partner's chat can do; nil: it hasn't said (an older SameSofa: no chat).
    @Published public private(set) var partnerFeatures: ChatFeatures?
    @Published public private(set) var partnerTyping = false
    /// Something to tell this person for a moment ("That GIF is too big…"); cleared by the view.
    @Published public var notice: String?
    /// Each message from the partner as it arrives (for a peek while the chat is closed).
    public let arrivals = PassthroughSubject<ChatEntry, Never>()

    /// Messages sent / received (tests).
    public private(set) var sentCount = 0
    public private(set) var receivedCount = 0
    /// GIFs fully received (tests).
    public private(set) var gifsReceived = 0

    // Set by the party.
    /// Sends on "control".
    var sendControl: (ControlMessage) -> Void = { _ in }
    /// Sends on "chat" (GIF announcements and parts); nil: no chat channel in this call (yet).
    var chatChannel: () -> ControlChannel? = { nil }
    /// Test hook: behave like a SameSofa from before 1.6 (no hello, everything about chat ignored).
    public var actsOld = false

    private var assembler = GifAssembler()
    private var typingSignal = TypingSignal()
    private var burst = ChatBurst()
    private struct Outgoing { let id: String; let parts: [Data]; var next: Int }
    private var outgoing: [Outgoing] = []
    private var timer: Timer?

    public init() {}

    /// The partner can chat with this copy.
    public var canChat: Bool { partnerFeatures != nil }

    public var isOpen: Bool {
        get { log.isOpen }
        set { log.isOpen = newValue }
    }

    // MARK: Connection

    /// A control channel is open (a new call or a reconnect).
    func connectionOpened() {
        guard !actsOld else { return }
        sendControl(.chatHello(ChatFeatures()))
    }

    /// The call dropped or ended: whatever was on its way is lost; the messages stay.
    func connectionLost() {
        for id in assembler.reset() { log.setGif(id, .missing("This GIF didn't arrive")) }
        for o in outgoing { log.setGif(o.id, .missing("This GIF couldn't be sent")) }
        outgoing.removeAll()
        partnerTyping = false
        log.partnerTyping(false)
        stopTimerIfIdle()
    }

    /// The partner left the room (a new partner may come): forget what it could do.
    func partnerGone() {
        connectionLost()
        partnerFeatures = nil
    }

    // MARK: Receiving

    /// A chat message from the partner (from either channel).
    func receive(_ message: ControlMessage, onChatChannel: Bool) {
        guard !actsOld else { return }
        switch message {
        case .chatHello(let features):
            let first = partnerFeatures == nil
            partnerFeatures = features
            if first { Log.debug("chat: partner can chat (version \(features.version))") }
        case .chatTyping(let typing):
            guard canChat else { return }
            log.partnerTyping(typing)
            partnerTyping = typing
            if typing { startTimer() }
        case .chat(let raw):
            guard canChat, let message = raw.sanitized() else { return }
            var gif = ChatEntry.Gif.none
            if let info = message.gif {
                // Only on the chat channel: its parts follow it there, in order.
                guard onChatChannel else { return }
                gif = assembler.expect(id: message.id, info: info) ? .loading(0) : .missing("A GIF that couldn't be taken")
                startTimer()
            }
            let entry = ChatEntry(message: message, fromPartner: true, gif: gif)
            guard log.add(entry) else { return }
            receivedCount += 1
            partnerTyping = false
            arrivals.send(entry)
        case .chatGifPart(let id, let index, let data):
            guard canChat, onChatChannel else { return }
            switch assembler.add(id: id, index: index, data: data) {
            case .progress(let f): log.setGif(id, .loading(f))
            case .done(let gif):
                log.setGif(id, .ready(gif))
                gifsReceived += 1
            case .failed(let why): log.setGif(id, .missing(why))
            case .ignored: break
            }
        default:
            break
        }
    }

    // MARK: Sending

    /// Why nothing can be sent right now (nil: it can).
    public func sendProblem(partnerName: String) -> String? {
        if actsOld { return "Chat is off" }
        if partnerFeatures == nil { return "\(partnerName)'s SameSofa needs 1.6 for chat" }
        return nil
    }

    /// Sends what was typed: words, or a web address (a GIF if it is one this Mac can fetch, else a link).
    public func send(typed: String) {
        switch ChatInput.parse(typed) {
        case .empty: return
        case .text(let text): sendMessage(ChatMessage(text: text))
        case .link(let url):
            if ChatInput.looksLikeGif(url) {
                Task { @MainActor in await self.sendGif(from: url) }
            } else {
                sendMessage(ChatMessage(link: url.absoluteString))
            }
        }
        typingStopped()
    }

    /// Sends a message on "control" (words, links) and shows it here.
    public func sendMessage(_ message: ChatMessage) {
        guard canChat, !actsOld else { notice = "Your partner can't get chat messages yet"; return }
        guard burst.allow() else { notice = "Slow down a little 💌"; return }
        guard let clean = message.sanitized() else { return }
        log.add(ChatEntry(message: clean, fromPartner: false))
        sentCount += 1
        sendControl(.chat(clean))
    }

    /// Sends a GIF (bytes): announced on "chat", then its parts, a few at a time so nothing else waits.
    public func sendGif(_ data: Data, source: String? = nil) {
        if let problem = GifData.problem(data) { notice = problem; return }
        guard canChat, !actsOld else { notice = "Your partner can't get chat messages yet"; return }
        if let max = partnerFeatures?.gifMaxBytes, data.count > max { notice = "That GIF is too big for your partner's SameSofa"; return }
        guard let channel = chatChannel() else { notice = "The GIF channel isn't ready yet; try again in a moment"; return }
        guard burst.allow() else { notice = "Slow down a little 💌"; return }
        let info = ChatGifInfo.describing(data, aspect: GifData.aspect(data), source: source)
        let message = ChatMessage(gif: info)
        log.add(ChatEntry(message: message, fromPartner: false, gif: .loading(0)))
        sentCount += 1
        channel.send(.chat(message))
        outgoing.append(Outgoing(id: message.id, parts: GifData.parts(data), next: 0))
        sentGifs[message.id] = data
        startTimer()
    }

    /// The pictures of GIFs being sent (shown in full once sent).
    private var sentGifs: [String: Data] = [:]

    /// Fetches a GIF from the web **on this Mac** (the person pasted its address here) and sends its bytes,
    /// so the partner's Mac never fetches anything. Not a GIF, or too big: sent as a link instead.
    @MainActor
    public func sendGif(from url: URL) async {
        let target = ChatInput.gifURL(for: url)
        switch await GifFetcher.fetch(target) {
        case .success(let data): sendGif(data, source: target.host)
        case .failure: sendMessage(ChatMessage(link: url.absoluteString))
        }
    }

    /// A card made on this Mac (a spark or trivia): shown only here, until sent.
    public func addLocal(_ text: String, isAI: Bool = true) -> String {
        let message = ChatMessage(text: text)
        log.add(ChatEntry(message: message, fromPartner: false, isSystem: true, isAI: isAI))
        return message.id
    }

    public func removeLocal(_ id: String) { log.remove(id) }

    /// The text box changed: "typing…" for the partner, now and then.
    public func typingChanged(_ text: String) {
        guard canChat, !actsOld, let say = typingSignal.changed(text) else { return }
        sendControl(.chatTyping(say))
    }

    public func typingStopped() {
        guard canChat, !actsOld, let say = typingSignal.stopped() else { return }
        sendControl(.chatTyping(say))
    }

    // MARK: Pacing and timeouts

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimerIfIdle() {
        if outgoing.isEmpty, assembler.inFlight == 0, !partnerTyping { timer?.invalidate(); timer = nil }
    }

    /// Below this much waiting in the chat channel's buffer, another part goes (keeps it a trickle beside the film).
    static let bufferLow: UInt64 = 64 * 1024

    private func tick() {
        let now = Date()
        if partnerTyping, !log.partnerIsTyping(now: now) { partnerTyping = false }
        for id in assembler.dropStalled(now: now) { log.setGif(id, .missing("This GIF didn't arrive")) }
        if var o = outgoing.first, let channel = chatChannel() {
            // At most two parts per tick, and only while little is waiting: about 2 MB/s at most.
            var sent = 0
            while o.next < o.parts.count, sent < 2, channel.queued == 0, channel.bufferedAmount < Self.bufferLow {
                channel.send(.chatGifPart(id: o.id, index: o.next, data: o.parts[o.next]))
                o.next += 1
                sent += 1
            }
            if o.next >= o.parts.count {
                outgoing.removeFirst()
                log.setGif(o.id, sentGifs.removeValue(forKey: o.id).map { .ready($0) } ?? .missing("GIF"))
            } else {
                outgoing[0] = o
                log.setGif(o.id, .loading(Double(o.next) / Double(o.parts.count)))
            }
        }
        stopTimerIfIdle()
    }
}

/// Fetches a GIF from the web on this Mac: no cookies, no cache, a short timeout, at most `ChatLimits.gifMaxBytes`.
public enum GifFetcher {
    public enum Failure: Error { case notAGif, tooBig, network }

    public static func fetch(_ url: URL) async -> Result<Data, Failure> {
        guard url.scheme?.lowercased() == "https" else { return .failure(.network) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("image/gif", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return .failure(.network) }
            if response.expectedContentLength > Int64(ChatLimits.gifMaxBytes) { return .failure(.tooBig) }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > ChatLimits.gifMaxBytes { return .failure(.tooBig) }
            }
            return GifData.isGIF(data) ? .success(data) : .failure(.notAGif)
        } catch {
            return .failure(.network)
        }
    }
}
