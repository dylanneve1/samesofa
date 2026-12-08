import XCTest
@testable import SameSofaCore

/// "Our sofa" (1.5): adding up evenings, streaks, verdicts, the file on disk, WebRTC's stats report, the control bar.
final class SofaStatsTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Dublin")!
        c.firstWeekday = 2   // Monday
        return c
    }()

    /// Wednesday 18 November 2026, 21:00 in Dublin.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 21))! }

    func at(daysBack: Int, hour: Int = 20, length: Double = 3600) -> (Date, Date) {
        let day = calendar.date(byAdding: .day, value: -daysBack, to: now)!
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        return (start, start.addingTimeInterval(length))
    }

    func session(daysBack: Int, length: Double = 3600, films: [FilmWatch] = [], sent: [String: Int] = [:], received: [String: Int] = [:]) -> SessionRecord {
        let (s, e) = at(daysBack: daysBack, length: length)
        return SessionRecord(start: s, end: e, partnerName: "Sam", films: films, reactionsSent: sent, reactionsReceived: received)
    }

    var temp: URL!
    override func setUp() {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("sofa-stats-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    // MARK: Adding up

    func testTotalsLongestFilmsAndReactions() {
        let sessions = [
            session(daysBack: 9, length: 5400, films: [FilmWatch(title: "Kites", watchedSeconds: 4000, furthest: 4100, duration: 6000)],
                    sent: ["❤️": 3, "😂": 1], received: ["❤️": 2]),
            session(daysBack: 2, length: 7200, films: [FilmWatch(title: "Kites", watchedSeconds: 1800, furthest: 6000, duration: 6000),
                                                       FilmWatch(title: "Paper Moons", watchedSeconds: 900, furthest: 950, duration: 5000)],
                    sent: ["😂": 4], received: ["❤️": 1]),
            session(daysBack: 1, length: 1200),
            // Opened and closed straight away: not "watched".
            session(daysBack: 1, length: 600, films: [FilmWatch(title: "Trailer", watchedSeconds: 5, furthest: 5, duration: 9000)]),
        ]
        let s = SofaSummary(sessions: sessions, now: now, calendar: calendar)
        XCTAssertEqual(s.totalTogether, 5400 + 7200 + 1200 + 600)
        XCTAssertEqual(s.totalWatching, 4000 + 1800 + 900 + 5)
        XCTAssertEqual(s.longest?.duration, 7200)
        XCTAssertEqual(Set(s.films.map(\.title)), ["Kites", "Paper Moons"], "a film opened for seconds isn't counted")
        let kites = s.films.first { $0.title == "Kites" }, moons = s.films.first { $0.title == "Paper Moons" }
        XCTAssertEqual(kites?.times, 2)
        XCTAssertEqual(kites?.bestFraction ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(kites?.firstWatched, at(daysBack: 9).0)
        XCTAssertEqual(moons?.bestFraction ?? 0, 0.19, accuracy: 1e-9)
        XCTAssertEqual(s.favouriteReaction?.emoji, "❤️")   // 6 hearts against 5 laughs
        XCTAssertEqual(s.favouriteReaction?.count, 6)
        XCTAssertEqual(s.heartsSent, 3)
        XCTAssertEqual(s.heartsReceived, 3)
        XCTAssertEqual(s.dayTotals[calendar.startOfDay(for: at(daysBack: 1).0)], 1800)
    }

    func testThisWeekAndLastWeek() {
        // Now is a Wednesday: Monday and today are this week, the Friday before is last week.
        let sessions = [
            session(daysBack: 0, length: 3600, films: [FilmWatch(title: "A", watchedSeconds: 3000)], sent: ["❤️": 2]),
            session(daysBack: 2, length: 1800),
            session(daysBack: 5, length: 7200, films: [FilmWatch(title: "B", watchedSeconds: 6000)]),
        ]
        let s = SofaSummary(sessions: sessions, now: now, calendar: calendar)
        XCTAssertEqual(s.thisWeek.calls, 2)
        XCTAssertEqual(s.thisWeek.together, 5400)
        XCTAssertEqual(s.thisWeek.watching, 3000)
        XCTAssertEqual(s.thisWeek.films, 1)
        XCTAssertEqual(s.thisWeek.hearts, 2)
        XCTAssertEqual(s.lastWeek.calls, 1)
        XCTAssertEqual(s.lastWeek.films, 1)
    }

    func testWeekStreak() {
        func streak(_ days: [Int]) -> Int {
            SofaSummary.streak(sessions: days.map { session(daysBack: $0) }, now: now, calendar: calendar)
        }
        XCTAssertEqual(streak([]), 0)
        XCTAssertEqual(streak([0]), 1)
        // This week, last week, the week before: three.
        XCTAssertEqual(streak([0, 7, 14]), 3)
        // Nothing yet this week doesn't break it: last week and the one before.
        XCTAssertEqual(streak([7, 14]), 2)
        // A gap ends it.
        XCTAssertEqual(streak([0, 14, 21]), 1)
        // Two weeks without a call: no streak.
        XCTAssertEqual(streak([14, 21]), 0)
        // Several calls in one week count once.
        XCTAssertEqual(streak([0, 1, 2, 7, 8]), 2)
    }

    func testHeatmapShape() {
        let s = SofaSummary(sessions: [session(daysBack: 0, length: 4000), session(daysBack: 10)], now: now, calendar: calendar)
        let map = s.heatmap(weeks: 4)
        XCTAssertEqual(map.count, 4)
        XCTAssertTrue(map.allSatisfy { $0.count == 7 })
        // Today is Wednesday (third day of the week); the days after it are not there yet.
        let thisWeek = map[3]
        XCTAssertEqual(thisWeek[2]?.seconds, 4000)
        XCTAssertNil(thisWeek[3])
        XCTAssertEqual(map.flatMap { $0 }.compactMap { $0 }.filter { $0.seconds > 0 }.count, 2)
    }

    // MARK: Verdicts

    func testVerdicts() {
        var r = session(daysBack: 0)
        r.quality.add(rttMs: 30, lossPercent: 0, jitterMs: 2, path: .lan)
        XCTAssertEqual(r.verdict.headline, "Smooth call")
        XCTAssertEqual(r.verdict.tone, .good)

        var bt = r
        bt.notes = [.bluetoothMicSwitched]
        XCTAssertEqual(bt.verdict.headline, "Bluetooth mic switched mid-call")

        var echo = r
        echo.notes = [.echoWorkingHard]
        XCTAssertEqual(echo.verdict.headline, "Echo canceller working hard: try headphones")

        var one = r
        one.reconnects = 1
        XCTAssertEqual(one.verdict.tone, .note)

        var shaky = r
        shaky.reconnects = 3
        XCTAssertEqual(shaky.verdict.tone, .trouble)
        XCTAssertTrue(shaky.verdict.headline.contains("3 reconnects"))

        var lossy = session(daysBack: 0)
        for _ in 0..<10 { lossy.quality.add(rttMs: 120, lossPercent: 8, jitterMs: 20, path: .relay) }
        XCTAssertEqual(lossy.quality.grade, .poor)
        XCTAssertEqual(lossy.verdict.tone, .trouble)

        var mic = bt
        mic.notes.append(.microphoneTrouble)
        XCTAssertEqual(mic.verdict.tone, .trouble, "a microphone that didn't work matters most")
    }

    func testQualitySummary() {
        var q = QualitySummary()
        XCTAssertEqual(q.grade, .unknown)
        q.add(rttMs: 20, lossPercent: 0, jitterMs: 1, path: .internet)
        q.add(rttMs: 60, lossPercent: 1, jitterMs: 3, path: .internet)
        q.add(rttMs: .nan, lossPercent: 0, jitterMs: 0, path: nil)   // ignored
        XCTAssertEqual(q.samples, 2)
        XCTAssertEqual(q.averageRttMs, 40)
        XCTAssertEqual(q.worstRttMs, 60)
        XCTAssertEqual(q.averageLoss, 0.5)
        XCTAssertEqual(q.worstGrade, .good)
        XCTAssertEqual(q.path, .internet)
    }

    // MARK: The file

    func testStoreKeepsSessionsAcrossLaunchesAndClears() throws {
        let url = temp.appendingPathComponent("Stats/stats.json")
        let store = SofaStatsStore(url: url)
        XCTAssertTrue(store.sessions.isEmpty)
        var a = session(daysBack: 3, films: [FilmWatch(title: "Kites", watchedSeconds: 100, furthest: 120, duration: 6000)], sent: ["❤️": 1])
        a.quality.add(rttMs: 40, lossPercent: 0.1, jitterMs: 2, path: .lan)
        a.notes = [.echoWorkingHard]
        let b = session(daysBack: 1)
        store.add(b)
        store.add(a)
        XCTAssertEqual(store.sessions.map(\.id), [a.id, b.id], "kept in order of time")

        let again = SofaStatsStore(url: url)
        XCTAssertEqual(again.sessions, store.sessions)
        XCTAssertFalse(again.readOnly)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\"version\" : 1"))

        again.clear()
        XCTAssertTrue(again.sessions.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(SofaStatsStore(url: url).sessions.isEmpty)
    }

    func testMemoryStoreWritesNothing() {
        let store = SofaStatsStore(url: nil)
        store.add(session(daysBack: 0))
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertFalse(store.save())
    }

    func testOlderAndPartialFilesStillRead() throws {
        // As a file without the newer fields would look: no version, no quality, an unknown note, a damaged entry.
        let json = """
        {"sessions":[
          {"start":"2026-11-10T20:00:00Z","end":"2026-11-10T21:30:00Z","films":[{"title":"Kites","watchedSeconds":3000}]},
          {"start":"2026-11-11T20:00:00Z","notes":["echoWorkingHard","somethingFromTheFuture"]},
          {"end":"no start at all"}
        ]}
        """
        let url = temp.appendingPathComponent("stats.json")
        try json.write(to: url, atomically: true, encoding: .utf8)
        let store = SofaStatsStore(url: url)
        XCTAssertEqual(store.sessions.count, 2)
        XCTAssertEqual(store.sessions[0].duration, 5400)
        XCTAssertEqual(store.sessions[0].films.first?.furthest, 0)
        XCTAssertEqual(store.sessions[0].quality.samples, 0)
        XCTAssertEqual(store.sessions[1].notes, [.echoWorkingHard])
        XCTAssertEqual(store.sessions[1].duration, 0)
        XCTAssertFalse(store.readOnly)
    }

    func testNewerFileIsReadButNeverOverwritten() throws {
        let json = """
        {"version": 99, "sessions":[{"start":"2026-11-10T20:00:00Z","end":"2026-11-10T21:00:00Z","somethingNew":{"x":1}}], "alsoNew": true}
        """
        let url = temp.appendingPathComponent("stats.json")
        try json.write(to: url, atomically: true, encoding: .utf8)
        let store = SofaStatsStore(url: url)
        XCTAssertTrue(store.readOnly)
        XCTAssertEqual(store.sessions.count, 1)
        store.add(session(daysBack: 0))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), json, "a newer SameSofa's file stays as it was")
    }

    func testUnreadableFileIsMovedAsideNotLost() throws {
        let url = temp.appendingPathComponent("stats.json")
        try "this is not JSON".write(to: url, atomically: true, encoding: .utf8)
        let store = SofaStatsStore(url: url)
        XCTAssertTrue(store.sessions.isEmpty)
        let aside = try FileManager.default.contentsOfDirectory(atPath: temp.path).filter { $0.hasPrefix("stats-unreadable-") }
        XCTAssertEqual(aside.count, 1)
        store.add(session(daysBack: 0))
        XCTAssertEqual(SofaStatsStore(url: url).sessions.count, 1)
    }

    func testDurationText() {
        XCTAssertEqual(DurationText.short(0), "0 min")
        XCTAssertEqual(DurationText.short(30), "under a minute")
        XCTAssertEqual(DurationText.short(45 * 60), "45 min")
        XCTAssertEqual(DurationText.short(112 * 60), "1 h 52 min")
        XCTAssertEqual(DurationText.short(3 * 3600), "3 h")
    }

    // MARK: WebRTC's stats report

    func report(at t: Double, bytesIn: Double, lost: Double, received: Double, local: String = "host", remote: String = "host",
                remoteAddress: String = "192.168.1.20") -> [StatEntry] {
        [
            StatEntry(id: "T1", type: "transport", timestamp: t, values: ["selectedCandidatePairId": "CP1"]),
            StatEntry(id: "CP1", type: "candidate-pair", timestamp: t, values: [
                "state": "succeeded", "nominated": NSNumber(value: true), "currentRoundTripTime": NSNumber(value: 0.042),
                "localCandidateId": "L1", "remoteCandidateId": "R1", "availableOutgoingBitrate": NSNumber(value: 2_500_000)]),
            StatEntry(id: "CP2", type: "candidate-pair", timestamp: t, values: ["state": "failed", "currentRoundTripTime": NSNumber(value: 9)]),
            StatEntry(id: "L1", type: "local-candidate", timestamp: t, values: ["candidateType": local, "address": "192.168.1.10", "protocol": "udp"]),
            StatEntry(id: "R1", type: "remote-candidate", timestamp: t, values: ["candidateType": remote, "address": remoteAddress]),
            StatEntry(id: "CO1", type: "codec", timestamp: t, values: ["mimeType": "audio/opus"]),
            StatEntry(id: "CO2", type: "codec", timestamp: t, values: ["mimeType": "video/VP8"]),
            StatEntry(id: "IA", type: "inbound-rtp", timestamp: t, values: [
                "kind": "audio", "jitter": NSNumber(value: 0.004), "codecId": "CO1", "bytesReceived": NSNumber(value: bytesIn / 10),
                "packetsLost": NSNumber(value: lost), "packetsReceived": NSNumber(value: received)]),
            StatEntry(id: "IV", type: "inbound-rtp", timestamp: t, values: [
                "kind": "video", "frameWidth": NSNumber(value: 640), "frameHeight": NSNumber(value: 480), "framesPerSecond": NSNumber(value: 30),
                "codecId": "CO2", "bytesReceived": NSNumber(value: bytesIn), "packetsLost": NSNumber(value: 0), "packetsReceived": NSNumber(value: received * 3)]),
            StatEntry(id: "OV", type: "outbound-rtp", timestamp: t, values: [
                "kind": "video", "frameWidth": NSNumber(value: 1280), "frameHeight": NSNumber(value: 720), "framesPerSecond": NSNumber(value: 24),
                "codecId": "CO2", "bytesSent": NSNumber(value: bytesIn * 2)]),
        ]
    }

    func testReadingAStatsReport() {
        var reader = CallStatsReader()
        let first = reader.read(report(at: 1_000_000, bytesIn: 100_000, lost: 0, received: 100))
        XCTAssertEqual(first.rttMs ?? 0, 42, accuracy: 0.001)
        XCTAssertEqual(first.jitterMs ?? 0, 4, accuracy: 0.001)
        XCTAssertEqual(first.path, .lan)
        XCTAssertEqual(first.transport, "udp")
        XCTAssertEqual(first.audioCodec, "Opus")
        XCTAssertEqual(first.videoIn?.width, 640)
        XCTAssertEqual(first.videoIn?.codec, "VP8")
        XCTAssertEqual(first.videoOut?.height, 720)
        XCTAssertEqual(first.videoIn?.bitrate, 0, "no rate before a second reading")
        XCTAssertEqual(first.availableOutgoing, 2_500_000)

        // One second later: 125 kB more video, 10 of 110 audio packets lost (the video lost none of 330).
        let second = reader.read(report(at: 2_000_000, bytesIn: 225_000, lost: 10, received: 200))
        XCTAssertEqual(second.videoIn?.bitrate ?? 0, 1_000_000, accuracy: 1)
        XCTAssertEqual(second.videoOut?.bitrate ?? 0, 2_000_000, accuracy: 1)
        XCTAssertEqual(second.audioIn, 100_000, accuracy: 1)
        XCTAssertEqual(second.lossPercent ?? -1, 10.0 / (10 + 100 + 300) * 100, accuracy: 0.001)
        XCTAssertEqual(second.grade, .fair)
    }

    func testConnectionPaths() {
        XCTAssertEqual(CallStatsReader.path(localType: "host", remoteType: "host", localAddress: nil, remoteAddress: nil), .lan)
        XCTAssertEqual(CallStatsReader.path(localType: "relay", remoteType: "host", localAddress: nil, remoteAddress: nil), .relay)
        XCTAssertEqual(CallStatsReader.path(localType: "host", remoteType: "relay", localAddress: nil, remoteAddress: nil), .relay)
        XCTAssertEqual(CallStatsReader.path(localType: "srflx", remoteType: "srflx", localAddress: "86.1.2.3", remoteAddress: "93.4.5.6"), .internet)
        XCTAssertEqual(CallStatsReader.path(localType: "host", remoteType: "prflx", localAddress: "10.0.0.2", remoteAddress: "10.0.0.3"), .lan)
        XCTAssertEqual(CallStatsReader.path(localType: "host", remoteType: "prflx", localAddress: "10.0.0.2", remoteAddress: "93.4.5.6"), .internet)
        XCTAssertTrue(CallStatsReader.isPrivate("172.20.1.1"))
        XCTAssertFalse(CallStatsReader.isPrivate("172.40.1.1"))
    }

    // MARK: The control bar (1.5 fix)

    func testControlBarFitsTheSmallestWindow() {
        // 820 points with subtitles: the ⓘ and full-screen buttons used to fall off the edge.
        let small = ControlBarLayout(width: 820, subtitles: true)
        XCTAssertLessThanOrEqual(small.needed(subtitles: true), 820)
        XCTAssertTrue(small.compactVolume)
        XCTAssertFalse(small.skips)
        // The default window keeps everything.
        XCTAssertEqual(ControlBarLayout(width: 1180, subtitles: true), ControlBarLayout(compactVolume: false, skips: true, bubbleToggle: true))
        // Wider means never fewer buttons.
        var last = ControlBarLayout.options.count
        for w in stride(from: 600, through: 1400, by: 20) {
            let index = ControlBarLayout.options.firstIndex(of: ControlBarLayout(width: CGFloat(w), subtitles: true)) ?? 99
            if w > 600 { XCTAssertLessThanOrEqual(index, last) }
            last = index
        }
    }
}
