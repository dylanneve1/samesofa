@testable import SameSofaCore
import XCTest

/// 1.7: Sofa moments, the sofa diary, the film helpers' rules, the connection in words.
final class InsightsTests: XCTestCase {
    // MARK: Shared laughs on the film's timeline

    func testSharedLaughsNeedBothOfYou() {
        let mine = [100.0, 610, 2530, 4000]
        let partner = [102.5, 1500, 2528, 4009]
        // 100/102.5 and 2530/2528 are within 4 s; 4000/4009 isn't; 610 and 1500 are only one of you.
        XCTAssertEqual(SharedLaughs.match(mine: mine, partner: partner), [100, 2528])
        XCTAssertEqual(SharedLaughs.match(mine: mine, partner: []), [], "one person's laughs alone are never a shared moment")
        XCTAssertEqual(SharedLaughs.match(mine: [], partner: partner), [])
    }

    func testSharedLaughsCloseTogetherAreOneMoment() {
        let mine = [300.0, 305, 312, 400]
        let partner = [301.0, 306, 311, 399]
        XCTAssertEqual(SharedLaughs.match(mine: mine, partner: partner), [300, 399])
        // Order doesn't matter, odd numbers are ignored.
        XCTAssertEqual(SharedLaughs.match(mine: [400, .nan, 300], partner: [399, 301, .infinity]), [300, 399])
    }

    func testTimelineMarksAndRecapLines() {
        let recap = FilmRecap(film: "Evening Light", duration: 6000, sharedLaughs: [2530], playingSeconds: 5400, pausedSeconds: 600,
                              talkSeconds: 540, momentsOn: true)
        XCTAssertEqual(recap.laughFractions, [2530.0 / 6000])
        XCTAssertEqual(recap.lines, ["You both laughed at 42:10", "Paused for 10 min in all", "You chatted for about 10% of the film"])
        XCTAssertEqual(Timecode.text(2530), "42:10")
        XCTAssertEqual(Timecode.text(4210), "1:10:10")
        XCTAssertEqual(Timecode.list([10, 70, 3600]), "0:10, 1:10 and 1:00:00")
        // Without Sofa moments: no laughs and no chat line, only what is about the film.
        let plain = FilmRecap(film: "X", duration: 6000, playingSeconds: 5400, pausedSeconds: 10)
        XCTAssertEqual(plain.lines, ["Watched straight through, hardly a pause"])
        XCTAssertNil(plain.talkShare)
        // Two people talking at once can't make it more than the whole film.
        XCTAssertEqual(FilmRecap(film: "X", playingSeconds: 600, talkSeconds: 900, momentsOn: true).talkShare, 1)
        XCTAssertEqual(FilmRecap(film: "X", duration: 0, sharedLaughs: [5]).laughFractions, [], "no length, no marks")
    }

    func testLaughGate() {
        var gate = LaughGate(threshold: 0.6, gap: 6)
        // One loud reading isn't a laugh; two in a row are; more in the same laugh aren't a second one.
        XCTAssertFalse(gate.reading(confidence: 0.9, at: 0))
        XCTAssertFalse(gate.reading(confidence: 0.2, at: 0.75))
        XCTAssertFalse(gate.reading(confidence: 0.8, at: 1.5))
        XCTAssertTrue(gate.reading(confidence: 0.8, at: 2.25))
        XCTAssertFalse(gate.reading(confidence: 0.8, at: 3))
        XCTAssertFalse(gate.reading(confidence: 0.1, at: 3.75))
        // Within the gap: not counted again.
        XCTAssertFalse(gate.reading(confidence: 0.9, at: 4.5))
        XCTAssertFalse(gate.reading(confidence: 0.9, at: 5.25))
        XCTAssertFalse(gate.reading(confidence: 0.1, at: 6))
        XCTAssertFalse(gate.reading(confidence: 0.9, at: 9))
        XCTAssertTrue(gate.reading(confidence: 0.9, at: 9.75))
        XCTAssertFalse(gate.reading(confidence: .nan, at: 20))
    }

    func testTalkMeter() {
        var meter = TalkMeter()
        for _ in 0..<10 { meter.block(peak: 0.2, duration: 0.1) }     // 1 s of talk
        for _ in 0..<30 { meter.block(peak: 0.001, duration: 0.1) }   // 3 s quiet: only the 0.6 s hangover counts
        XCTAssertEqual(meter.seconds, 1.6, accuracy: 0.001)
        meter.block(peak: 0.5, duration: .nan)
        XCTAssertEqual(meter.seconds, 1.6, accuracy: 0.001)
    }

    // MARK: Consent: both or nothing, and either one stops it

    func testMomentsNeedBothAndEitherStops() {
        let yes = NotesState(on: true, available: true), no = NotesState(on: false, available: true)
        XCTAssertTrue(NotesState.active(mine: yes, partner: yes))
        XCTAssertFalse(NotesState.active(mine: yes, partner: nil), "an older partner that says nothing is a no")
        XCTAssertFalse(NotesState.active(mine: yes, partner: no), "the partner switching off stops it here")
        XCTAssertFalse(NotesState.active(mine: no, partner: yes), "switching off here stops it")
        XCTAssertFalse(NotesState.active(mine: yes, partner: NotesState(on: true, available: false)), "a Mac that can't listen on-device")
    }

    // MARK: Messages: new ones round-trip, older copies drop them

    func testMomentsMessages() throws {
        let messages: [ControlMessage] = [
            .momentsState(NotesState(on: true, available: true)),
            .laughMark(LaughMark(film: "Evening Light.mp4", at: 2530.5)),
            .momentsTally(film: "Evening Light.mp4", talkSeconds: 312),
        ]
        for m in messages { XCTAssertEqual(ControlMessage.decode(m.encoded()), m, "\(m)") }
        // What 1.6 makes of them: it doesn't know the case, so decode gives nil and the channel drops it.
        // (Simulated with a copy of the decoder that only knows the 1.6 cases.)
        for m in messages {
            XCTAssertNil(try? JSONDecoder().decode(OldControlMessage.self, from: m.encoded()), "a 1.6 copy must not understand \(m)")
        }
        XCTAssertNotNil(try? JSONDecoder().decode(OldControlMessage.self, from: ControlMessage.reaction(emoji: "❤️").encoded()))
        // And from a newer copy (1.8, say): laughs with more in them still read; unknown cases are dropped.
        let newer = #"{"laughMark":{"_0":{"film":"F","at":12,"loudness":"big"}}}"#
        XCTAssertEqual(ControlMessage.decode(Data(newer.utf8)), .laughMark(LaughMark(film: "F", at: 12)))
        XCTAssertNil(ControlMessage.decode(Data(#"{"momentsSticker":{"x":1}}"#.utf8)))
        XCTAssertNil(ControlMessage.decode(Data(#"{"laughMark":{"_0":{"film":"F"}}}"#.utf8)), "a laugh without a time is dropped")
    }

    /// The 1.6 shape of ControlMessage, for the "older copy" check above (only a few of its cases matter:
    /// anything it doesn't list it can't decode, exactly like the real 1.6 enum).
    enum OldControlMessage: Codable {
        case reaction(emoji: String)
        case notesState(NotesState)
        case noteLine(text: String, at: Date)
        case chatTyping(Bool)
    }

    // MARK: The film helpers' cut-off

    func testCatchUpNeverSeesPastTheResumePoint() {
        let lines = [
            FilmLine(start: 10, end: 12, text: "<i>Hello.</i>"),
            FilmLine(start: 10, end: 12, text: "Hello."),                 // repeated: once
            FilmLine(start: 599, end: 604, text: "- The ferry leaves at six."), // starts before: kept, cut at the point
            FilmLine(start: 600, end: 603, text: "She was the killer all along."),
            FilmLine(start: 900, end: 903, text: "The end."),
        ]
        let before = FilmLines.before(lines, resumePoint: 600)
        XCTAssertEqual(before.map(\.text), ["Hello.", "The ferry leaves at six."])
        XCTAssertEqual(before.last?.end, 600)
        XCTAssertFalse(FilmLines.transcript(before).contains("killer"))
        XCTAssertEqual(FilmLines.before(lines, resumePoint: 0), [])
        XCTAssertEqual(FilmLines.before(lines, resumePoint: .nan), [])
        // The transcript keeps the most recent end when it has to be short.
        let many = (0..<500).map { FilmLine(start: Double($0), end: Double($0) + 1, text: "Line \($0)") }
        let t = FilmLines.transcript(many, limit: 100)
        XCTAssertTrue(t.hasSuffix("Line 499"))
        XCTAssertLessThanOrEqual(t.count, 100)
    }

    func testLastWordsWindow() {
        let lines = [
            FilmLine(start: 100, end: 103, text: "Too early."),
            FilmLine(start: 118, end: 122, text: "Still on screen at the start of the window."),
            FilmLine(start: 130, end: 133, text: "Just said."),
            FilmLine(start: 140.5, end: 143, text: "Not yet said."),
        ]
        XCTAssertEqual(FilmLines.lastWords(lines, at: 140).map(\.text), ["Still on screen at the start of the window.", "Just said."])
        XCTAssertEqual(FilmLines.lastWords(lines, at: 5), [])
    }

    func testCatchUpOffer() {
        XCTAssertFalse(CatchUpOffer.shouldOffer(position: 60, duration: 6000), "the start of a film needs no catch-up")
        XCTAssertTrue(CatchUpOffer.shouldOffer(position: 2400, duration: 6000))
        XCTAssertFalse(CatchUpOffer.shouldOffer(position: 5950, duration: 6000), "nor its very end")
        XCTAssertTrue(CatchUpOffer.shouldOffer(position: 2400, duration: 0))
    }

    func testSubtitleSamples() {
        var sample = Data([0, 5]); sample.append(Data("Hi yo".utf8)); sample.append(Data([0, 0, 0, 12]))  // with a style box after
        XCTAssertEqual(FilmLines.tx3gText(sample), "Hi yo")
        XCTAssertEqual(FilmLines.tx3gText(Data([0, 0])), "")
        XCTAssertNil(FilmLines.tx3gText(Data([0, 9, 65])), "a length past the end is refused")
        XCTAssertNil(FilmLines.tx3gText(Data([1])))
        var utf16 = Data([0, 6, 0xFE, 0xFF]); utf16.append("Hé".data(using: .utf16BigEndian)!)
        XCTAssertEqual(FilmLines.tx3gText(utf16), "Hé")
        XCTAssertEqual(FilmLines.clean("{\\an8}<b>- Run!</b>\\NNow."), "Run! Now.")
        let srt = "1\n00:00:01,000 --> 00:00:02,500\nHello\nthere\n\n2\n00:01:00,000 --> 00:01:01,000\n<i>Bye</i>\n"
        XCTAssertEqual(FilmLines.parseSRT(srt), [FilmLine(start: 1, end: 2.5, text: "Hello there"), FilmLine(start: 60, end: 61, text: "Bye")])
    }

    // MARK: On-device only

    func testRecognitionFailsClosedWithoutOnDevice() {
        XCTAssertThrowsError(try OnDeviceRule.check(supportsOnDevice: false, authorized: true)) { error in
            XCTAssertEqual(error as? OnDeviceRule.Refusal, .notOnDevice)
        }
        XCTAssertThrowsError(try OnDeviceRule.check(supportsOnDevice: true, authorized: false)) { error in
            XCTAssertEqual(error as? OnDeviceRule.Refusal, .notAllowed)
        }
        XCTAssertNoThrow(try OnDeviceRule.check(supportsOnDevice: true, authorized: true))
    }

    // MARK: The sofa diary in the stats file

    private func tempStore() -> (SofaStatsStore, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("insights-\(UUID().uuidString)/stats.json")
        return (SofaStatsStore(url: url), url)
    }

    func testRecapsAreKeptAndOneButtonDeletesEverything() throws {
        let (store, url) = tempStore()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        var a = SessionRecord(start: start, end: start.addingTimeInterval(7200), partnerName: "Nyika",
                              films: [FilmWatch(title: "Evening Light", watchedSeconds: 5000, furthest: 6000, duration: 6200)])
        a.recaps = [FilmRecap(film: "Evening Light", duration: 6200, sharedLaughs: [2530], playingSeconds: 5000, pausedSeconds: 300,
                              talkSeconds: 400, momentsOn: true, keptQuotes: [KeptQuote(text: "Marmalade forever", speaker: .partner)])]
        a.conversation = ConversationNotes(transcript: [TranscriptLine(speaker: .partner, text: "Marmalade forever", at: start)], summary: "Toast talk.")
        a.drops = [DropRecord(at: start.addingTimeInterval(60), seconds: 3)]
        store.add(a)
        var b = SessionRecord(start: start.addingTimeInterval(86400), end: start.addingTimeInterval(90000))
        b.recaps = [FilmRecap(film: "Kites", duration: 5000, playingSeconds: 4000)]
        store.add(b)

        let reread = SofaStatsStore(url: url)
        XCTAssertEqual(reread.sessions.first?.recaps, a.recaps)
        XCTAssertEqual(reread.sessions.first?.drops, a.drops)
        XCTAssertTrue(reread.hasInsights)

        // One entry.
        reread.deleteRecaps(of: b.id)
        XCTAssertEqual(SofaStatsStore(url: url).sessions.last?.recaps, [])
        // Everything, with one button: no recap, quote or note is left in the file; the evenings stay.
        reread.deleteAllInsights()
        let text = try String(contentsOf: url, encoding: .utf8)
        for word in ["Marmalade", "Toast", "sharedLaughs", "keptQuotes", "recaps", "transcript"] {
            XCTAssertFalse(text.contains(word), "\(word) is still in the file")
        }
        let after = SofaStatsStore(url: url)
        XCTAssertEqual(after.sessions.count, 2)
        XCTAssertFalse(after.hasInsights)
        XCTAssertEqual(after.sessions.first?.films.first?.title, "Evening Light")
    }

    func testOlderFilesAndOlderReadersStillWork() throws {
        // A 1.6 file (no recaps, no drops) reads as before.
        let old = #"{"version":1,"sessions":[{"start":"2026-11-29T20:15:03.250Z","end":"2026-11-29T22:15:03.250Z","reconnects":1}]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = SofaStatsStore.dateDecoding
        let file = try decoder.decode(SofaStatsFile.self, from: Data(old.utf8))
        XCTAssertEqual(file.sessions.first?.recaps, [])
        XCTAssertNil(file.sessions.first?.drops)
        // An evening without recaps is written without the key, so 1.6 sees exactly what it used to.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = SofaStatsStore.dateEncoding
        let plain = String(decoding: try encoder.encode(SessionRecord(start: Date(), end: Date())), as: UTF8.self)
        XCTAssertFalse(plain.contains("recaps"))
        XCTAssertFalse(plain.contains("drops"))
        // A damaged recap doesn't cost the evening.
        let damaged = #"{"version":1,"sessions":[{"start":"2026-11-29T20:15:03Z","recaps":[{"film":7,"sharedLaughs":"x"}]}]}"#
        let d = try decoder.decode(SofaStatsFile.self, from: Data(damaged.utf8))
        XCTAssertEqual(d.sessions.count, 1)
        XCTAssertEqual(d.sessions.first?.recaps.first?.film, "A film")
    }

    func testQuoteCandidates() {
        let t = Date()
        let notes = ConversationNotes(transcript: [TranscriptLine(speaker: .partner, text: "That bit with the lighthouse was so lovely.", at: t)],
                                      moments: ["\"That bit with the lighthouse was so lovely.\"", "We should go to Paris"])
        let q = QuoteCandidates.from(notes)
        XCTAssertEqual(q.map(\.text), ["That bit with the lighthouse was so lovely.", "We should go to Paris"])
        XCTAssertEqual(q.map(\.speaker), [.partner, .unknown])
        XCTAssertEqual(QuoteCandidates.from(nil), [], "no notes (one of you said no): nothing to quote")
        // "Me: …" / "Sam: …" written by the model: the name goes, who said it stays.
        let named = QuoteCandidates.from(ConversationNotes(moments: ["Me: Who do you think Tom really is?", "Sam: Let's book a ferry"]))
        XCTAssertEqual(named.map(\.text), ["Who do you think Tom really is?", "Let's book a ferry"])
        XCTAssertEqual(named.map(\.speaker), [.me, .partner])
        let long = ConversationNotes(transcript: (0..<20).map { TranscriptLine(speaker: $0 % 2 == 0 ? .me : .partner, text: "A line long enough to quote, number \($0)", at: t) })
        XCTAssertEqual(QuoteCandidates.from(long).count, 4)
    }

    // MARK: The connection in words

    func testConnectionStory() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Dublin")!
        let start = ISO8601DateFormatter().date(from: "2026-12-08T20:00:00Z")!
        var r = SessionRecord(start: start, end: start.addingTimeInterval(7200), reconnects: 2)
        r.drops = [DropRecord(at: start.addingTimeInterval(14 * 60), seconds: 4), DropRecord(at: start.addingTimeInterval(40 * 60), seconds: 6)]
        for _ in 0..<10 { r.quality.add(rttMs: 34, lossPercent: 0, jitterMs: 2, path: .internet) }
        let s = ConnectionStory.sentences(r, calendar: cal)
        XCTAssertEqual(s[0], "The call dropped twice (at 20:14 and 20:40) and was back within 6 s each time.")
        XCTAssertEqual(s[1], "Sound and picture took 34 ms on average to go there and back; almost nothing was lost on the way.")
        XCTAssertTrue(s[2].contains("straight across the internet"))
        // A smooth call, and an older record with no drop times.
        var smooth = SessionRecord(start: start, end: start)
        smooth.quality.add(rttMs: 20, lossPercent: 3, jitterMs: 1, path: .relay)
        let t = ConnectionStory.sentences(smooth, calendar: cal)
        XCTAssertEqual(t[0], "The call never dropped.")
        XCTAssertTrue(t[1].contains("3.0% of packets were lost"))
        XCTAssertTrue(t[2].contains("relay server"))
        let older = SessionRecord(start: start, end: start, reconnects: 1)
        XCTAssertEqual(ConnectionStory.sentences(older, calendar: cal).first, "The call dropped once.")
        // Nothing about the people: no names, no "you talked".
        let all = (s + t).joined(separator: " ").lowercased()
        XCTAssertFalse(all.contains("talk"))
    }
}
