// The chat (1.6): words, typing, GIFs both ways over the real data channels while a film plays
// (and stays in sync), a reconnect, and a partner from before 1.6 (which must notice nothing).
// Two complete peers in one process, real signalling server over loopback.
//
//   samesofa-itest --server ws://127.0.0.1:8787 --chat-test film.mp4

import Foundation
import SameSofaCore
import SameSofaKit

extension RoomSuite {
    func gifs(in chat: ChatSession, fromPartner: Bool) -> [Data] {
        chat.log.entries.compactMap { e in
            guard e.fromPartner == fromPartner, case .ready(let d) = e.gif else { return nil }
            return d
        }
    }

    func runChat(film: URL) -> Never {
        guard let (host, guest) = pair(hostCache: cache("host"), guestCache: cache("guest"), label: "chat") else { finish() }

        // 1. Both say they can chat; the host opens the GIF channel.
        check("both sides can chat", wait(10) { host.chat.canChat && guest.chat.canChat })

        // 2. A film playing, so we can see the chat doesn't disturb it.
        host.changeFilm(to: film)
        check("the film arrives", wait(60) { guest.sharedFilm != nil && guest.playback.isLoaded && host.playback.isLoaded })
        guest.playback.play()
        check("the film plays on both sides", wait(30) { self.bothPlaying(host, guest) })
        spin(3)
        var worstBefore = 0.0
        for _ in 0..<10 { spin(0.3); worstBefore = max(worstBefore, drift(host, guest)) }

        // 3. Words both ways; unread while closed, none while open.
        guest.chat.send(typed: "  hi love 💕 ")
        check("the guest's message arrives", wait(3) { host.chat.receivedCount == 1 })
        check("…as it was typed, trimmed", host.chat.log.entries.last?.message.text == "hi love 💕" && host.chat.log.entries.last?.fromPartner == true)
        check("…and is unread on the host (chat closed)", host.chat.log.unread == 1, "\(host.chat.log.unread)")
        check("…and shown on the guest as its own", guest.chat.log.entries.last?.fromPartner == false && guest.chat.log.unread == 0)
        host.chat.isOpen = true
        check("opening the chat reads it", host.chat.log.unread == 0)
        host.chat.send(typed: "hello you")
        check("the host's message arrives", wait(3) { guest.chat.receivedCount == 1 } && guest.chat.log.unread == 1)

        // 4. Typing.
        host.chat.typingChanged("wh")
        check("the guest sees the host typing", wait(3) { guest.chat.partnerTyping })
        host.chat.send(typed: "what are we eating?")
        check("typing stops when the message comes", wait(3) { guest.chat.receivedCount == 2 && !guest.chat.partnerTyping })
        guest.chat.typingChanged("p")
        check("…and the host sees the guest typing", wait(3) { host.chat.partnerTyping })
        check("typing goes away by itself", wait(ChatLimits.typingTimeout + 2) { !host.chat.partnerTyping })

        // 5. A link that isn't a GIF stays a link (and nothing fetches it).
        guest.chat.send(typed: "https://example.com/our-next-film")
        check("a link arrives as a link", wait(3) { host.chat.log.entries.last?.message.link == "https://example.com/our-next-film" })

        // 6. GIFs both ways over the chat channel: a big one from the guest, a small one from the host.
        let big = fakeGif(size: 1_900_000, width: 498, height: 280, seed: 9)
        let t0 = Date()
        guest.chat.sendGif(big)
        var worstDuring = 0.0
        let arrived = wait(30) {
            worstDuring = max(worstDuring, self.drift(host, guest))
            return self.gifs(in: host.chat, fromPartner: true).count == 1
        }
        let took = Date().timeIntervalSince(t0)
        check("a 1.9 MB GIF arrives whole", arrived && gifs(in: host.chat, fromPartner: true).first == big,
              String(format: "%.1f s", took))
        check("…and the sender shows it once sent", wait(3) { self.gifs(in: guest.chat, fromPartner: false).first == big })
        check("the film stays in sync while it travels", worstDuring < max(0.12, worstBefore + 0.06),
              String(format: "worst drift %.0f ms during, %.0f ms before", worstDuring * 1000, worstBefore * 1000))
        check("the film kept playing", bothPlaying(host, guest))
        let small = fakeGif(size: 50_000, seed: 3)
        host.chat.sendGif(small)
        check("a GIF from the host arrives", wait(10) { self.gifs(in: guest.chat, fromPartner: true).first == small })
        check("its shape travelled with it", guest.chat.log.entries.last?.message.gif?.aspect == 320.0 / 240.0)

        // 7. What isn't sent.
        let before = host.chat.receivedCount
        guest.chat.sendGif(fakeGif(size: ChatLimits.gifMaxBytes + 10))
        check("a GIF over 2 MB is refused on the sending Mac", guest.chat.notice?.contains("too big") == true)
        guest.chat.notice = nil
        guest.chat.sendGif(Data("not a gif at all".utf8))
        check("something that isn't a GIF is refused", guest.chat.notice == "That isn't a GIF")
        spin(1)
        check("…and neither reached the host", host.chat.receivedCount == before)

        // 8. A drop and a reconnect: the messages stay, chat works again.
        let kept = host.chat.log.entries.count
        host.dropConnectionForTesting()
        check("the call comes back", wait(40) { host.phase == .together && guest.phase == .together && !host.reconnecting && !guest.reconnecting })
        check("the chat is kept", host.chat.log.entries.count == kept, "\(host.chat.log.entries.count) of \(kept)")
        check("both can chat again", wait(10) { host.chat.canChat && guest.chat.canChat })
        let again = fakeGif(size: 120_000, seed: 5)
        let sent = wait(10) {
            guest.chat.notice = nil
            if self.gifs(in: guest.chat, fromPartner: false).contains(again) { return true }
            guest.chat.sendGif(again)
            return guest.chat.notice == nil
        }
        check("a GIF after the reconnect arrives", sent && wait(15) { self.gifs(in: host.chat, fromPartner: true).contains(again) })
        guest.chat.send(typed: "still here 🥰")
        check("words after the reconnect arrive", wait(3) { host.chat.log.entries.last?.message.text == "still here 🥰" })
        quit(host, guest)

        // 9. A partner from before 1.6: no chat, and nothing else changes.
        let newHost = Party(role: .host, settings: settings("Host", hue: 0.62))
        let oldGuest = Party(role: .guest, settings: settings("Guest", hue: 0.05))
        newHost.filmCache = cache("host2")
        oldGuest.filmCache = cache("guest2")
        oldGuest.chat.actsOld = true
        newHost.openRoom()
        var code = ""
        guard wait(10, { if case .waitingForPartner(let c) = newHost.phase { code = c; return true }; return false }) else {
            check("room opens (old partner)", false)
            finish()
        }
        oldGuest.join(code: code)
        check("an older partner connects as before", wait(20) { newHost.phase == .together && oldGuest.phase == .together })
        spin(3)
        check("…and the new copy knows it can't chat with it", !newHost.chat.canChat)
        check("…and says so", newHost.chat.sendProblem(partnerName: "Guest") == "Guest's SameSofa needs 1.6 for chat")
        newHost.chat.send(typed: "hello?")
        newHost.chat.sendGif(fakeGif(size: 1000))
        spin(1)
        check("nothing is sent to it", newHost.chat.sentCount == 0 && oldGuest.chat.receivedCount == 0)
        newHost.sendReaction("❤️")
        check("everything else still works (a reaction)", wait(3) { oldGuest.reactionsReceived == 1 })
        quit(newHost, oldGuest)
        finish()
    }
}

/// A fake GIF of `size` bytes (a real GIF header, then noise) with the given picture size.
func fakeGif(size: Int, width: Int = 320, height: Int = 240, seed: UInt8 = 1) -> Data {
    var d = Data("GIF89a".utf8)
    d.append(contentsOf: [UInt8(width & 0xff), UInt8(width >> 8), UInt8(height & 0xff), UInt8(height >> 8)])
    var x = seed
    while d.count < size { x = x &* 31 &+ 7; d.append(x) }
    return d.prefix(size)
}
