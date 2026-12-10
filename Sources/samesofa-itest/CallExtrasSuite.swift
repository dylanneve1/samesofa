// The call's extras (1.4): camera effects on what one side sends, turning the camera on in a call that
// started with it off, reactions both ways. Two complete peers in one process, real signalling server
// over loopback, synthetic camera and microphone.
//
//   samesofa-itest --server ws://127.0.0.1:8787 --call-test 1

import CoreImage
import Foundation
import SameSofaCore
import SameSofaKit
import SameSofaVideo
import WebRTC

/// Counts frames and keeps the last one's size and average colour.
final class LookingFrameCounter: NSObject, RTCVideoRenderer {
    private let lock = NSLock()
    private var _count = 0
    private var _size = CGSize.zero
    private var _last: RTCVideoFrame?
    var count: Int { lock.lock(); defer { lock.unlock() }; return _count }
    var size: CGSize { lock.lock(); defer { lock.unlock() }; return _size }
    var last: RTCVideoFrame? { lock.lock(); defer { lock.unlock() }; return _last }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        lock.lock()
        _count += 1
        _size = CGSize(width: Int(frame.width), height: Int(frame.height))
        _last = frame
        lock.unlock()
    }
}

extension RoomSuite {
    func runCallExtras() -> Never {
        // The host sends with effects (a blurred background and the warm look); the guest sends plain.
        let engine = VideoEffectsEngine(settings: VideoEffectsSettings(background: .blur, blurStrength: 0.7, look: .warm))
        var hostSettings = settings("Host", hue: 0.62)
        hostSettings.videoEffects = engine
        let host = Party(role: .host, settings: hostSettings)
        let guest = Party(role: .guest, settings: settings("Guest", hue: 0.05))
        host.filmCache = cache("host")
        guest.filmCache = cache("guest")
        // The guest comes with the camera off (before 1.4 it then could not be turned on in this call).
        guest.cameraOn = false

        host.openRoom()
        var code = ""
        guard wait(10, { if case .waitingForPartner(let c) = host.phase { code = c; return true }; return false }) else {
            check("room opens", false, "\(host.phase)")
            finish()
        }
        guest.join(code: code)
        check("both connected", wait(20) { host.phase == .together && guest.phase == .together }, "host=\(host.phase) guest=\(guest.phase)")
        if failed { finish() }

        // 1. The host's picture goes through the effects and arrives.
        let atGuest = LookingFrameCounter(), atHost = LookingFrameCounter()
        wait(10) { host.remoteVideoTrack != nil && guest.remoteVideoTrack != nil }
        guest.remoteVideoTrack?.add(atGuest)
        host.remoteVideoTrack?.add(atHost)
        let before = atGuest.count
        spin(6)
        let arrived = atGuest.count - before
        let s = engine.stats
        check("with effects on, the host's picture arrives", arrived >= 40, "\(arrived) frames in 6 s at the guest")
        check("the frames went through the effects", s.framesProcessed >= 40 && s.active,
              "\(s.framesProcessed) processed, \(s.framesDropped) let go, \(s.width)x\(s.height)")
        check("the effects keep within their budget", s.averageMs < 25,
              String(format: "%.2f ms per frame (mask %.2f ms, worst %.2f ms), level: %@", s.averageMs, s.segmentationMs, s.worstMs, s.levelName))
        // The effects keep the camera's size; what arrives may be scaled down by WebRTC's own
        // bandwidth adaptation, but keeps the shape.
        let shape = atGuest.size.height > 0 ? atGuest.size.width / atGuest.size.height : 0
        check("the picture keeps its size and shape", s.width == 640 && s.height == 480 && abs(shape - 4.0 / 3.0) < 0.01,
              "effects output \(s.width)x\(s.height), arrived \(Int(atGuest.size.width))x\(Int(atGuest.size.height))")
        log(String(format: "EFFECTS-CALL synthetic 640x480 at ~15 fps, blur 0.7 + warm: %.2f ms per frame, mask %.2f ms, worst %.2f ms, %d processed, %d let go, level %@",
                   s.averageMs, s.segmentationMs, s.worstMs, s.framesProcessed, s.framesDropped, s.levelName))

        // 2. Effects off in the middle of the call: frames go straight through, nothing stops.
        engine.settings = VideoEffectsSettings()
        spin(0.5)   // a frame already on its way
        let processed = engine.stats.framesProcessed
        let offBefore = atGuest.count
        spin(4)
        check("effects off: the picture keeps coming, untouched", atGuest.count - offBefore >= 25 && engine.stats.framesProcessed == processed && !engine.stats.active,
              "\(atGuest.count - offBefore) frames, processed stayed at \(engine.stats.framesProcessed)")
        // ...and back on.
        engine.settings = VideoEffectsSettings(background: .preset, presetID: "dusk")
        spin(3)
        check("effects back on (a built-in background)", engine.stats.framesProcessed > processed + 20, "\(engine.stats.framesProcessed - processed) more processed")

        // 3. The guest started with the camera off and turns it on.
        let hostSawGuest = atHost.count
        check("guest's camera off: the host is told", wait(5) { !host.partnerCameraOn })
        guest.cameraOn = true
        let guestOn = wait(10) { atHost.count - hostSawGuest >= 30 }
        check("a camera that was off at the start can be turned on", guestOn && host.partnerCameraOn, "\(atHost.count - hostSawGuest) frames at the host")
        // Turning it "on" again does not start a second camera (the frame rate stays that of one).
        let rateBefore = atHost.count
        spin(4)
        let single = atHost.count - rateBefore
        guest.cameraOn = true
        let againBefore = atHost.count
        spin(4)
        let after = atHost.count - againBefore
        check("camera on twice: still one camera", after < single * 3 / 2 + 5, "\(single) then \(after) frames in 4 s")

        // 4. Reactions both ways.
        host.sendReaction("❤️")
        check("host's heart arrives", wait(3) { guest.reactionsReceived == 1 } && guest.reactions.contains { $0.fromPartner && $0.emoji == "❤️" }
              && host.reactions.contains { !$0.fromPartner && $0.emoji == "❤️" })
        guest.sendReaction("🍿")
        check("guest's popcorn arrives", wait(3) { host.reactionsReceived == 1 } && host.reactions.contains { $0.fromPartner && $0.emoji == "🍿" })
        guest.sendReaction("not an emoji we know")
        spin(1)
        check("only known reactions are sent", host.reactionsReceived == 1)
        // 1.7: a festive one arrives and shows, whatever the receiver's seasonal theme (the Party has none).
        guest.sendReaction("🎄")
        check("guest's festive tree arrives", wait(3) { host.reactionsReceived == 2 } && host.reactions.contains { $0.fromPartner && $0.emoji == "🎄" })
        // 1.7.1: the bell, new in this version, arrives too (1.7.0 and older drop it).
        guest.sendReaction("🔔")
        check("guest's festive bell arrives", wait(3) { host.reactionsReceived == 3 } && host.reactions.contains { $0.fromPartner && $0.emoji == "🔔" })
        for _ in 0..<20 { host.sendReaction("👏") }
        spin(2)
        check("a burst is capped", guest.reactionsReceived <= 1 + 8 && guest.reactionsReceived >= 1 + 7, "\(guest.reactionsReceived - 1) of 20 arrived")
        check("reactions go away by themselves", wait(Party.reactionLifetime + 2) { guest.reactions.isEmpty && host.reactions.isEmpty })
        let (stayed, detail) = connectionStayedUp(host)
        check("the connection stayed up throughout", stayed, detail)

        host.leave()
        guest.leave()
        spin(1)
        finish()
    }
}
