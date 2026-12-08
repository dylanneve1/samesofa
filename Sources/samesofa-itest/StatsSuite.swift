// "Our sofa" and "Stats for nerds" (1.5) with a real call: two complete peers in one process, real
// signalling server over loopback, synthetic camera and microphone, a film.
//
//   samesofa-itest --server ws://127.0.0.1:8787 --stats-test film.mp4
//
// Checks that the overlay's figures come from the call (WebRTC's stats report, the sync clock, the
// audio engine, the effects engine), that nothing is read once a second while it is hidden, and that
// each side's evening is written down: time together, the film and how far, reactions, a reconnect,
// the connection's quality, and a verdict, kept in a versioned JSON file.

import Foundation
import SameSofaCore
import SameSofaKit
import SameSofaVideo

extension RoomSuite {
    func runStats(film: URL) -> Never {
        SessionRecorder.tickInterval = 0.5
        let engine = VideoEffectsEngine(settings: VideoEffectsSettings(background: .blur, blurStrength: 0.5))
        var hostSettings = settings("Host", hue: 0.62)
        hostSettings.videoEffects = engine
        let host = Party(role: .host, settings: hostSettings)
        let guest = Party(role: .guest, settings: settings("Guest", hue: 0.05))
        host.filmCache = cache("host")
        guest.filmCache = cache("guest")
        guest.playback.testClockSkew = 321.123

        // Each side writes down its own evening, as the app does.
        let hostStore = SofaStatsStore(url: work.appendingPathComponent("host-stats/stats.json"))
        let guestStore = SofaStatsStore(url: work.appendingPathComponent("guest-stats/stats.json"))
        let hostRecorder = SessionRecorder(party: host), guestRecorder = SessionRecorder(party: guest)
        hostRecorder.partnerName = { "Guest" }
        guestRecorder.partnerName = { "Host" }
        hostRecorder.onFinish = { hostStore.add($0) }
        guestRecorder.onFinish = { guestStore.add($0) }
        host.monitor.lightInterval = 1

        host.openRoom()
        var code = ""
        guard wait(10, { if case .waitingForPartner(let c) = host.phase { code = c; return true }; return false }) else {
            check("room opens", false, "\(host.phase)")
            finish()
        }
        guest.join(code: code)
        check("both connected", wait(20) { host.phase == .together && guest.phase == .together }, "host=\(host.phase) guest=\(guest.phase)")
        if failed { finish() }
        let started = Date()

        // 1. The overlay is hidden: only the light readings run, none of the once-a-second ones.
        spin(4)
        check("overlay hidden: no full readings", host.monitor.detailedSamples == 0 && guest.monitor.detailedSamples == 0,
              "\(host.monitor.detailedSamples) and \(guest.monitor.detailedSamples)")
        check("overlay hidden: the light readings for the report run", host.monitor.lightSamples >= 2, "\(host.monitor.lightSamples) on the host")

        // 2. A film, playing.
        host.changeFilm(to: film)
        check("the film arrives", wait(60) { guest.sharedFilm != nil && guest.playback.isLoaded && host.playback.isLoaded })
        guest.playback.play()
        check("the film plays on both sides", wait(30) { self.bothPlaying(host, guest) })

        // 3. The overlay on both sides: figures once a second, from the call.
        host.monitor.detailed = true
        guest.monitor.detailed = true
        spin(5)
        let h = host.monitor.readout, g = guest.monitor.readout
        log("NERDS host: rtt \(h.figures.rttMs.map { String(format: "%.1f", $0) } ?? "-") ms, path \(h.figures.path?.rawValue ?? "-"), "
            + "video out \(h.figures.videoOut?.line ?? "-"), in \(h.figures.videoIn?.line ?? "-"), voice \(h.figures.audioCodec ?? "-") "
            + "\(CallFigures.rateText(h.figures.audioOut)), cpu \(h.cpuPercent.map { String(format: "%.0f%%", $0) } ?? "-"), "
            + "effects \(h.effectsMs.map { String(format: "%.2f ms", $0) } ?? "-"), timeline \(h.timelineOffsetMs.map { String(format: "%+.0f ms", $0) } ?? "-")")
        log("NERDS guest: vs host \(g.partnerOffsetMs.map { String(format: "%+.0f ms", $0) } ?? "-"), timeline \(g.timelineOffsetMs.map { String(format: "%+.0f ms", $0) } ?? "-"), "
            + "clock rtt \(g.clockRoundTripMs.map { String(format: "%.1f ms", $0) } ?? "-"), film \(String(format: "%.0f%%", g.transferFraction * 100))")
        check("full readings once a second while shown", host.monitor.detailedSamples >= 3 && guest.monitor.detailedSamples >= 3,
              "\(host.monitor.detailedSamples) and \(guest.monitor.detailedSamples) in 5 s")
        check("round trip measured, on the same Mac", (h.figures.rttMs ?? -1) >= 0 && (h.figures.rttMs ?? 999) < 50,
              h.figures.rttMs.map { String(format: "%.1f ms", $0) } ?? "none")
        check("path: same network", h.figures.path == .lan, h.figures.path?.rawValue ?? "none")
        check("video both ways, with size and frame rate", (h.figures.videoOut?.width ?? 0) > 0 && (h.figures.videoIn?.width ?? 0) > 0
              && (g.figures.videoIn?.fps ?? 0) > 5 && (h.figures.videoOut?.bitrate ?? 0) > 10_000,
              "out \(h.figures.videoOut?.line ?? "-"), in \(h.figures.videoIn?.line ?? "-")")
        check("voice: Opus, both ways", h.figures.audioCodec == "Opus" && h.figures.audioOut > 1000 && g.figures.audioIn > 1000,
              "\(h.figures.audioCodec ?? "-") \(CallFigures.rateText(h.figures.audioOut))")
        check("packet loss read", h.figures.lossPercent != nil && (h.figures.lossPercent ?? 100) < 5)
        check("the films' sync, in ms", abs(h.timelineOffsetMs ?? 9999) < 250 && abs(g.timelineOffsetMs ?? 9999) < 250 && abs(g.partnerOffsetMs ?? 9999) < 250,
              String(format: "host %+.0f, guest %+.0f, guest vs host %+.0f ms", h.timelineOffsetMs ?? .nan, g.timelineOffsetMs ?? .nan, g.partnerOffsetMs ?? .nan))
        check("the sync clock's round trip", (g.clockRoundTripMs ?? 0) > 0)
        check("CPU and the effects' cost per frame", (h.cpuPercent ?? -1) >= 0 && (h.effectsMs ?? 0) > 0 && g.effectsMs == nil,
              String(format: "cpu %.0f%%, effects %.2f ms (%@)", h.cpuPercent ?? -1, h.effectsMs ?? -1, h.effectsLevel ?? "-"))

        // ...and hidden again: the full readings stop.
        host.monitor.detailed = false
        guest.monitor.detailed = false
        spin(0.5)
        let stoppedAt = host.monitor.detailedSamples
        spin(3)
        check("hidden again: the full readings stop", host.monitor.detailedSamples == stoppedAt, "\(host.monitor.detailedSamples - stoppedAt) more")

        // 4. Reactions, then a drop and a reconnect.
        host.sendReaction("❤️")
        host.sendReaction("❤️")
        guest.sendReaction("😂")
        spin(1)
        host.dropConnectionForTesting()
        check("reconnected after a drop", wait(30) { host.phase == .together && !host.reconnecting && !guest.reconnecting } && host.reconnects >= 1,
              "\(host.reconnects) reconnects")
        check("still one evening after the reconnect", hostStore.sessions.isEmpty && guestStore.sessions.isEmpty && hostRecorder.inProgress != nil)
        spin(3)

        // 5. The guest leaves: both evenings are written down.
        let together = Date().timeIntervalSince(started)
        let position = host.playback.currentTime
        guest.leave()
        check("the host's evening ends when the guest leaves", wait(10) { hostStore.sessions.count == 1 })
        host.leave()
        check("the guest's evening is written down", wait(5) { guestStore.sessions.count == 1 })
        if failed { finish() }
        let hr = hostStore.sessions[0], gr = guestStore.sessions[0]
        log("SESSION host: \(DurationText.short(hr.duration)) (\(String(format: "%.0f", hr.duration)) s), films \(hr.films.map { "\($0.title) \(String(format: "%.0f s, %.0f%%", $0.watchedSeconds, $0.fraction * 100))" }), "
            + "sent \(hr.reactionsSent), received \(hr.reactionsReceived), reconnects \(hr.reconnects), quality \(hr.quality.grade.word) "
            + String(format: "rtt %.1f ms avg (%d samples), path %@, verdict: %@", hr.quality.averageRttMs, hr.quality.samples, hr.quality.path?.rawValue ?? "-", hr.verdict.headline))
        check("time together", abs(hr.duration - together) < 5 && abs(gr.duration - together) < 5,
              String(format: "host %.0f s, guest %.0f s, measured %.0f s", hr.duration, gr.duration, together))
        check("the film, how long and how far", hr.films.count == 1 && hr.films[0].watchedSeconds > 5 && abs(hr.films[0].furthest - position) < 3
              && hr.films[0].duration > 0 && gr.films.first?.title == hr.films[0].title,
              hr.films.map { String(format: "%@: %.0f s watched, furthest %.0f of %.0f s", $0.title, $0.watchedSeconds, $0.furthest, $0.duration) }.joined())
        check("reactions counted both ways", hr.reactionsSent["❤️"] == 2 && hr.reactionsReceived["😂"] == 1
              && gr.reactionsReceived["❤️"] == 2 && gr.reactionsSent["😂"] == 1)
        check("hearts", hr.heartsSent == 2 && gr.heartsReceived == 2)
        check("the reconnect is in the record", hr.reconnects >= 1 && gr.reconnects >= 1, "host \(hr.reconnects), guest \(gr.reconnects)")
        check("the connection's quality", hr.quality.samples >= 5 && hr.quality.path == .lan && hr.quality.averageRttMs < 50,
              "\(hr.quality.samples) samples")
        check("the partner's name", hr.partnerName == "Guest" && gr.partnerName == "Host")
        check("a verdict", hr.verdict.headline.contains("drop") || hr.verdict.tone != .trouble, hr.verdict.headline)

        // 6. The file: versioned JSON, read back as it was, and cleared.
        let reread = SofaStatsStore(url: hostStore.url)
        let back = reread.sessions.first
        check("kept in a versioned JSON file and read back (times to the millisecond)", reread.sessions.count == 1 && back?.id == hr.id
              && abs((back?.start ?? .distantPast).timeIntervalSince(hr.start)) < 0.001 && abs((back?.duration ?? 0) - hr.duration) < 0.002
              && back?.films == hr.films && back?.quality == hr.quality && back?.reactionsSent == hr.reactionsSent
              && ((try? String(contentsOf: hostStore.url!, encoding: .utf8)) ?? "").contains("\"version\" : 1"))
        let summary = SofaSummary(sessions: reread.sessions)
        check("Our sofa adds it up", abs(summary.totalTogether - hr.duration) < 0.002 && summary.films.count == 1 && summary.weekStreak == 1
              && summary.thisWeek.calls == 1 && summary.heartsSent == 2,
              "together \(summary.totalTogether), films \(summary.films.count), streak \(summary.weekStreak)")
        reread.clear()
        check("clear stats removes the file", !FileManager.default.fileExists(atPath: hostStore.url!.path) && SofaStatsStore(url: hostStore.url).sessions.isEmpty)
        finish()
    }
}

// Conversation notes (1.5) with two synthetic parties and test transcripts:
//
//   samesofa-itest --server ws://127.0.0.1:8787 --notes-test 1
//
// Nothing is written down until both said yes; then lines go both ways; either one stopping stops both;
// the evening keeps the transcript, summed up on this Mac where Apple Intelligence is there (else it says why).
extension RoomSuite {
    func runNotes() -> Never {
        let host = Party(role: .host, settings: settings("Host", hue: 0.62))
        let guest = Party(role: .guest, settings: settings("Guest", hue: 0.05))
        host.filmCache = cache("host")
        guest.filmCache = cache("guest")
        let hostSays = ScriptedTranscriber(lines: [(1, "Shall we watch Kites again next week?"), (2.5, "I'll bring the popcorn and the big blanket."),
                                                   (8, "This was said after the notes stopped.")])
        let guestSays = ScriptedTranscriber(lines: [(1.5, "Yes! I loved the lighthouse scene."), (3, "I'll book Saturday evening for us."),
                                                    (8, "So was this.")])
        // The host says yes from the start; the guest not yet.
        let hostNotes = ConversationNotesController(party: host, transcriber: hostSays, on: true, available: true)
        let guestNotes = ConversationNotesController(party: guest, transcriber: guestSays, on: false, available: true)
        let store = SofaStatsStore(url: work.appendingPathComponent("notes-stats/stats.json"))
        let recorder = SessionRecorder(party: host)
        recorder.partnerName = { "Guest" }
        recorder.conversation = { films in hostNotes.notes(films: films) }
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

        // 1. Only one yes: nothing runs, on either side.
        spin(3)
        check("one yes is not enough: notes off on both sides", !hostNotes.active && !guestNotes.active && hostNotes.lines.isEmpty && guestNotes.lines.isEmpty,
              "host's partner says \(String(describing: host.partnerNotes))")
        check("the host knows the guest said no", host.partnerNotes == NotesState(on: false, available: true))

        // 2. The guest says yes: notes on for both, lines both ways.
        guestNotes.on = true
        check("both said yes: notes on for both (the indicator shows on both)", wait(3) { hostNotes.active && guestNotes.active })
        check("lines both ways", wait(5) { hostNotes.lines.count == 4 && guestNotes.lines.count == 4 },
              "host has \(hostNotes.lines.count), guest has \(guestNotes.lines.count)")
        let hostView = hostNotes.lines.map { "\($0.speaker.rawValue): \($0.text)" }
        log("NOTES host's transcript: \(hostView)")
        check("each Mac wrote down its own person, and got the other's",
              hostNotes.lines.filter { $0.speaker == .me }.map(\.text) == ["Shall we watch Kites again next week?", "I'll bring the popcorn and the big blanket."]
              && hostNotes.lines.filter { $0.speaker == .partner }.map(\.text) == ["Yes! I loved the lighthouse scene.", "I'll book Saturday evening for us."]
              && guestNotes.lines.filter { $0.speaker == .partner }.count == 2)

        // 3. The guest stops them mid-call: off on both sides, nothing more is written down.
        spin(1)
        guestNotes.on = false
        check("one stop stops both", wait(2) { !hostNotes.active && !guestNotes.active })
        check("both are told who stopped them", hostNotes.stoppedBy == .partner && guestNotes.stoppedBy == .me)
        spin(6)
        check("nothing after the stop", hostNotes.lines.count == 4 && guestNotes.lines.count == 4,
              "host \(hostNotes.lines.count), guest \(guestNotes.lines.count)")

        // 4. The evening keeps the transcript; summed up on this Mac if it can.
        guest.leave()
        check("the evening is written down with its notes", wait(10) { store.sessions.count == 1 } && store.sessions.first?.conversation?.transcript.count == 4)
        host.leave()
        guard var record = store.sessions.first, let notes = record.conversation else { finish() }
        let reason = NotesSummarizer.unavailableReason
        log("NOTES summarizer: \(reason ?? "available (\(NotesSummarizer.name))")")
        var summed: ConversationNotes?
        Task { summed = await NotesSummarizer.summarize(notes, partnerName: "Guest") }
        check("the summarizer finishes", wait(120) { summed != nil })
        if let summed {
            if reason == nil {
                log("NOTES summary: \(summed.summary ?? "-") | topics \(summed.topics) | to do \(summed.todos) | moments \(summed.moments)")
                check("a summary, topics and to-dos from Apple's on-device model", !(summed.summary ?? "").isEmpty && !summed.topics.isEmpty
                      && summed.summarizer == NotesSummarizer.name, summed.summaryUnavailable ?? "")
            } else {
                check("no Apple Intelligence here: the transcript stays and the notes say why", summed.summary == nil
                      && summed.summaryUnavailable == reason && summed.transcript.count == 4)
            }
            record.conversation = summed
            store.update(record)
        }
        let reread = SofaStatsStore(url: store.url)
        check("kept in the stats file", reread.sessions.first?.conversation?.transcript.count == 4)
        reread.deleteNotes(of: record.id)
        let text = (try? String(contentsOf: store.url!, encoding: .utf8)) ?? ""
        check("deleting the notes leaves no word of them", !text.contains("popcorn") && !text.contains("lighthouse") && SofaStatsStore(url: store.url).sessions.count == 1)
        finish()
    }
}
