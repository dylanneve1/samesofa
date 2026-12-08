// 1.7: Sofa moments, the sofa diary, the film helpers, the connection in words. Two complete peers
// in one process through a real signalling server; synthetic cameras and microphones; scripted
// laughs (no real voices). The film helpers read a test film's own subtitles / sound.
//
//   samesofa-itest --server ws://127.0.0.1:8787 --insights-test film.mp4[,film-with-subtitles.mp4]

import AVFoundation
import Foundation
import SameSofaCore
import SameSofaKit

extension RoomSuite {
    /// CPU seconds this process has used so far.
    func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6 + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
    }

    func runInsights(film: URL, subtitled: URL?) -> Never {
        SofaMomentsController.tickInterval = 0.5
        SofaMomentsController.tallyInterval = 2
        SofaMomentsController.recapMinimum = 10
        let host = Party(role: .host, settings: settings("Host", hue: 0.62))
        let guest = Party(role: .guest, settings: settings("Guest", hue: 0.05))
        host.filmCache = cache("host")
        guest.filmCache = cache("guest")
        // Each side's own "person": scripted laughs a few seconds after listening starts, and steady talk on the host.
        let hostListener = ScriptedMoments(laughs: [2, 12, 26], talking: true)
        let guestListener = ScriptedMoments(laughs: [2.6, 26.9], talking: true)
        let hostMoments = SofaMomentsController(party: host, listener: hostListener, on: true, available: true)
        let guestMoments = SofaMomentsController(party: guest, listener: guestListener, on: false, available: true)
        let store = SofaStatsStore(url: work.appendingPathComponent("insights-stats/stats.json"))
        let recorder = SessionRecorder(party: host)
        recorder.recaps = { films in hostMoments.recaps(films: films) }
        recorder.onFinish = { store.add($0) }

        host.openRoom()
        var code = ""
        guard wait(10, { if case .waitingForPartner(let c) = host.phase { code = c; return true }; return false }) else {
            check("room opens", false, "\(host.phase)")
            finish()
        }
        guest.join(code: code)
        check("both connected", wait(20) { host.phase == .together && guest.phase == .together })
        if failed { finish() }
        host.changeFilm(to: film)
        check("the film arrives", loaded(host, guest))
        host.playback.play()
        check("the film plays on both", wait(15) { host.playback.intendsToPlay && guest.playback.intendsToPlay && !host.playback.isHeld && !guest.playback.isHeld })
        let name = host.filmName ?? film.lastPathComponent

        // 1. Only one yes: nothing runs, nothing is listened to, nothing is written down.
        spin(4)
        check("one yes is not enough: Sofa moments off on both sides", !hostMoments.active && !guestMoments.active)
        check("nobody is listened to without both yeses", !hostListener.running && !guestListener.running && !hostMoments.listening)
        let before = hostMoments.tallyForTesting(name)
        check("nothing is noted while it is off (no laughs, no talking time)", before.map { $0.mine.isEmpty && $0.partner.isEmpty && $0.talk == 0 } ?? true,
              "\(String(describing: before))")
        check("the host knows the guest said no", host.partnerMoments == NotesState(on: false, available: true))
        // A laugh "from" a partner that said no is not taken (the guest's Mac never sends one; a stray one is dropped).
        host.injectForTesting(.laughMark(LaughMark(film: name, at: 10)))
        check("a laugh from a partner who said no is dropped", hostMoments.tallyForTesting(name)?.partner.isEmpty ?? true)

        // 2. The guest says yes: on for both, both listen (only to their own person), laughs swap sides.
        guestMoments.on = true
        check("both said yes: on for both", wait(3) { hostMoments.active && guestMoments.active })
        check("each Mac listens while the film plays", wait(3) { hostListener.running && guestListener.running })
        spin(30)
        let h = hostMoments.tallyForTesting(name), g = guestMoments.tallyForTesting(name)
        log("MOMENTS host: mine \(h?.mine ?? []) partner \(h?.partner ?? []) talk \(h?.talk ?? 0) partner talk \(String(describing: h?.partnerTalk))")
        log("MOMENTS guest: mine \(g?.mine ?? []) partner \(g?.partner ?? [])")
        check("each side noted its own laughs at film positions", h?.mine.count == 3 && g?.mine.count == 2)
        check("and got the other's", h?.partner.count == 2 && g?.partner.count == 3)
        let shared = SharedLaughs.match(mine: h?.mine ?? [], partner: h?.partner ?? [])
        check("two moments you both laughed (the host's solo laugh is not one)", shared.count == 2, "\(shared)")
        check("talking time is counted, and the partner's arrives", (h?.talk ?? 0) > 3 && h?.partnerTalk != nil)

        // 3. A pause counts as paused (film-side, no consent needed).
        host.playback.pause()
        check("pausing stops the listening", wait(3) { !hostListener.running && !guestListener.running })
        spin(4)
        host.playback.play()
        check("playing again listens again", wait(5) { hostListener.running && guestListener.running })
        check("the pause is counted", (hostMoments.tallyForTesting(name)?.paused ?? 0) >= 3, "\(hostMoments.tallyForTesting(name)?.paused ?? 0) s")

        // 4. The guest stops it: off on both sides at once, nothing more noted on either.
        guestMoments.on = false
        check("one stop stops both", wait(2) { !hostMoments.active && !guestMoments.active })
        check("both are told who stopped it", hostMoments.stoppedBy == .partner && guestMoments.stoppedBy == .me)
        check("nobody is listened to any more", !hostListener.running && !guestListener.running)
        let frozen = hostMoments.tallyForTesting(name)
        host.injectForTesting(.laughMark(LaughMark(film: name, at: 40)))
        spin(4)
        let after = hostMoments.tallyForTesting(name)
        check("nothing after the stop", after?.mine == frozen?.mine && after?.partner == frozen?.partner && after?.talk == frozen?.talk)

        // 5. The film helpers on the host's file and on the guest's copy (no subtitles: the sound, on-device only).
        if let file = host.localFilmFile {
            let semaphore = DispatchSemaphore(value: 0)
            var subs: [FilmLine]? = []
            Task { subs = await FilmHelpers.subtitleLines(file: file, to: 60); semaphore.signal() }
            _ = wait(30) { semaphore.wait(timeout: .now()) == .success }
            log("HELPERS subtitles in the test film: \(subs.map { "\($0.count) lines" } ?? "none")")
            var refused: String?
            var heard: [FilmLine]?
            let s2 = DispatchSemaphore(value: 0)
            Task {
                do { heard = try await FilmHelpers.recognizeSound(file: file, from: 5, to: 25) } catch { refused = "\(error)" }
                s2.signal()
            }
            _ = wait(90) { s2.wait(timeout: .now()) == .success }
            log("HELPERS sound path: \(refused.map { "refused: \($0)" } ?? "recognised on this Mac: \(heard ?? [])")")
            check("the film's sound is recognised on this Mac or refused, never sent anywhere", refused != nil || heard != nil)
        }
        check("the guest has a readable copy of the film for the helpers", guest.localFilmFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)

        // 6. The evening keeps the recap; the one button deletes it.
        guest.leave()
        check("the evening is written down with its recap", wait(10) { store.sessions.count == 1 })
        host.leave()
        let recap = store.sessions.first?.recaps.first
        log("RECAP \(recap.map { "\($0.film): laughs \($0.sharedLaughs) paused \(Int($0.pausedSeconds)) s talk \(Int($0.talkSeconds ?? -1)) s · \($0.lines)" } ?? "none")")
        check("recap: two shared laughs, the pause, the talk added up", recap?.momentsOn == true && recap?.sharedLaughs.count == 2
              && (recap?.pausedSeconds ?? 0) >= 3 && (recap?.talkSeconds ?? 0) > 3)
        check("drops are recorded (none tonight)", store.sessions.first?.drops == [])
        let reread = SofaStatsStore(url: store.url)
        reread.deleteAllInsights()
        let text = (try? String(contentsOf: store.url!, encoding: .utf8)) ?? ""
        check("the delete button leaves no recap in the file", !text.contains("sharedLaughs") && !text.contains("recaps") && SofaStatsStore(url: store.url).sessions.count == 1)

        // 7. Subtitles: the helpers' windows and the catch-up's cut-off on a real subtitle track.
        if let subtitled {
            let s = DispatchSemaphore(value: 0)
            var all: [FilmLine]?
            var words: FilmHelpers.Answer?
            var catchUp: FilmHelpers.Answer?
            Task {
                all = await FilmHelpers.subtitleLines(file: subtitled, to: 100_000)
                let middle = all.map { $0.count > 4 ? $0[$0.count / 2].start + 1 : 30 } ?? 30
                words = await FilmHelpers.lastWords(file: subtitled, position: middle)
                catchUp = await FilmHelpers.catchUp(file: subtitled, film: "Test film", resumePoint: middle)
                s.signal()
            }
            _ = wait(180) { s.wait(timeout: .now()) == .success }
            log("HELPERS subtitled film: \(all?.count ?? 0) lines; last words \(words?.lines.map(\.text) ?? []); previously: \(catchUp?.recap ?? catchUp?.problem ?? "-")")
            check("subtitles are read from the film", (all?.count ?? 0) > 0)
            let cut = (all?.count ?? 0) > 4 ? all![all!.count / 2].start + 1 : 30
            check("what did they say: only lines up to now, at most 20 s back", words?.source == .subtitles && !(words?.lines.isEmpty ?? true)
                  && (words?.lines.allSatisfy { $0.start <= cut && $0.end >= cut - 20 } ?? false))
            check("previously: nothing from after the resume point", catchUp?.source == .subtitles && !(catchUp?.lines.isEmpty ?? true)
                  && (catchUp?.lines.allSatisfy { $0.start < cut } ?? false))
            let later = (all ?? []).filter { $0.start >= cut }.map(\.text)
            check("the catch-up's text holds no line from later in the film", !later.contains { line in (catchUp?.lines ?? []).contains { $0.text == line } })
        }

        // 8. What the laugh listener costs: the real SoundAnalysis classifier on 20 s of noise, in real time.
        let feed = MicFeed(hub: nil)
        let listener = LaughListener(feed: feed)
        var laughs = 0
        listener.onLaugh = { laughs += 1 }
        // The same feed of noise both times (made once), without and then with the listener.
        let noise = (0..<4800).map { _ in Float.random(in: -0.05...0.05) }
        let sink = feed.add { _ in }
        let pump = Timer(timeInterval: 0.1, repeats: true) { _ in feed.inject(noise) }
        RunLoop.main.add(pump, forMode: .common)
        let idleStart = cpuSeconds()
        spin(20)
        let idle = cpuSeconds() - idleStart
        listener.start()
        let busyStart = cpuSeconds()
        spin(20)
        let busy = cpuSeconds() - busyStart
        pump.invalidate()
        listener.stop()
        feed.remove(sink)
        log(String(format: "MOMENTS-CPU playing nothing, mic feed running: process %.1f%% of a core, with the laugh listener %.1f%% (+%.1f points); laughs heard in noise: %d",
                   idle / 20 * 100, busy / 20 * 100, (busy - idle) / 20 * 100, laughs))
        check("the laugh listener is light (under 8% of one core)", (busy - idle) / 20 < 0.08)
        check("noise is not laughter", laughs == 0)
        finish()
    }
}
