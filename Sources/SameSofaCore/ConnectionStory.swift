import Foundation

// The connection in plain sentences (1.7): the figures of the report after a
// call ("RTT 34 ms, 1 reconnect") told as two or three short sentences. Only
// about the connection, never about the people. Worked out from what the
// session record already keeps on this Mac; nothing new is measured or sent.

/// One time the call dropped and came back (or didn't).
public struct DropRecord: Codable, Equatable, Sendable {
    public var at: Date
    /// How long until the call was back (seconds; nil: it never came back).
    public var seconds: Double?

    public init(at: Date, seconds: Double?) {
        self.at = at
        self.seconds = seconds
    }
}

public enum ConnectionStory {
    /// "21:14".
    static func clock(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func count(_ n: Int) -> String {
        switch n {
        case 1: return "once"
        case 2: return "twice"
        default: return "\(n) times"
        }
    }

    /// Two or three sentences about how the connection did.
    public static func sentences(_ r: SessionRecord, calendar: Calendar = .current) -> [String] {
        var out: [String] = []
        let q = r.quality
        let drops = r.drops ?? []
        let dropCount = max(r.reconnects, drops.count)
        if dropCount == 0 {
            out.append(q.samples > 0 ? "The call never dropped." : "The call never dropped (no connection figures were measured).")
        } else {
            var s = "The call dropped \(count(dropCount))"
            if !drops.isEmpty, drops.count <= 3 {
                s += " (at " + listJoin(drops.map { clock($0.at, calendar: calendar) }) + ")"
            }
            let back = drops.compactMap(\.seconds)
            if let worst = back.max(), back.count == drops.count, !drops.isEmpty {
                s += worst < 15 ? " and was back within \(Int(max(1, worst.rounded()))) s\(drops.count > 1 ? " each time" : "")." : ", the longest gap \(worst < 60 ? "\(Int(worst.rounded())) s" : DurationText.short(worst))."
            } else {
                s += "."
            }
            out.append(s)
        }
        if q.samples > 0 {
            let rtt = Int(q.averageRttMs.rounded()), worst = Int(q.worstRttMs.rounded())
            var s = "Sound and picture took \(rtt) ms on average to go there and back"
            if q.worstRttMs > max(150, q.averageRttMs * 3) { s += ", with a slow moment at \(worst) ms" }
            if q.averageLoss < 0.2 { s += "; almost nothing was lost on the way." }
            else if q.averageLoss < 2 { s += String(format: "; about %.1f%% of packets were lost, which is fine.", q.averageLoss) }
            else { s += String(format: "; %.1f%% of packets were lost, enough to blur the picture now and then.", q.averageLoss) }
            out.append(s)
        }
        switch q.path {
        case .lan?: out.append("You were on the same network, so the call went straight between the two Macs.")
        case .internet?: out.append("It went straight across the internet between the two Macs, no relay needed.")
        case .relay?: out.append("It had to go through the relay server, which adds a little delay; a different Wi-Fi or a cable can avoid that.")
        case nil: break
        }
        if r.notes.contains(.filmWaited) { out.append("The film waited for the transfer now and then.") }
        return Array(out.prefix(4))
    }

    static func listJoin(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }
}
