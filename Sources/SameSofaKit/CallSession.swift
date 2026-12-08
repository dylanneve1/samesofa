import AVFoundation
import Foundation
import SameSofaCore
import SameSofaVideo
import os
import WebRTC

/// Network settings for the peer connection.
public struct IceSettings: Codable, Equatable, Sendable {
    public var stunURLs: [String]
    public var turnURL: String
    public var turnUsername: String
    public var turnCredential: String

    public static let defaultSTUN = ["stun:stun.l.google.com:19302", "stun:stun.cloudflare.com:3478"]

    public init(stunURLs: [String] = IceSettings.defaultSTUN, turnURL: String = "", turnUsername: String = "", turnCredential: String = "") {
        self.stunURLs = stunURLs
        self.turnURL = turnURL
        self.turnUsername = turnUsername
        self.turnCredential = turnCredential
    }

    var rtcServers: [RTCIceServer] {
        var servers: [RTCIceServer] = []
        let stun = stunURLs.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !stun.isEmpty { servers.append(RTCIceServer(urlStrings: stun)) }
        let turn = turnURL.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !turn.isEmpty {
            servers.append(RTCIceServer(urlStrings: turn, username: turnUsername, credential: turnCredential))
        }
        return servers
    }
}

/// Where the camera picture comes from.
public enum CameraSource: Sendable {
    case camera
    /// A generated picture, for tests and screenshots (no real camera).
    case synthetic(label: String, hue: Double)
    case none
}

public protocol CallSessionDelegate: AnyObject {
    func call(_ call: CallSession, wantsToSignal payload: [String: Any])
    func call(_ call: CallSession, connectionChanged connected: Bool)
    func call(_ call: CallSession, controlChannelOpened channel: RTCDataChannel)
    func call(_ call: CallSession, fileChannelOpened channel: RTCDataChannel)
    func call(_ call: CallSession, remoteVideoTrack track: RTCVideoTrack)
    /// "ice connected", "peer connected" and the like, as they happen (diagnostics, tests).
    func call(_ call: CallSession, logged state: String)
    /// The "chat" channel (1.6): GIFs, opened by the host once the guest said it can chat.
    func call(_ call: CallSession, chatChannelOpened channel: RTCDataChannel)
}

public extension CallSessionDelegate {
    func call(_ call: CallSession, logged state: String) {}
    func call(_ call: CallSession, chatChannelOpened channel: RTCDataChannel) {}
}

/// One WebRTC peer connection: camera + microphone both ways, a "control"
/// data channel for small JSON messages and one data channel per film for
/// its bytes ("file" for the first film of a connection, as before 1.3;
/// "film-<n>" for every later one, opened when the host changes film and
/// closed when that film is over, so nothing of one film can arrive in
/// another). The host makes the offer and creates the data channels.
public final class CallSession: NSObject, RTCPeerConnectionDelegate {
    public weak var delegate: CallSessionDelegate?
    public let role: PeerRole
    public let audio: AudioHub
    private let factory: RTCPeerConnectionFactory
    private var pc: RTCPeerConnection?
    public private(set) var localVideoTrack: RTCVideoTrack?
    private var localAudioTrack: RTCAudioTrack?
    private var videoSource: RTCVideoSource?
    private var cameraCapturer: RTCCameraVideoCapturer?
    private var syntheticCapturer: SyntheticCapturer?
    private var pendingCandidates: [RTCIceCandidate] = []
    private var hasRemoteDescription = false
    private let cameraSource: CameraSource
    public private(set) var cameraOn = true
    private let startsWithCamera: Bool
    private let effects: VideoEffectsEngine?
    /// The camera's frames go through this on their way to `videoSource` (the capturer holds its delegate weakly).
    private var pipe: EffectsPipe?
    /// The real camera in use (nil: off, synthetic or none), for the system's camera reactions and effects.
    public private(set) var cameraDevice: AVCaptureDevice?

    /// `cameraOn` false: the camera stays off until `startCamera()` (it can
    /// still be turned on later in this call: the source is kept).
    /// `effects`: what is done to the camera picture before it is sent (nil: nothing).
    public init(role: PeerRole, audio: AudioHub, ice: IceSettings, camera: CameraSource, cameraOn: Bool = true,
                effects: VideoEffectsEngine? = nil) {
        self.effects = effects
        self.role = role
        self.audio = audio
        self.cameraSource = camera
        self.startsWithCamera = cameraOn
        RTCInitializeSSL()
        factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                           decoderFactory: RTCDefaultVideoDecoderFactory(),
                                           audioDevice: audio)
        super.init()

        let config = RTCConfiguration()
        config.iceServers = ice.rtcServers
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        pc = factory.peerConnection(with: config, constraints: constraints, delegate: self)
        addLocalMedia()
        if role == .host { createDataChannels() }
    }

    // MARK: Local media

    private func addLocalMedia() {
        guard let pc else { return }
        // SameSofa cleans the microphone itself (AudioHub: echo cancellation
        // that also knows about the film, noise suppression, gain control);
        // WebRTC's own processing, which only knows the voice, stays off.
        let processing: [String: String] = [
            "googEchoCancellation": "false", "googAutoGainControl": "false", "googNoiseSuppression": "false", "googHighpassFilter": "false",
        ]
        let audioSource = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: processing, optionalConstraints: nil))
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "mic")
        pc.add(audioTrack, streamIds: ["samesofa"])
        localAudioTrack = audioTrack

        let source = factory.videoSource()
        videoSource = source
        let videoTrack = factory.videoTrack(with: source, trackId: "cam")
        localVideoTrack = videoTrack
        if let sender = pc.add(videoTrack, streamIds: ["samesofa"]) {
            // Keep the camera modest so the film transfer gets most of the uplink.
            let params = sender.parameters
            for encoding in params.encodings { encoding.maxBitrateBps = 700_000; encoding.maxFramerate = 30 }
            sender.parameters = params
        }
        if startsWithCamera {
            startCamera()
        } else {
            cameraOn = false
            videoTrack.isEnabled = false
        }
    }

    public func startCamera() {
        // Already running: turning it "on" again must not start a second capturer.
        guard let source = videoSource, cameraCapturer == nil, syntheticCapturer == nil else { return }
        let pipe = self.pipe ?? EffectsPipe(output: source, engine: effects)
        self.pipe = pipe
        switch cameraSource {
        case .none:
            break
        case .synthetic(let label, let hue):
            let capturer = SyntheticCapturer(delegate: pipe, label: label, hue: hue)
            capturer.start()
            syntheticCapturer = capturer
        case .camera:
            guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front }) ?? RTCCameraVideoCapturer.captureDevices().first else { return }
            guard let format = Self.cameraFormat(RTCCameraVideoCapturer.supportedFormats(for: device)) else { return }
            let fps = min(30, format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30)
            let capturer = RTCCameraVideoCapturer(delegate: pipe)
            capturer.startCapture(with: device, format: format, fps: Int(fps))
            cameraCapturer = capturer
            cameraDevice = device
        }
        cameraOn = true
        localVideoTrack?.isEnabled = true
    }

    /// Closest to 640x480 (cheap to encode, light on the uplink), preferring
    /// formats the system's video effects work with (Portrait, Studio Light,
    /// Background, Reactions), so that whatever is switched on in Control
    /// Center applies to this call too. Never wider than 1280.
    static func cameraFormat(_ formats: [AVCaptureDevice.Format]) -> AVCaptureDevice.Format? {
        func size(_ f: AVCaptureDevice.Format) -> CMVideoDimensions { CMVideoFormatDescriptionGetDimensions(f.formatDescription) }
        func distance(_ f: AVCaptureDevice.Format) -> Int { abs(Int(size(f).width) - 640) + abs(Int(size(f).height) - 480) }
        let modest = formats.filter { size($0).width <= 1280 }
        let pool = modest.isEmpty ? formats : modest
        let best = pool.map(SystemCameraEffects.effectsScore).max() ?? 0
        return pool.filter { SystemCameraEffects.effectsScore($0) == best }.min { distance($0) < distance($1) }
    }

    public func stopCamera() {
        cameraCapturer?.stopCapture()
        cameraCapturer = nil
        cameraDevice = nil
        syntheticCapturer?.stop()
        syntheticCapturer = nil
        cameraOn = false
        localVideoTrack?.isEnabled = false
    }

    public func setMicMuted(_ muted: Bool) {
        audio.micMuted = muted
        localAudioTrack?.isEnabled = !muted
    }

    // MARK: Data channels

    private func createDataChannels() {
        guard let pc else { return }
        let control = RTCDataChannelConfiguration()
        control.isOrdered = true
        if let channel = pc.dataChannel(forLabel: "control", configuration: control) {
            ChannelRelay.install(on: channel)
            pendingChannels.append(channel)
        }
        let file = RTCDataChannelConfiguration()
        file.isOrdered = true
        if let channel = pc.dataChannel(forLabel: "file", configuration: file) {
            ChannelRelay.install(on: channel)
            pendingChannels.append(channel)
        }
    }

    /// Host-created channels, handed to the delegate once it is set.
    private var pendingChannels: [RTCDataChannel] = []

    public func announceChannels() {
        for channel in pendingChannels { hand(channel) }
        pendingChannels.removeAll()
    }

    private func hand(_ channel: RTCDataChannel) {
        if channel.label == "control" { delegate?.call(self, controlChannelOpened: channel) }
        if FileInfo.isFilmChannel(channel.label) { delegate?.call(self, fileChannelOpened: channel) }
        if channel.label == Self.chatLabel { delegate?.call(self, chatChannelOpened: channel) }
    }

    /// The label of the chat's channel (1.6). Copies before 1.6 never see it: it is only opened for a partner that can chat.
    public static let chatLabel = "chat"

    /// Host: the chat's channel for GIFs (no renegotiation; the guest is handed it like a film channel).
    public func openChatChannel() -> RTCDataChannel? {
        guard let pc else { return nil }
        let config = RTCDataChannelConfiguration()
        config.isOrdered = true
        guard let channel = pc.dataChannel(forLabel: Self.chatLabel, configuration: config) else { return nil }
        ChannelRelay.install(on: channel)
        return channel
    }

    /// Host: a channel for another film on the same connection (nothing is
    /// renegotiated; the guest is handed it like the first one).
    public func openFilmChannel(label: String) -> RTCDataChannel? {
        guard let pc, FileInfo.isFilmChannel(label) else { return nil }
        let config = RTCDataChannelConfiguration()
        config.isOrdered = true
        guard let channel = pc.dataChannel(forLabel: label, configuration: config) else { return nil }
        ChannelRelay.install(on: channel)
        return channel
    }

    // MARK: Negotiation

    public func makeOffer() {
        guard let pc else { return }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        pc.offer(for: constraints) { [weak self] sdp, error in
            guard let self, let sdp, error == nil else { return }
            pc.setLocalDescription(sdp) { _ in }
            DispatchQueue.main.async {
                self.delegate?.call(self, wantsToSignal: ["sdp": sdp.sdp, "kind": "offer"])
            }
        }
    }

    public func handleSignal(_ payload: [String: Any]) {
        guard let pc else { return }
        if let sdpText = payload["sdp"] as? String, let kind = payload["kind"] as? String {
            let type: RTCSdpType = kind == "offer" ? .offer : .answer
            pc.setRemoteDescription(RTCSessionDescription(type: type, sdp: sdpText)) { [weak self] error in
                guard let self, error == nil else { return }
                DispatchQueue.main.async {
                    self.hasRemoteDescription = true
                    for c in self.pendingCandidates { pc.add(c) { _ in } }
                    self.pendingCandidates.removeAll()
                    if type == .offer { self.makeAnswer() }
                }
            }
        } else if let candidate = payload["candidate"] as? String {
            let c = RTCIceCandidate(sdp: candidate,
                                    sdpMLineIndex: Int32(payload["mline"] as? Int ?? 0),
                                    sdpMid: payload["mid"] as? String)
            if hasRemoteDescription { pc.add(c) { _ in } } else { pendingCandidates.append(c) }
        }
    }

    private func makeAnswer() {
        guard let pc else { return }
        pc.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [weak self] sdp, error in
            guard let self, let sdp, error == nil else { return }
            pc.setLocalDescription(sdp) { _ in }
            DispatchQueue.main.async {
                self.delegate?.call(self, wantsToSignal: ["sdp": sdp.sdp, "kind": "answer"])
            }
        }
    }

    public func close() {
        stopCamera()
        pc?.close()
        pc = nil
    }

    // MARK: RTCPeerConnectionDelegate (called on WebRTC's signalling thread)

    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    public func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    static let logger = Logger(subsystem: "app.samesofa", category: "connection")

    /// States and candidate types only: never addresses, codes or content.
    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let name: String
        switch newState {
        case .new: name = "new"
        case .checking: name = "checking"
        case .connected: name = "connected"
        case .completed: name = "completed"
        case .failed: name = "failed"
        case .disconnected: name = "disconnected"
        case .closed: name = "closed"
        case .count: name = "count"
        @unknown default: name = "unknown"
        }
        Self.logger.info("ICE state: \(name, privacy: .public)")
        DispatchQueue.main.async { self.delegate?.call(self, logged: "ice \(name)") }
        if newState == .connected || newState == .completed { logSelectedPairType(peerConnection) }
    }

    /// The connection's statistics report (WebRTC's getStats), as plain entries, on the main thread.
    /// Cheap enough to call once a second; nothing is called when the call is closed.
    public func statistics(_ done: @escaping ([StatEntry]) -> Void) {
        guard let pc else { return done([]) }
        pc.statistics { report in
            let entries = report.statistics.values.map { s in
                StatEntry(id: s.id, type: s.type, timestamp: s.timestamp_us, values: s.values as [String: Any])
            }
            DispatchQueue.main.async { done(entries) }
        }
    }

    private func logSelectedPairType(_ peerConnection: RTCPeerConnection) {
        peerConnection.statistics { report in
            let stats = report.statistics
            let pairs = stats.values.filter { $0.type == "candidate-pair" && ($0.values["state"] as? String) == "succeeded" }
            guard let pair = pairs.first(where: { ($0.values["nominated"] as? NSNumber)?.boolValue == true }) ?? pairs.first else {
                Self.logger.info("selected candidate pair: not available yet")
                return
            }
            func kind(_ key: String) -> String {
                guard let id = pair.values[key] as? String, let c = stats[id] else { return "unknown" }
                return (c.values["candidateType"] as? String) ?? "unknown"
            }
            Self.logger.info("selected candidate pair: local \(kind("localCandidateId"), privacy: .public), remote \(kind("remoteCandidateId"), privacy: .public)")
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        let name: String
        switch newState {
        case .new: name = "new"
        case .connecting: name = "connecting"
        case .connected: name = "connected"
        case .disconnected: name = "disconnected"
        case .failed: name = "failed"
        case .closed: name = "closed"
        @unknown default: name = "unknown"
        }
        DispatchQueue.main.async {
            self.delegate?.call(self, logged: "peer \(name)")
            switch newState {
            case .connected: self.delegate?.call(self, connectionChanged: true)
            case .failed, .disconnected, .closed: self.delegate?.call(self, connectionChanged: false)
            default: break
            }
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let payload: [String: Any] = ["candidate": candidate.sdp, "mline": Int(candidate.sdpMLineIndex), "mid": candidate.sdpMid ?? ""]
        DispatchQueue.main.async { self.delegate?.call(self, wantsToSignal: payload) }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        ChannelRelay.install(on: dataChannel)
        DispatchQueue.main.async { self.hand(dataChannel) }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let track = rtpReceiver.track as? RTCVideoTrack {
            DispatchQueue.main.async { self.delegate?.call(self, remoteVideoTrack: track) }
        }
    }
}
