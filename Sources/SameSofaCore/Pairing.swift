import CryptoKit
import Foundation

/// Two Macs that remember each other (1.4).
///
/// Each side makes an Ed25519 key pair when it pairs; the two public keys and
/// the names the two people go by are swapped over the call's encrypted data
/// channel (`PairMessage`), never through the room server. From the two keys
/// both work out the same pair ID; the room server sees that ID, the two
/// public keys and a signature by one of them, and nothing else (see
/// server/presence.js).
public enum Pairing {
    /// Mixed into the pair ID, so that it is only ever a SameSofa pair ID.
    public static let pairLabel = "samesofa-pair-v1"
    /// Mixed into what is signed to say "online", so that the signature means nothing anywhere else.
    public static let presenceLabel = "samesofa-presence-v1"
    public static let keyLength = 32
    public static let maxNameLength = 40

    /// SHA-256("samesofa-pair-v1" || lower key || higher key), lowercase hex. The same on both sides.
    public static func pairID(_ a: Data, _ b: Data) -> String {
        let (low, high) = a.lexicographicallyPrecedes(b) ? (a, b) : (b, a)
        var hash = SHA256()
        hash.update(data: Data(pairLabel.utf8))
        hash.update(data: low)
        hash.update(data: high)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The bytes signed to answer the server's challenge `nonce` for `pairID`.
    public static func presenceMessage(pairID: String, nonce: String) -> Data {
        Data("\(presenceLabel)\n\(pairID)\n\(nonce)".utf8)
    }

    /// Who opens the room when the two start a call by themselves: the one with the lower key.
    public static func isLeader(own: Data, partner: Data) -> Bool { own.lexicographicallyPrecedes(partner) }

    /// A name as the other side shows it: one line, trimmed, not too long, never empty.
    public static func cleanName(_ name: String) -> String {
        let oneLine = name.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(oneLine.prefix(maxNameLength))
        return short.isEmpty ? "Your partner" : short
    }

    /// A public key as received: canonical base64 of 32 bytes, or nil.
    public static func decodeKey(_ text: String) -> Data? {
        guard let data = Data(base64Encoded: text), data.count == keyLength, data.base64EncodedString() == text else { return nil }
        return data
    }
}

/// What one side tells the other to be remembered: its public key and its name.
public struct PairCard: Codable, Equatable, Sendable {
    /// Raw Ed25519 public key, base64.
    public var publicKey: String
    public var name: String

    public init(publicKey: String, name: String) {
        self.publicKey = publicKey
        self.name = name
    }

    /// The key, if it is one.
    public var key: Data? { Pairing.decodeKey(publicKey) }
}

/// Sent as `ControlMessage.pair` on the call's control channel. Older apps ignore it.
public enum PairMessage: Codable, Equatable, Sendable {
    /// "This copy can remember you" (sent at the start of every call).
    case available
    /// "We already remember each other": SHA-256 of the pair ID with a label, which only the partner can recognise.
    case known(tag: String)
    /// "Shall we remember each other?"
    case offer(PairCard)
    /// "Yes": both now remember each other.
    case accept(PairCard)
    /// "Not now."
    case decline
}

/// The other side of a pairing, as kept on this Mac.
public struct PairedPartner: Codable, Equatable, Sendable {
    /// Their raw public key.
    public var key: Data
    /// What they call themselves (shown here only; never sent to the server).
    public var name: String
    public var since: Date

    public init(key: Data, name: String, since: Date = Date()) {
        self.key = key
        self.name = name
        self.since = since
    }
}

/// What two paired copies tell each other through the room server's presence
/// relay (`presence-relay`), to start a call by themselves. JSON objects with a "kind".
public enum PresenceNote: Equatable, Sendable {
    /// "I am (not) free for a call, and I do (not) join by myself."
    case state(idle: Bool, autoJoin: Bool)
    /// Leader -> follower: "a call starts in a moment" (both show the countdown). `manual`: one of them pressed "Call".
    case invite(id: String, manual: Bool)
    /// Either side: not now.
    case cancel(id: String)
    /// Leader -> follower: the room is open, this is its code.
    case room(id: String, code: String)
    /// "Ask the leader to call": the follower pressed "Call".
    case callMe
    /// "I have forgotten you."
    case unpaired

    public var object: [String: Any] {
        switch self {
        case .state(let idle, let autoJoin): return ["kind": "state", "idle": idle, "auto": autoJoin]
        case .invite(let id, let manual): return ["kind": "invite", "id": id, "manual": manual]
        case .cancel(let id): return ["kind": "cancel", "id": id]
        case .room(let id, let code): return ["kind": "room", "id": id, "code": code]
        case .callMe: return ["kind": "call-me"]
        case .unpaired: return ["kind": "unpaired"]
        }
    }

    public init?(_ object: [String: Any]) {
        switch object["kind"] as? String {
        case "state":
            guard let idle = object["idle"] as? Bool, let auto = object["auto"] as? Bool else { return nil }
            self = .state(idle: idle, autoJoin: auto)
        case "invite":
            guard let id = object["id"] as? String else { return nil }
            self = .invite(id: id, manual: object["manual"] as? Bool ?? false)
        case "cancel":
            guard let id = object["id"] as? String else { return nil }
            self = .cancel(id: id)
        case "room":
            guard let id = object["id"] as? String, let code = (object["code"] as? String).flatMap(RoomCode.normalize) else { return nil }
            self = .room(id: id, code: code)
        case "call-me": self = .callMe
        case "unpaired": self = .unpaired
        default: return nil
        }
    }
}
