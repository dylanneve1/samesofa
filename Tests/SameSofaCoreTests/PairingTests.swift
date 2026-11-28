import CryptoKit
import XCTest
@testable import SameSofaCore

/// Remembering each other (1.4).
final class PairingTests: XCTestCase {
    func testPairIDMatchesTheServer() {
        let k1 = Data(repeating: 1, count: 32), k2 = Data(repeating: 2, count: 32)
        // The same vector is checked in server/test/presence.test.js.
        let expected = "01ee7a20bd53135c26fab76e769ebc74d498d22cbd7db61d901bd3a4db86000e"
        XCTAssertEqual(Pairing.pairID(k1, k2), expected)
        XCTAssertEqual(Pairing.pairID(k2, k1), expected)
        XCTAssertNotEqual(Pairing.pairID(k1, Data(repeating: 3, count: 32)), expected)
    }

    func testLeaderIsTheLowerKeyOnBothSides() {
        let a = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let b = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        XCTAssertNotEqual(Pairing.isLeader(own: a, partner: b), Pairing.isLeader(own: b, partner: a))
    }

    func testPresenceSignatureChecksOut() {
        let key = Curve25519.Signing.PrivateKey()
        let id = Pairing.pairID(key.publicKey.rawRepresentation, Data(repeating: 9, count: 32))
        let message = Pairing.presenceMessage(pairID: id, nonce: "abc")
        XCTAssertEqual(String(decoding: message, as: UTF8.self), "samesofa-presence-v1\n\(id)\nabc")
        let sig = try! key.signature(for: message)
        XCTAssertTrue(key.publicKey.isValidSignature(sig, for: message))
        XCTAssertFalse(key.publicKey.isValidSignature(sig, for: Pairing.presenceMessage(pairID: id, nonce: "abd")))
    }

    func testKeysAndNames() {
        let raw = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        XCTAssertEqual(Pairing.decodeKey(raw.base64EncodedString()), raw)
        XCTAssertNil(Pairing.decodeKey("AAAA"))
        XCTAssertNil(Pairing.decodeKey(Data(count: 33).base64EncodedString()))
        XCTAssertNil(Pairing.decodeKey("not base64!"))
        XCTAssertEqual(Pairing.cleanName("  Sam \n "), "Sam")
        XCTAssertEqual(Pairing.cleanName("A\u{0}B"), "A B")
        XCTAssertEqual(Pairing.cleanName(""), "Your partner")
        XCTAssertEqual(Pairing.cleanName(String(repeating: "x", count: 100)).count, Pairing.maxNameLength)
    }

    func testPairMessagesRoundTripAndOldAppsSkipThem() {
        let card = PairCard(publicKey: Data(repeating: 7, count: 32).base64EncodedString(), name: "Sam")
        let messages: [ControlMessage] = [.pair(.available), .pair(.known(tag: "ff")), .pair(.offer(card)), .pair(.accept(card)), .pair(.decline)]
        for message in messages { XCTAssertEqual(ControlMessage.decode(message.encoded()), message) }
        XCTAssertNotNil(card.key)
        // What a 1.3 copy does with it: nothing it knows, so it is dropped (ControlChannel ignores what it can't decode).
        let encoded = String(decoding: ControlMessage.pair(.available).encoded(), as: UTF8.self)
        XCTAssertTrue(encoded.hasPrefix(#"{"pair""#), encoded)
    }

    func testPresenceNotes() {
        let notes: [PresenceNote] = [.state(idle: true, autoJoin: false), .invite(id: "i", manual: true), .cancel(id: "i"),
                                     .room(id: "i", code: "ABCDEF"), .callMe, .unpaired]
        for note in notes {
            // Through JSON, as the server relays it.
            let data = try! JSONSerialization.data(withJSONObject: note.object)
            let back = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            XCTAssertEqual(PresenceNote(back), note)
        }
        XCTAssertNil(PresenceNote(["kind": "room", "id": "i", "code": "nope"]))
        XCTAssertNil(PresenceNote(["kind": "whatever"]))
        XCTAssertNil(PresenceNote(["kind": "state", "idle": "yes"]))
    }
}
