import Combine
import CryptoKit
import Foundation
import SameSofaCore
import Security

/// Two Macs that remember each other (1.4): pairing during a call, being
/// "online" for each other while the app is open, and starting a call by
/// themselves when both are. Knows nothing about windows: the app (and the
/// integration test) say whether a call can start now (`isIdle`) and how to
/// open and join a room (`openRoom`, `joinRoom`). Main thread only.
///
/// Starting a call by themselves: when the partner comes online (a new launch
/// of theirs, or of this copy), both are free, and both have "join
/// automatically" on, the one with the lower public key (the leader) sends an
/// invite. Both show a countdown with Cancel; when it runs out the leader opens
/// a room and passes its code to the partner through the server's presence
/// relay, and the partner joins. This happens once per pair of launches: after
/// a call the two stay where they are until one of them presses Call or
/// reopens SameSofa.
public final class PairingController: ObservableObject {
    public enum PresenceState: Equatable {
        case off
        case connecting
        case online
        case refused(String)
    }

    public struct Countdown: Equatable {
        public var id: String
        /// When the call starts.
        public var deadline: Date
        /// This side opens the room.
        public var leader: Bool
        /// One of the two pressed Call (rather than opening SameSofa).
        public var manual: Bool
    }

    // Pairing.
    @Published public private(set) var partner: PairedPartner?
    /// In a call: the partner's copy can remember this one, and does not yet.
    @Published public private(set) var canOfferPairing = false
    /// In a call: the person in the call is the partner this copy remembers.
    @Published public private(set) var inCallWithPartner = false
    /// In a call: the partner asked to remember each other.
    @Published public private(set) var offerFromPartner: PairCard?
    /// In a call: this side asked and is waiting for an answer.
    @Published public private(set) var offerSent = false

    // Presence and starting a call.
    @Published public private(set) var presence: PresenceState = .off
    @Published public private(set) var partnerOnline = false
    /// What the partner said last: free for a call (on the first screen).
    @Published public private(set) var partnerIdle = false
    @Published public private(set) var countdown: Countdown?
    /// A short note for the first screen ("Sam said not now."), nil: nothing.
    @Published public var notice: String?

    @Published public var autoJoin: Bool {
        didSet { store.setValue(autoJoin, for: "autoJoin"); sendState(); evaluate() }
    }
    /// What this person is called on the partner's Mac.
    @Published public var ownName: String {
        didSet { store.setValue(ownName, for: "name") }
    }
    /// The camera and microphone as they were last left in a call; a call started by itself starts like that.
    public var lastCameraOn: Bool { store.value("cameraOn") as? Bool ?? true }
    public var lastMicOn: Bool { store.value("micOn") as? Bool ?? true }

    /// Seconds of countdown before a call starts by itself.
    public var countdownSeconds: Double = 5
    public let store: PairingStore
    /// New at every launch: lets the partner tell a launch from a dropped connection coming back.
    public let session = PairingController.randomID()

    // Hooks.
    /// Can a call start now (on the first screen, nothing else going on)?
    public var isIdle: () -> Bool = { true }
    /// Leader: open a room (no film); then report its code with `roomOpened(code:)`.
    public var openRoom: () -> Void = {}
    /// Follower: join this room.
    public var joinRoom: (String) -> Void = { _ in }
    /// Leader: the partner cancelled after the room was opened; leave it.
    public var abandonRoom: () -> Void = {}
    /// Never given codes, keys or names.
    public var log: (String) -> Void = { Log.debug($0) }

    public private(set) var client: PresenceClient?
    private var serverURL: URL?
    private var party: Party?
    private var partyWatch: Set<AnyCancellable> = []
    /// The party's `partnerCanPair` (its publisher fires before the property changes).
    private var partnerCanPair = false
    /// The key offered or accepted in the current call, until the pairing is complete.
    private var pendingKey: Curve25519.Signing.PrivateKey?
    private var partnerSession: String?
    private var partnerAutoJoin = false
    /// A call is still due for this launch of the partner.
    private var armed = false
    /// Just paired in a call: the partner's launch seen next is the one already in that call.
    private var justPaired = false
    /// Partner launches a call already started (or was cancelled) for.
    private var usedSessions: Set<String> = []
    private var countdownWork: DispatchWorkItem?
    /// Leader: the invite a room is being opened for.
    public private(set) var openingFor: String?

    public init(store: PairingStore, defaultName: String) {
        self.store = store
        partner = store.loadPartner()
        autoJoin = store.value("autoJoin") as? Bool ?? true
        ownName = (store.value("name") as? String).map(Pairing.cleanName) ?? Pairing.cleanName(defaultName)
        if partner != nil, store.loadKey() == nil {
            // The key went missing (Keychain reset): the pairing cannot be used.
            store.savePartner(nil)
            partner = nil
        }
    }

    static func randomID() -> String {
        var bytes = [UInt8](repeating: 0, count: 12)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }

    public var ownKey: Data? { store.loadKey()?.publicKey.rawRepresentation }
    public var pairID: String? {
        guard let partner, let own = ownKey else { return nil }
        return Pairing.pairID(own, partner.key)
    }
    public var isLeader: Bool {
        guard let partner, let own = ownKey else { return false }
        return Pairing.isLeader(own: own, partner: partner.key)
    }

    // MARK: Presence

    /// The room server to be online at (nil: none configured).
    public func setServer(_ url: URL?) {
        guard url != serverURL else { return }
        serverURL = url
        restartPresence()
    }

    private func restartPresence() {
        client?.stop()
        client = nil
        presenceLost()
        guard let serverURL, let partner, let key = store.loadKey() else { presence = .off; return }
        let client = PresenceClient(serverURL: serverURL, key: key, partnerKey: partner.key, session: session)
        client.onEvent = { [weak self, weak client] event in
            guard let self, let client, client === self.client else { return }
            self.handle(event)
        }
        self.client = client
        presence = .connecting
        log("presence: connecting")
        client.start()
    }

    /// Goes offline for good (the app is quitting).
    public func stop() {
        client?.stop()
        client = nil
        presence = .off
        presenceLost()
    }

    private func presenceLost() {
        partnerOnline = false
        partnerIdle = false
        partnerSession = nil
        if countdown != nil { endCountdown() }
    }

    private func handle(_ event: PresenceClient.Event) {
        switch event {
        case .online(let session):
            presence = .online
            log("presence: online, partner \(session == nil ? "offline" : "online")")
            sendState()
            if let session { partnerCame(session) }
        case .partnerOnline(let session):
            log("presence: partner online")
            partnerCame(session)
            sendState()
        case .partnerOffline:
            log("presence: partner offline")
            presenceLost()
        case .note(let object):
            guard let note = PresenceNote(object.mapValues { $0.base }) else { return }
            handle(note)
        case .refused(let error):
            log("presence: refused (\(error))")
            presence = .refused(error)
        case .offline:
            presence = .connecting
            presenceLost()
        }
    }

    private func partnerCame(_ session: String) {
        partnerOnline = true
        partnerSession = session
        if justPaired {
            justPaired = false
            usedSessions.insert(session)
        }
        armed = !usedSessions.contains(session)
    }

    /// Tells the partner whether this side is free for a call. Call it whenever `isIdle` may have changed.
    public func idleChanged() {
        sendState()
        if !isIdle(), countdown != nil {
            // Busy now (a call started some other way): the countdown is off.
            cancel()
        }
        evaluate()
    }

    private func sendState() {
        client?.send(note: .state(idle: isIdle(), autoJoin: autoJoin))
    }

    private func handle(_ note: PresenceNote) {
        log("presence: note \(String(describing: note).prefix(while: { $0 != "(" }))")
        switch note {
        case .state(let idle, let auto):
            partnerIdle = idle
            partnerAutoJoin = auto
            evaluate()
        case .invite(let id, let manual):
            // From the leader: a call starts in a moment.
            guard isIdle(), manual || autoJoin, countdown == nil else {
                client?.send(note: .cancel(id: id))
                return
            }
            consumeArm()
            startCountdown(Countdown(id: id, deadline: Date().addingTimeInterval(countdownSeconds), leader: false, manual: manual))
        case .cancel(let id):
            if countdown?.id == id {
                endCountdown()
                notice = "\(partner?.name ?? "Your partner") said not now."
            }
            if openingFor == id {
                openingFor = nil
                abandonRoom()
            }
        case .room(let id, let code):
            guard countdown?.id == id, isIdle() else { return }
            endCountdown()
            log("presence: joining the partner's room")
            joinRoom(code)
        case .callMe:
            if isLeader, isIdle(), countdown == nil { invite(manual: true) } else if !isIdle() { notice = nil }
        case .unpaired:
            let name = partner?.name ?? "Your partner"
            forget()
            notice = "\(name) unpaired this Mac."
        }
    }

    /// Leader: should a call start by itself now?
    private func evaluate() {
        guard isLeader, armed, partnerOnline, partnerIdle, partnerAutoJoin, autoJoin, isIdle(), countdown == nil, openingFor == nil else { return }
        invite(manual: false)
    }

    private func consumeArm() {
        armed = false
        if let partnerSession { usedSessions.insert(partnerSession) }
    }

    private func invite(manual: Bool) {
        consumeArm()
        let id = Self.randomID()
        client?.send(note: .invite(id: id, manual: manual))
        startCountdown(Countdown(id: id, deadline: Date().addingTimeInterval(countdownSeconds), leader: true, manual: manual))
    }

    private func startCountdown(_ countdown: Countdown) {
        log("presence: countdown \(countdown.leader ? "(leader)" : "") \(countdownSeconds) s")
        notice = nil
        self.countdown = countdown
        countdownWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.countdownEnded(countdown.id) }
        countdownWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + countdownSeconds, execute: work)
    }

    private func countdownEnded(_ id: String) {
        guard let countdown, countdown.id == id else { return }
        if countdown.leader {
            guard isIdle(), partnerOnline else { cancel(); return }
            endCountdown()
            openingFor = id
            log("presence: opening a room")
            openRoom()
        } else {
            // Waiting for the room's code; give up if it doesn't come.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.countdown?.id == id else { return }
                self.endCountdown()
            }
            countdownWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
        }
    }

    private func endCountdown() {
        countdownWork?.cancel()
        countdownWork = nil
        countdown = nil
    }

    /// Leader: the room opened for the invite has this code.
    public func roomOpened(code: String) {
        guard let id = openingFor else { return }
        openingFor = nil
        client?.send(note: .room(id: id, code: code))
    }

    /// Cancel: the countdown stops on both Macs.
    public func cancel() {
        guard let countdown else { return }
        client?.send(note: .cancel(id: countdown.id))
        endCountdown()
    }

    /// "Call <name>": start a call with the partner now (with the countdown on both sides).
    public var canCall: Bool { partner != nil && partnerOnline && partnerIdle && isIdle() && countdown == nil && openingFor == nil }

    public func call() {
        guard canCall else { return }
        if isLeader { invite(manual: true) } else { client?.send(note: .callMe) }
    }

    // MARK: Pairing in a call

    /// Follows the party of the call in progress (nil: none).
    public func attach(party: Party?) {
        guard party !== self.party else { return }
        self.party = party
        partyWatch = []
        offerFromPartner = nil
        offerSent = false
        pendingKey = nil
        canOfferPairing = false
        inCallWithPartner = false
        partnerCanPair = false
        guard let party else { return }
        party.$partnerCanPair.removeDuplicates().sink { [weak self] can in
            guard let self, can else { return }
            self.partnerCanPair = true
            // Say "we already know each other" to the partner, if we do (they check the tag against their own pair).
            if let pairID = self.pairID { party.sendPair(.known(tag: Self.tag(pairID))) }
            self.refreshCanOffer()
        }.store(in: &partyWatch)
        party.pairMessages.sink { [weak self] message in self?.handle(message) }.store(in: &partyWatch)
        party.$cameraOn.dropFirst().removeDuplicates().sink { [weak self] on in self?.store.setValue(on, for: "cameraOn") }.store(in: &partyWatch)
        party.$micOn.dropFirst().removeDuplicates().sink { [weak self] on in self?.store.setValue(on, for: "micOn") }.store(in: &partyWatch)
    }

    /// What tells the partner "we are already paired", without saying anything to anyone else.
    static func tag(_ pairID: String) -> String {
        SHA256.hash(data: Data("samesofa-pair-tag\n\(pairID)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func refreshCanOffer() {
        canOfferPairing = party != nil && partnerCanPair && !inCallWithPartner
    }

    private func card(_ key: Curve25519.Signing.PrivateKey) -> PairCard {
        PairCard(publicKey: key.publicKey.rawRepresentation.base64EncodedString(), name: ownName)
    }

    /// "Remember each other": asks the partner in the call.
    public func offerPairing() {
        guard let party, canOfferPairing, !offerSent else { return }
        let key = pendingKey ?? Curve25519.Signing.PrivateKey()
        pendingKey = key
        offerSent = true
        log("pairing: offered")
        party.sendPair(.offer(card(key)))
    }

    /// Yes to the partner's offer.
    public func acceptPairing() {
        guard let party, let offer = offerFromPartner else { return }
        let key = pendingKey ?? Curve25519.Signing.PrivateKey()
        pendingKey = key
        party.sendPair(.accept(card(key)))
        complete(with: offer)
    }

    public func declinePairing() {
        guard offerFromPartner != nil else { return }
        offerFromPartner = nil
        party?.sendPair(.decline)
    }

    private func handle(_ message: PairMessage) {
        switch message {
        case .available: break
        case .known(let tag):
            if let pairID, tag == Self.tag(pairID) {
                inCallWithPartner = true
                refreshCanOffer()
                // Together already (a room made the usual way): nothing more starts by itself for this launch.
                if partnerOnline { consumeArm() }
            }
        case .offer(let card):
            guard card.key != nil else { return }
            if offerSent {
                // Both pressed it at once: that is a yes from both.
                if let key = pendingKey { party?.sendPair(.accept(self.card(key))) }
                complete(with: card)
            } else {
                offerFromPartner = card
            }
        case .accept(let card):
            guard offerSent else { return }
            complete(with: card)
        case .decline:
            if offerSent { notice = "Not this time." }
            offerSent = false
            pendingKey = nil
        }
    }

    private func complete(with card: PairCard) {
        guard let key = pendingKey, let partnerKey = card.key, partnerKey != key.publicKey.rawRepresentation else { return }
        do { try store.saveKey(key) } catch {
            log("pairing: could not keep the key (\(error))")
            notice = "This Mac couldn't keep the pairing (Keychain). Try again."
            return
        }
        let partner = PairedPartner(key: partnerKey, name: Pairing.cleanName(card.name))
        store.savePartner(partner)
        self.partner = partner
        pendingKey = nil
        offerSent = false
        offerFromPartner = nil
        inCallWithPartner = true
        refreshCanOffer()
        // This launch and the partner's are together already: nothing starts by itself until one of them reopens.
        armed = false
        justPaired = true
        log("pairing: paired")
        restartPresence()
    }

    // MARK: Forgetting

    /// Unpair: forgets the partner and this Mac's key, tells the partner, and goes offline.
    public func unpair() {
        client?.send(note: .unpaired)
        forget()
    }

    private func forget() {
        client?.stop()
        client = nil
        presence = .off
        presenceLost()
        store.deleteKey()
        store.savePartner(nil)
        partner = nil
        inCallWithPartner = false
        refreshCanOffer()
        log("pairing: forgotten")
    }
}
