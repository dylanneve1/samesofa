import CryptoKit
import Foundation
import SameSofaCore

/// Keeps a paired Mac "online" at the room server while the app is open, and
/// carries small notes to and from the partner (server/presence.js). Comes
/// back by itself when the connection drops. Main thread only; all events
/// arrive on the main queue.
public final class PresenceClient: NSObject, URLSessionWebSocketDelegate {
    public enum Event: Equatable {
        /// The server accepted this copy; the partner is (not) online too.
        case online(partnerSession: String?)
        case partnerOnline(session: String)
        case partnerOffline
        case note([String: AnyHashable])
        /// The server said no (bad-signature, server-full, ...).
        case refused(String)
        /// The connection is gone; it is tried again shortly.
        case offline
    }

    public var onEvent: ((Event) -> Void)?
    public let serverURL: URL
    public let pairID: String
    /// Random, new at every launch: lets the partner tell a launch from a reconnect.
    public let session: String
    private let key: Curve25519.Signing.PrivateKey
    private let partnerKey: Data
    private var session_: URLSession!
    private var task: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var retryWork: DispatchWorkItem?
    private var retries = 0
    private var stopped = true
    public private(set) var isOnline = false

    public init(serverURL: URL, key: Curve25519.Signing.PrivateKey, partnerKey: Data, session: String) {
        self.serverURL = serverURL
        self.key = key
        self.partnerKey = partnerKey
        self.session = session
        pairID = Pairing.pairID(key.publicKey.rawRepresentation, partnerKey)
        super.init()
        session_ = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    }

    public func start() {
        guard stopped else { return }
        stopped = false
        connect()
    }

    /// Goes offline (the partner is told at once) and stays so.
    public func stop() {
        stopped = true
        retryWork?.cancel()
        retryWork = nil
        pingTimer?.invalidate()
        pingTimer = nil
        guard let task else { return }
        self.task = nil
        if isOnline { send(["type": "presence-offline"], on: task) }
        isOnline = false
        // A moment for what was just sent (an "unpaired" note, going offline) to leave.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { task.cancel(with: .goingAway, reason: nil) }
    }

    /// A note for the partner; dropped if either of the two is offline.
    public func send(note: PresenceNote) {
        guard isOnline else { return }
        send(["type": "presence-relay", "data": note.object])
    }

    private func connect() {
        guard !stopped, task == nil else { return }
        let task = session_.webSocketTask(with: serverURL)
        task.maximumMessageSize = 64 * 1024
        self.task = task
        task.resume()
        receive(on: task)
        pingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.send(["type": "ping"]) }
    }

    private func closeTask() {
        pingTimer?.invalidate()
        pingTimer = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    private func send(_ object: [String: Any]) {
        guard let task else { return }
        send(object, on: task)
    }

    private func send(_ object: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, task === self.task else { return }
                switch result {
                case .failure: self.dropped()
                case .success(let message):
                    if case .string(let text) = message { self.handle(text) }
                    self.receive(on: task)
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return }
        switch type {
        case "presence-challenge":
            guard let nonce = object["nonce"] as? String,
                  let sig = try? key.signature(for: Pairing.presenceMessage(pairID: pairID, nonce: nonce)) else { return }
            send(["type": "presence-online", "key": key.publicKey.rawRepresentation.base64EncodedString(),
                  "partner": partnerKey.base64EncodedString(), "pairId": pairID, "session": session,
                  "sig": sig.base64EncodedString()])
        case "presence-ok":
            isOnline = true
            retries = 0
            let partner = (object["partner"] as? [String: Any])?["session"] as? String
            onEvent?(.online(partnerSession: partner))
        case "partner-online":
            onEvent?(.partnerOnline(session: object["session"] as? String ?? ""))
        case "partner-offline":
            onEvent?(.partnerOffline)
        case "presence-relay":
            if let note = object["data"] as? [String: Any] { onEvent?(.note(note.compactMapValues { $0 as? AnyHashable })) }
        case "presence-replaced":
            // Another connection of this very copy took over (should not happen; be quiet).
            isOnline = false
            stopped = true
            closeTask()
            onEvent?(.offline)
        case "error":
            let error = object["error"] as? String ?? "unknown"
            // Relay errors (the partner went offline meanwhile, too many notes) are not about presence.
            if ["partner-offline", "rate-limited", "bad-relay", "not-online"].contains(error) { return }
            onEvent?(.refused(error))
        default: break
        }
    }

    private func dropped() {
        let wasOnline = isOnline
        isOnline = false
        closeTask()
        if wasOnline { onEvent?(.offline) }
        guard !stopped else { return }
        // 2, 4, 8, 16, 30, 30... seconds.
        retries += 1
        let delay = min(30, pow(2, Double(min(retries, 5))))
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard webSocketTask === task else { return }
        send(["type": "presence-hello"])
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        if webSocketTask === task { dropped() }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error != nil, task === self.task { dropped() }
    }
}
