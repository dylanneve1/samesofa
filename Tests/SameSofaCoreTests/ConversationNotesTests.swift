import XCTest
@testable import SameSofaCore

/// Conversation notes (1.5): both must agree; kept with the evening; deletable; local topics.
final class ConversationNotesTests: XCTestCase {
    func testNotesRunOnlyWithBothYesesAndBothMacsAble() {
        let yes = NotesState(on: true, available: true)
        XCTAssertTrue(NotesState.active(mine: yes, partner: yes))
        XCTAssertFalse(NotesState.active(mine: yes, partner: nil), "a partner that said nothing (older SameSofa) is a no")
        XCTAssertFalse(NotesState.active(mine: yes, partner: NotesState(on: false, available: true)))
        XCTAssertFalse(NotesState.active(mine: NotesState(on: false, available: true), partner: yes))
        XCTAssertFalse(NotesState.active(mine: yes, partner: NotesState(on: true, available: false)), "no cloud fallback on either side")
        XCTAssertFalse(NotesState.active(mine: NotesState(on: true, available: false), partner: yes))
        XCTAssertNil(NotesState.reason(mine: yes, partner: yes, partnerName: "Sam"))
        XCTAssertEqual(NotesState.reason(mine: yes, partner: NotesState(on: false, available: true), partnerName: "Sam"),
                       "Sam hasn't switched conversation notes on")
    }

    func testNotesStateTravelsAndOlderAppsCanIgnoreIt() throws {
        let message = ControlMessage.notesState(NotesState(on: true, available: true))
        XCTAssertEqual(ControlMessage.decode(message.encoded()), message)
        let line = ControlMessage.noteLine(text: "Let's watch Kites next week", at: Date(timeIntervalSinceReferenceDate: 1000))
        XCTAssertEqual(ControlMessage.decode(line.encoded()), line)
    }

    func testNotesAreKeptWithTheEveningAndCanBeDeleted() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("stats.json")
        let store = SofaStatsStore(url: url)
        let t = Date(timeIntervalSince1970: 1_790_000_000)
        let notes = ConversationNotes(transcript: [TranscriptLine(speaker: .me, text: "I'll book the cinema", at: t),
                                                   TranscriptLine(speaker: .partner, text: "Yes please", at: t.addingTimeInterval(4))],
                                      films: ["Kites"])
        let a = SessionRecord(start: t, end: t.addingTimeInterval(3600), partnerName: "Sam", conversation: notes)
        let b = SessionRecord(start: t.addingTimeInterval(86400), end: t.addingTimeInterval(90000), conversation: notes)
        store.add(a)
        store.add(b)
        var summed = a
        summed.conversation?.summary = "You planned a cinema trip."
        summed.conversation?.todos = ["Me: book the cinema"]
        store.update(summed)
        let again = SofaStatsStore(url: url)
        XCTAssertEqual(again.sessions[0].conversation?.summary, "You planned a cinema trip.")
        XCTAssertEqual(again.sessions[0].conversation?.transcript.count, 2)
        XCTAssertEqual(again.sessions[0].conversation?.transcriptText(partnerName: "Sam"), "Me: I'll book the cinema\nSam: Yes please")

        again.deleteNotes(of: a.id)
        XCTAssertNil(SofaStatsStore(url: url).sessions[0].conversation)
        XCTAssertNotNil(SofaStatsStore(url: url).sessions[1].conversation)
        XCTAssertEqual(SofaStatsStore(url: url).sessions[0].duration, 3600, "the rest of the evening stays")
        again.deleteAllNotes()
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("cinema"), "no trace of the words is left in the file")
        XCTAssertEqual(SofaStatsStore(url: url).sessions.count, 2)
    }

    func testTopWordsSkipsLittleWords() {
        let words = TopicAnalysis.topWords(in: ["We should go to Lisbon in the spring", "Lisbon in spring, yes, and the trams",
                                                "I think the trams in Lisbon are great"])
        XCTAssertEqual(words.first?.word, "lisbon")
        XCTAssertEqual(words.first?.count, 3)
        XCTAssertTrue(words.contains { $0.word == "trams" && $0.count == 2 })
        XCTAssertFalse(words.contains { ["the", "in", "think", "should"].contains($0.word) })
    }

    func testTopicsByMonth() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let oct = cal.date(from: DateComponents(year: 2026, month: 10, day: 3, hour: 20))!
        let nov = cal.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 20))!
        func line(_ s: String) -> TranscriptLine { TranscriptLine(speaker: .me, text: s, at: oct) }
        let sessions = [
            SessionRecord(start: oct, end: oct, conversation: ConversationNotes(transcript: [line("the garden needs tomatoes"), line("tomatoes again")])),
            SessionRecord(start: nov, end: nov, conversation: ConversationNotes(topics: ["Christmas plans", "Work"])),
            SessionRecord(start: nov, end: nov, conversation: ConversationNotes(topics: ["christmas plans"])),
            SessionRecord(start: nov, end: nov),   // no notes: not counted
        ]
        let months = TopicAnalysis.byMonth(sessions, calendar: cal)
        XCTAssertEqual(months.count, 2)
        XCTAssertEqual(months[0].topics.first, "tomatoes")
        XCTAssertEqual(months[1].topics.first, "Christmas plans", "as the summary wrote it")
        XCTAssertEqual(months[1].topics.count, 2)
    }
}
