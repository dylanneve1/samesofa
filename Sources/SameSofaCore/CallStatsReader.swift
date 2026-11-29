import Foundation

// Turns WebRTC's statistics report (RTCStatsReport, the same thing a
// browser's getStats() returns) into the figures "Stats for nerds" shows.
// Kept free of WebRTC types so it can be tested with plain dictionaries.

/// One entry of a stats report: its id, type ("inbound-rtp", "candidate-pair", ...) and values.
public struct StatEntry {
    public var id: String
    public var type: String
    /// Microseconds.
    public var timestamp: Double
    public var values: [String: Any]

    public init(id: String, type: String, timestamp: Double, values: [String: Any]) {
        self.id = id
        self.type = type
        self.timestamp = timestamp
        self.values = values
    }

    func number(_ key: String) -> Double? {
        switch values[key] {
        case let n as NSNumber: return n.doubleValue
        case let d as Double: return d
        case let i as Int: return Double(i)
        case let s as String: return Double(s)
        default: return nil
        }
    }

    func string(_ key: String) -> String? { values[key] as? String ?? (values[key] as? NSString).map { $0 as String } }
    func bool(_ key: String) -> Bool? { (values[key] as? NSNumber)?.boolValue ?? values[key] as? Bool }
}

/// A video stream one way.
public struct VideoFigures: Equatable, Sendable {
    public var width = 0
    public var height = 0
    public var fps = 0.0
    /// Bits per second.
    public var bitrate = 0.0
    public var codec: String?

    public var line: String {
        var parts: [String] = []
        if width > 0 { parts.append("\(width)×\(height)") }
        if fps > 0 { parts.append(String(format: "%.0f fps", fps)) }
        parts.append(CallFigures.rateText(bitrate))
        if let codec { parts.append(codec) }
        return parts.joined(separator: " · ")
    }
}

/// What the call's connection is doing right now.
public struct CallFigures: Equatable, Sendable {
    public var rttMs: Double?
    public var jitterMs: Double?
    /// Packets lost on the way here, percent, since the last reading.
    public var lossPercent: Double?
    public var path: ConnectionPath?
    /// "udp", "tcp" (relay transport included).
    public var transport: String?
    /// The network's estimate of what can be sent (bits per second).
    public var availableOutgoing: Double?
    public var videoOut: VideoFigures?
    public var videoIn: VideoFigures?
    public var audioCodec: String?
    public var audioOut = 0.0
    public var audioIn = 0.0
    /// The film's data channel bytes, both ways, per second (bytes).
    public var dataOutRate = 0.0
    public var dataInRate = 0.0

    public init() {}

    public var grade: QualityGrade {
        guard let rttMs else { return .unknown }
        return QualityGrade.of(rttMs: rttMs, lossPercent: lossPercent ?? 0)
    }

    public static func rateText(_ bitsPerSecond: Double) -> String {
        guard bitsPerSecond.isFinite, bitsPerSecond > 0 else { return "0 kbit/s" }
        return bitsPerSecond >= 1_000_000 ? String(format: "%.2f Mbit/s", bitsPerSecond / 1_000_000) : String(format: "%.0f kbit/s", bitsPerSecond / 1000)
    }
}

/// Reads successive reports; rates and loss come from the difference to the previous one.
public struct CallStatsReader {
    private struct Mark { var bytes: Double; var t: Double; var lost: Double; var received: Double }
    private var previous: [String: Mark] = [:]

    public init() {}

    static func isPrivate(_ address: String?) -> Bool {
        guard let a = address?.lowercased(), !a.isEmpty else { return false }
        if a.hasPrefix("10.") || a.hasPrefix("192.168.") || a.hasPrefix("169.254.") || a.hasPrefix("fe80:") || a.hasPrefix("fd") || a.hasPrefix("fc") { return true }
        if a == "127.0.0.1" || a == "::1" || a.hasSuffix(".local") { return true }
        if a.hasPrefix("172.") {
            let second = a.split(separator: ".").dropFirst().first.flatMap { Int($0) } ?? 0
            return (16...31).contains(second)
        }
        return false
    }

    /// How a candidate pair travels: a relay on either end is a relay; two
    /// addresses on a private network (or mDNS names) are the same network.
    public static func path(localType: String?, remoteType: String?, localAddress: String?, remoteAddress: String?) -> ConnectionPath {
        if localType == "relay" || remoteType == "relay" { return .relay }
        let localNear = localType == "host" || (localType == "prflx" && isPrivate(localAddress))
        let remoteNear = remoteType == "host" || (remoteType == "prflx" && isPrivate(remoteAddress))
        if localNear && remoteNear { return .lan }
        if isPrivate(localAddress) && isPrivate(remoteAddress) && localType != "srflx" && remoteType != "srflx" { return .lan }
        return .internet
    }

    static func codecName(_ mime: String?) -> String? {
        guard let mime else { return nil }
        let name = mime.split(separator: "/").last.map(String.init) ?? mime
        switch name.lowercased() {
        case "opus": return "Opus"
        case "h264": return "H.264"
        case "h265": return "HEVC"
        case "vp8": return "VP8"
        case "vp9": return "VP9"
        case "av1": return "AV1"
        default: return name
        }
    }

    private mutating func rate(_ key: String, bytes: Double?, at t: Double) -> Double {
        guard let bytes else { return 0 }
        defer { previous[key, default: Mark(bytes: 0, t: 0, lost: 0, received: 0)].bytes = bytes; previous[key]?.t = t }
        guard let p = previous[key], t > p.t, bytes >= p.bytes else { return 0 }
        return (bytes - p.bytes) * 8 / ((t - p.t) / 1_000_000)
    }

    public mutating func read(_ entries: [StatEntry]) -> CallFigures {
        var f = CallFigures()
        var byID: [String: StatEntry] = [:]
        for e in entries { byID[e.id] = e }

        // The pair in use: the transport says which; otherwise the nominated, succeeded one.
        let selectedID = entries.first { $0.type == "transport" }?.string("selectedCandidatePairId")
        let pairs = entries.filter { $0.type == "candidate-pair" }
        let pair = selectedID.flatMap { byID[$0] }
            ?? pairs.first { $0.string("state") == "succeeded" && $0.bool("nominated") == true }
            ?? pairs.first { $0.string("state") == "succeeded" }
        if let pair {
            if let rtt = pair.number("currentRoundTripTime") { f.rttMs = rtt * 1000 }
            f.availableOutgoing = pair.number("availableOutgoingBitrate")
            let local = pair.string("localCandidateId").flatMap { byID[$0] }
            let remote = pair.string("remoteCandidateId").flatMap { byID[$0] }
            if local != nil || remote != nil {
                f.path = Self.path(localType: local?.string("candidateType"), remoteType: remote?.string("candidateType"),
                                   localAddress: local?.string("address") ?? local?.string("ip"),
                                   remoteAddress: remote?.string("address") ?? remote?.string("ip"))
                f.transport = (local?.string("relayProtocol") ?? local?.string("protocol"))
            }
        }

        var lost = 0.0, received = 0.0, lostBefore = 0.0, receivedBefore = 0.0
        var jitters: [Double] = []
        for e in entries {
            let kind = e.string("kind") ?? e.string("mediaType")
            let codec = e.string("codecId").flatMap { byID[$0] }.flatMap { Self.codecName($0.string("mimeType")) }
            switch (e.type, kind) {
            case ("inbound-rtp", "audio"):
                f.audioIn = rate(e.id, bytes: e.number("bytesReceived"), at: e.timestamp)
                if let j = e.number("jitter") { jitters.append(j * 1000) }
                if f.audioCodec == nil { f.audioCodec = codec }
            case ("inbound-rtp", "video"):
                var v = VideoFigures()
                v.width = Int(e.number("frameWidth") ?? 0)
                v.height = Int(e.number("frameHeight") ?? 0)
                v.fps = e.number("framesPerSecond") ?? 0
                v.bitrate = rate(e.id, bytes: e.number("bytesReceived"), at: e.timestamp)
                v.codec = codec
                f.videoIn = v
            case ("outbound-rtp", "video"):
                var v = f.videoOut ?? VideoFigures()
                // Simulcast layers: the biggest one is what is described; the rates add up.
                let w = Int(e.number("frameWidth") ?? 0)
                if w >= v.width {
                    v.width = w
                    v.height = Int(e.number("frameHeight") ?? 0)
                    v.fps = e.number("framesPerSecond") ?? 0
                }
                v.bitrate += rate(e.id, bytes: e.number("bytesSent"), at: e.timestamp)
                v.codec = v.codec ?? codec
                f.videoOut = v
            case ("outbound-rtp", "audio"):
                f.audioOut = rate(e.id, bytes: e.number("bytesSent"), at: e.timestamp)
                f.audioCodec = f.audioCodec ?? codec
            case ("remote-inbound-rtp", _):
                if f.rttMs == nil, let rtt = e.number("roundTripTime") { f.rttMs = rtt * 1000 }
            case ("data-channel", _):
                f.dataOutRate += rate(e.id + "-out", bytes: e.number("bytesSent"), at: e.timestamp) / 8
                f.dataInRate += rate(e.id + "-in", bytes: e.number("bytesReceived"), at: e.timestamp) / 8
            default:
                break
            }
            if e.type == "inbound-rtp", let l = e.number("packetsLost"), let r = e.number("packetsReceived") {
                let key = e.id + "-loss"
                let p = previous[key]
                lost += l
                received += r
                lostBefore += p?.lost ?? 0
                receivedBefore += p?.received ?? 0
                previous[key] = Mark(bytes: 0, t: e.timestamp, lost: l, received: r)
            }
        }
        if !jitters.isEmpty { f.jitterMs = jitters.max() }
        let dl = max(0, lost - lostBefore), dr = max(0, received - receivedBefore)
        if dl + dr > 0 { f.lossPercent = dl / (dl + dr) * 100 } else if received > 0 { f.lossPercent = 0 }
        return f
    }
}
