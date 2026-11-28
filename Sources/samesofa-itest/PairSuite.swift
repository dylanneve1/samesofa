// Two Macs that remember each other (1.4): two complete copies in one process, through a real
// signalling server over loopback, synthetic camera and microphone, pairing keys in folders.
//
//   samesofa-itest --server ws://127.0.0.1:8787 --pair-test
//       pair in a call; both online; nothing starts by itself until one of them relaunches; a relaunch
//       starts a call by itself after the countdown (camera and microphone as last left); leaving does
//       not start another; Call; a relaunch of one of them joins again; Cancel on the other side stops
//       it on both; a third copy cannot see them, get their room code or join their room; forged and
//       unsigned presence is refused; unpairing forgets on both Macs.

import Combine
import CryptoKit
import Foundation
import SameSofaCore
import SameSofaKit

/// One "Mac": a pairing store that survives relaunches, the controller of the current launch, its call.
final class PairDevice {
    let name: String
    let store: FolderPairingStore
    let suite: PairSuite
    private(set) var controller: PairingController!
    private(set) var party: Party?
    private var watch: AnyCancellable?
    /// How many calls the pairing started on this Mac (opened or joined).
    private(set) var startedCalls = 0
    var countdownSeconds = 2.0

    init(name: String, folder: URL, suite: PairSuite) {
        self.name = name
        self.suite = suite
        store = FolderPairingStore(folder: folder)
        launch()
    }

    /// Quits (goes offline) and opens again: a new launch, a new presence session.
    func launch() {
        controller?.stop()
        if party != nil { leave() }
        let c = PairingController(store: store, defaultName: name)
        c.countdownSeconds = countdownSeconds
        c.log = { [name, suite] in suite.log("  [\(name)] \($0)") }
        c.isIdle = { [weak self] in self?.party == nil }
        c.openRoom = { [weak self] in
            guard let self else { return }
            self.startedCalls += 1
            let party = self.makeParty(.host)
            party.openRoom()
        }
        c.joinRoom = { [weak self] code in
            guard let self else { return }
            self.startedCalls += 1
            let party = self.makeParty(.guest)
            party.join(code: code)
        }
        c.abandonRoom = { [weak self] in self?.leave() }
        controller = c
        c.setServer(suite.server)
    }

    @discardableResult
    func makeParty(_ role: PeerRole, applyLastChoice: Bool = true) -> Party {
        let party = Party(role: role, settings: suite.settings(name, hue: role == .host ? 0.62 : 0.05))
        party.filmCache = FilmCache(root: suite.work.appendingPathComponent("cache-\(name)", isDirectory: true), capacity: 1 << 28)
        if applyLastChoice {
            party.cameraOn = controller.lastCameraOn
            party.micOn = controller.lastMicOn
        }
        self.party = party
        controller.attach(party: party)
        let c = controller!
        watch = party.$phase.sink { phase in
            if case .waitingForPartner(let code) = phase { DispatchQueue.main.async { c.roomOpened(code: code) } }
        }
        DispatchQueue.main.async { c.idleChanged() }
        return party
    }

    func leave() {
        party?.leave()
        party = nil
        watch = nil
        controller?.attach(party: nil)
        controller?.idleChanged()
    }

    var together: Bool { party?.phase == .together }
}

/// A bare connection to the room server, to say what a forger would say.
final class RawSocket {
    private let task: URLSessionWebSocketTask
    private var inbox: [[String: Any]] = []

    init(_ url: URL) {
        task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        receive()
    }

    private func receive() {
        task.receive { [weak self] result in
            guard case .success(.string(let text)) = result,
                  let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
            DispatchQueue.main.async {
                self?.inbox.append(object)
                self?.receive()
            }
        }
    }

    func send(_ object: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: object)
        task.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    func next(_ suite: PairSuite, timeout: Double = 5) -> [String: Any]? {
        guard suite.wait(timeout, { !inbox.isEmpty }) else { return nil }
        return inbox.removeFirst()
    }

    func close() { task.cancel(with: .goingAway, reason: nil) }
}

final class PairSuite {
    /// Screenshots: two pairing folders that remember each other (for `SameSofa --pair-store <folder>`).
    static func makePair(_ folderA: URL, _ folderB: URL, names: (String, String)) -> Never {
        let a = FolderPairingStore(folder: folderA), b = FolderPairingStore(folder: folderB)
        let keyA = Curve25519.Signing.PrivateKey(), keyB = Curve25519.Signing.PrivateKey()
        try! a.saveKey(keyA)
        try! b.saveKey(keyB)
        a.savePartner(PairedPartner(key: keyB.publicKey.rawRepresentation, name: names.1))
        b.savePartner(PairedPartner(key: keyA.publicKey.rawRepresentation, name: names.0))
        a.setValue(names.0, for: "name")
        b.setValue(names.1, for: "name")
        print("paired \(folderA.path) and \(folderB.path)")
        exit(0)
    }

    let server: URL
    let start = Date()
    var results: [(String, Bool, String)] = []
    var failed = false
    let work: URL

    init(server: URL) {
        self.server = server
        work = FileManager.default.temporaryDirectory.appendingPathComponent("samesofa-pair-suite-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    func log(_ s: String) { print(String(format: "[%7.2f] ", Date().timeIntervalSince(start)) + s) }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        results.append((name, ok, detail))
        log("\(ok ? "PASS" : "FAIL") \(name) \(detail)")
        if !ok { failed = true }
    }

    @discardableResult
    func wait(_ timeout: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    func spin(_ seconds: Double) { wait(seconds) { false } }

    func finish() -> Never {
        try? FileManager.default.removeItem(at: work)
        let passed = results.filter { $0.1 }.count
        log("SUMMARY \(passed)/\(results.count) checks passed")
        exit(failed ? 1 : 0)
    }

    func settings(_ label: String, hue: Double) -> PartySettings {
        PartySettings(serverURL: server, ice: IceSettings(stunURLs: []), audioMode: .synthetic, camera: .synthetic(label: label, hue: hue))
    }

    func bothOnline(_ a: PairDevice, _ b: PairDevice) -> Bool {
        a.controller.presence == .online && b.controller.presence == .online && a.controller.partnerOnline && b.controller.partnerOnline
    }

    /// Waits for a call started by the pairing; returns (seconds from the countdown appearing to both together, leader).
    func autoCall(_ a: PairDevice, _ b: PairDevice, label: String, countdownWithin: Double = 8) -> (Double, PairDevice)? {
        guard wait(countdownWithin, { a.controller.countdown != nil && b.controller.countdown != nil }) else {
            check("\(label): countdown on both", false, "a=\(String(describing: a.controller.countdown)) b=\(String(describing: b.controller.countdown)) online=\(bothOnline(a, b)) idle=\(a.controller.partnerIdle)/\(b.controller.partnerIdle)")
            return nil
        }
        let shown = Date()
        let leaders = [a, b].filter { $0.controller.countdown?.leader == true }
        check("\(label): countdown on both, one leader", leaders.count == 1 && a.controller.countdown?.id == b.controller.countdown?.id,
              "leader \(leaders.map(\.name))")
        guard let leader = leaders.first else { return nil }
        let expectedLeader = a.controller.isLeader ? a : b
        check("\(label): the leader is the lower key", leader === expectedLeader)
        guard wait(a.countdownSeconds + 25, { a.together && b.together }) else {
            check("\(label): together", false, "a=\(String(describing: a.party?.phase)) b=\(String(describing: b.party?.phase))")
            return nil
        }
        let took = Date().timeIntervalSince(shown)
        check("\(label): together after the countdown", took >= a.countdownSeconds - 0.3,
              String(format: "%.1f s after the countdown appeared (countdown %.0f s); host %@", took, a.countdownSeconds, leader.party?.role == .host ? leader.name : "?"))
        return (took, leader)
    }

    func noCallStarts(_ a: PairDevice, _ b: PairDevice, for seconds: Double) -> Bool {
        let before = (a.startedCalls, b.startedCalls)
        let quiet = !wait(seconds) { a.controller.countdown != nil || b.controller.countdown != nil || a.party != nil || b.party != nil }
        return quiet && before == (a.startedCalls, b.startedCalls)
    }

    func run() -> Never {
        let a = PairDevice(name: "Alex", folder: work.appendingPathComponent("alex"), suite: self)
        let b = PairDevice(name: "Sam", folder: work.appendingPathComponent("sam"), suite: self)
        check("not paired at first", a.controller.partner == nil && b.controller.partner == nil && a.controller.presence == .off)

        // 1. A room made the usual way, then "Remember each other".
        let host = a.makeParty(.host, applyLastChoice: false)
        host.openRoom()
        var code = ""
        guard wait(10, { if case .waitingForPartner(let c) = host.phase { code = c; return true }; return false }) else {
            check("room opens", false, "\(host.phase)"); finish()
        }
        b.makeParty(.guest, applyLastChoice: false).join(code: code)
        guard wait(20, { a.together && b.together }) else { check("both connected", false); finish() }
        check("in a call, both can offer to pair", wait(5) { a.controller.canOfferPairing && b.controller.canOfferPairing })
        // Alex leaves the camera off and Sam the microphone: calls started by themselves start like that.
        a.party?.cameraOn = false
        b.party?.micOn = false
        a.controller.offerPairing()
        check("Sam is asked, with Alex's name", wait(5) { b.controller.offerFromPartner?.name == "Alex" })
        b.controller.acceptPairing()
        check("both remember each other", wait(5) { a.controller.partner?.name == "Sam" && b.controller.partner?.name == "Alex" })
        check("same pair ID on both, keys crossed",
              a.controller.pairID != nil && a.controller.pairID == b.controller.pairID
                && a.controller.partner?.key == b.controller.ownKey && b.controller.partner?.key == a.controller.ownKey)
        check("keys kept in the folder store, not the Keychain",
              FileManager.default.fileExists(atPath: a.store.folder.appendingPathComponent("key.raw").path)
                && ((try? FileManager.default.attributesOfItem(atPath: a.store.folder.appendingPathComponent("key.raw").path))?[.posixPermissions] as? Int) == 0o600)
        check("the button goes away once paired", !a.controller.canOfferPairing && !b.controller.canOfferPairing && a.controller.inCallWithPartner)
        check("both online for each other, busy", wait(10) { bothOnline(a, b) && !a.controller.partnerIdle && !b.controller.partnerIdle })

        // 2. Leaving: back on the first screen, nothing starts by itself (they were just together).
        a.leave(); b.leave()
        check("after leaving, each sees the other free", wait(5) { a.controller.partnerIdle && b.controller.partnerIdle })
        check("no call starts by itself after the pairing call", noCallStarts(a, b, for: 4))
        check("camera and microphone choices kept", a.controller.lastCameraOn == false && a.controller.lastMicOn && b.controller.lastCameraOn && b.controller.lastMicOn == false)

        // 3. Both quit and open SameSofa again: a call starts by itself, after the default countdown.
        a.countdownSeconds = 5; b.countdownSeconds = 5
        a.launch()
        spin(1)
        b.launch()
        check("presence after relaunch", wait(10) { bothOnline(a, b) })
        if autoCall(a, b, label: "relaunch") != nil {
            check("camera and microphone as last left", a.party?.cameraOn == false && a.party?.micOn == true && b.party?.cameraOn == true && b.party?.micOn == false,
                  "Alex camera \(a.party?.cameraOn ?? true), Sam mic \(b.party?.micOn ?? true)")
            check("each recognises the other in the call", wait(5) { a.controller.inCallWithPartner && b.controller.inCallWithPartner && !a.controller.canOfferPairing })
        }
        a.countdownSeconds = 2; b.countdownSeconds = 2
        a.controller.countdownSeconds = 2; b.controller.countdownSeconds = 2

        // 4. Leaving does not start another call.
        b.leave(); a.leave()
        check("after leaving, both free again", wait(5) { a.controller.partnerIdle && b.controller.partnerIdle })
        check("no call starts by itself after leaving", noCallStarts(a, b, for: 5))

        // 5. Call: the follower presses it (the leader opens the room).
        let follower = a.controller.isLeader ? b : a
        check("Call is offered", follower.controller.canCall)
        follower.controller.call()
        _ = autoCall(a, b, label: "call button")
        a.leave(); b.leave()
        check("both free after the second call", wait(5) { a.controller.partnerIdle && b.controller.partnerIdle })

        // 6. One of them reopens SameSofa: they are together again.
        b.launch()
        check("presence after Sam relaunches", wait(10) { bothOnline(a, b) })
        guard autoCall(a, b, label: "rejoin") != nil, let roomCode = (a.party?.role == .host ? a.party : b.party)?.code else { finish() }

        // 7. A third Mac, not paired with them.
        let c = PairDevice(name: "Mallory", folder: work.appendingPathComponent("mallory"), suite: self)
        // Paired with a key of its own making, then with Alex's real public key (which it has somehow learnt).
        let malloryKey = Curve25519.Signing.PrivateKey()
        try? c.store.saveKey(malloryKey)
        c.store.savePartner(PairedPartner(key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation, name: "Nobody"))
        c.launch()
        check("a stranger is online alone", wait(10) { c.controller.presence == .online } && !c.controller.partnerOnline)
        c.store.savePartner(PairedPartner(key: a.controller.ownKey!, name: "Alex"))
        c.launch()
        check("a stranger with Alex's public key is online alone, in a pair of its own",
              wait(10) { c.controller.presence == .online } && !c.controller.partnerOnline && c.controller.pairID != a.controller.pairID)
        spin(1)
        check("Alex and Sam saw nothing of it", a.controller.partnerOnline && b.controller.partnerOnline && a.controller.countdown == nil && b.controller.countdown == nil
              && a.together && b.together)
        // Even knowing the room code, the stranger can't get in.
        let intruder = c.makeParty(.guest, applyLastChoice: false)
        intruder.join(code: roomCode)
        var refusal = ""
        check("the stranger can't join their room", wait(10) { if case .ended(let m) = intruder.phase { refusal = m; return true }; return false }
              && refusal.contains("already in that room") && a.together && b.together, refusal)
        c.leave()

        // 8. Forged and unsigned presence.
        let pairID = a.controller.pairID!
        let raw = RawSocket(server)
        raw.send(["type": "presence-online", "key": b.controller.ownKey!.base64EncodedString(), "partner": a.controller.ownKey!.base64EncodedString(),
                  "pairId": pairID, "sig": Data(count: 64).base64EncodedString()])
        check("unsigned presence (no challenge) refused", (raw.next(self)?["error"] as? String) == "no-challenge")
        raw.send(["type": "presence-hello"])
        let nonce = raw.next(self)?["nonce"] as? String ?? ""
        let forged = try! malloryKey.signature(for: Pairing.presenceMessage(pairID: pairID, nonce: nonce))
        raw.send(["type": "presence-online", "key": b.controller.ownKey!.base64EncodedString(), "partner": a.controller.ownKey!.base64EncodedString(),
                  "pairId": pairID, "session": "forged", "sig": forged.base64EncodedString()])
        check("presence as Sam signed with another key refused", (raw.next(self)?["error"] as? String) == "bad-signature")
        raw.send(["type": "presence-relay", "data": ["kind": "room", "id": "x", "code": "ABCDEF"]])
        check("a note to the pair without being online refused", (raw.next(self)?["error"] as? String) == "not-online")
        spin(1)
        check("Alex still sees the real Sam, nothing else", a.controller.partnerOnline && a.together && b.together && a.controller.countdown == nil)
        raw.close()
        c.controller.stop()

        // 9. Cancel: Alex reopens, Sam cancels the countdown; nothing starts on either side.
        a.leave(); b.leave()
        _ = wait(5) { a.controller.partnerIdle && b.controller.partnerIdle }
        a.launch()
        if wait(10, { a.controller.countdown != nil && b.controller.countdown != nil }) {
            b.controller.cancel()
            check("Cancel stops the countdown on both", wait(3) { a.controller.countdown == nil && b.controller.countdown == nil })
            check("nothing starts after Cancel", noCallStarts(a, b, for: 5), "notice: \(a.controller.notice ?? "-")")
            check("the other side is told", a.controller.notice?.contains("Sam said not now") == true)
        } else {
            check("countdown after Alex relaunches", false)
        }

        // 10. Unpairing forgets on both Macs and goes offline.
        a.controller.unpair()
        check("unpair forgets on both", wait(5) { a.controller.partner == nil && b.controller.partner == nil })
        check("keys deleted on both", a.store.loadKey() == nil && b.store.loadKey() == nil && a.store.loadPartner() == nil && b.store.loadPartner() == nil)
        check("both offline", a.controller.presence == .off && b.controller.presence == .off, "notice on Sam: \(b.controller.notice ?? "-")")
        finish()
    }
}
