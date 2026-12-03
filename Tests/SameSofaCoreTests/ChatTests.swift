import Foundation
import XCTest
@testable import SameSofaCore

/// A fake GIF of `size` bytes (a real GIF header, then noise) with the given picture size.
func fakeGif(size: Int, width: Int = 320, height: Int = 240, seed: UInt8 = 1) -> Data {
    var d = Data("GIF89a".utf8)
    d.append(contentsOf: [UInt8(width & 0xff), UInt8(width >> 8), UInt8(height & 0xff), UInt8(height >> 8)])
    var x = seed
    while d.count < size { x = x &* 31 &+ 7; d.append(x) }
    return d.prefix(size)
}

final class ChatProtocolTests: XCTestCase {
    func testChatMessagesRoundTrip() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let gif = ChatGifInfo(bytes: 70_000, parts: 3, sha256: String(repeating: "a", count: 64), aspect: 1.5, source: "media.giphy.com")
        let messages: [ControlMessage] = [
            .chatHello(ChatFeatures()),
            .chat(ChatMessage(id: "m1", text: "hello you 💕", sentAt: date)),
            .chat(ChatMessage(id: "m2", gif: gif, sentAt: date)),
            .chat(ChatMessage(id: "m3", link: "https://example.com/x", sentAt: date)),
            .chatGifPart(id: "m2", index: 2, data: Data([1, 2, 3, 255])),
            .chatTyping(true),
            .chatTyping(false),
        ]
        for m in messages {
            XCTAssertEqual(ControlMessage.decode(m.encoded()), m, "\(m)")
        }
    }

    /// How a copy that doesn't know a message deals with it (1.5.3 and chat, this copy and whatever comes after 1.6):
    /// decode gives nil and the channel drops it; nothing throws or crashes.
    func testUnknownMessagesAreIgnored() {
        let unknown = [
            #"{"chatSticker":{"id":"x","pack":"cats"}}"#,
            #"{"somethingFrom2030":{}}"#,
            #"{"chat":{"_0":{"nope":1}}}"#,          // a chat message without an id
            #"{"chatGifPart":{"id":"x"}}"#,           // missing fields
            #"{}"#, #"[]"#, #"not json"#, "",
        ]
        for text in unknown {
            XCTAssertNil(ControlMessage.decode(Data(text.utf8)), text)
        }
        // A newer partner's chat message with extra fields still reads.
        let newer = #"{"chat":{"_0":{"id":"m9","text":"hi","sentAt":0,"mood":"sleepy","gif":{"weird":true}}}}"#
        guard case .chat(let m)? = ControlMessage.decode(Data(newer.utf8)) else { return XCTFail("newer chat message should decode") }
        XCTAssertEqual(m.text, "hi")
        XCTAssertNil(m.gif, "an unreadable GIF description is left out, not fatal")
        // A newer partner's hello with more in it still reads.
        let hello = #"{"chatHello":{"_0":{"version":7,"stickers":true}}}"#
        XCTAssertEqual(ControlMessage.decode(Data(hello.utf8)), .chatHello(ChatFeatures(version: 7, gifMaxBytes: nil)))
    }

    /// Adding the chat cases must not change how older messages look on the wire (1.5.3 reads them).
    func testOlderMessagesKeepTheirShape() throws {
        let reaction = String(decoding: ControlMessage.reaction(emoji: "❤️").encoded(), as: UTF8.self)
        XCTAssertEqual(reaction, #"{"reaction":{"emoji":"❤️"}}"#)
        let line = try JSONSerialization.jsonObject(with: ControlMessage.notesState(NotesState(on: true, available: true)).encoded()) as? [String: Any]
        XCTAssertNotNil(line?["notesState"])
        XCTAssertEqual(ControlMessage.protocolVersion, 3, "chat is optional: the protocol version stays")
    }

    func testGifPartFitsAnyDataChannel() {
        let part = Data(repeating: 0xAB, count: ChatLimits.gifPartBytes)
        let encoded = ControlMessage.chatGifPart(id: UUID().uuidString, index: 63, data: part).encoded()
        XCTAssertLessThan(encoded.count, 64 * 1024, "a part must fit the smallest maximum message size WebRTC peers agree on")
        XCTAssertEqual(ChatLimits.gifMaxParts, 64)
    }

    func testSanitizing() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertNil(ChatMessage(id: "a", text: "   \n ").sanitized(now: now), "nothing to show")
        XCTAssertNil(ChatMessage(id: "", text: "hi").sanitized(now: now))
        XCTAssertNil(ChatMessage(id: String(repeating: "x", count: 65), text: "hi").sanitized(now: now))
        let long = ChatMessage(id: "a", text: String(repeating: "é", count: 5000), sentAt: now.addingTimeInterval(3600)).sanitized(now: now)
        XCTAssertEqual(long?.text?.count, ChatLimits.textMax)
        XCTAssertEqual(long?.sentAt, now, "never from the future")
        XCTAssertNil(ChatMessage(id: "a", link: "javascript:alert(1)").sanitized(now: now), "only web links")
        XCTAssertNil(ChatMessage(id: "a", link: "file:///etc/passwd").sanitized(now: now))
        XCTAssertEqual(ChatMessage(id: "a", link: "https://example.com/a").sanitized(now: now)?.link, "https://example.com/a")
        let hash = String(repeating: "0", count: 64)
        XCTAssertNil(ChatMessage(id: "a", gif: ChatGifInfo(bytes: 3_000_000, parts: 92, sha256: hash)).sanitized(now: now), "too big")
        XCTAssertNil(ChatMessage(id: "a", gif: ChatGifInfo(bytes: 70_000, parts: 2, sha256: hash)).sanitized(now: now), "parts don't add up")
        let ok = ChatMessage(id: "a", gif: ChatGifInfo(bytes: 70_000, parts: 3, sha256: hash, aspect: 99)).sanitized(now: now)
        XCTAssertNotNil(ok?.gif)
        XCTAssertNil(ok?.gif?.aspect, "a silly shape is dropped")
    }

    func testInputParsing() {
        XCTAssertEqual(ChatInput.parse("  "), .empty)
        XCTAssertEqual(ChatInput.parse(" hi there "), .text("hi there"))
        XCTAssertEqual(ChatInput.parse("https://example.com/cat.gif"), .link(URL(string: "https://example.com/cat.gif")!))
        XCTAssertEqual(ChatInput.parse("look https://example.com"), .text("look https://example.com"), "words with a link stay words")
        XCTAssertEqual(ChatInput.parse("ftp://example.com/a.gif"), .text("ftp://example.com/a.gif"))
        let page = URL(string: "https://giphy.com/gifs/cat-cute-kitten-JIX9t2j0ZTN9S")!
        XCTAssertEqual(ChatInput.gifURL(for: page).absoluteString, "https://media.giphy.com/media/JIX9t2j0ZTN9S/giphy.gif")
        XCTAssertTrue(ChatInput.looksLikeGif(page))
        XCTAssertTrue(ChatInput.looksLikeGif(URL(string: "https://example.com/a/b.GIF")!))
        XCTAssertFalse(ChatInput.looksLikeGif(URL(string: "https://example.com/film")!))
        let other = URL(string: "https://example.com/x.gif")!
        XCTAssertEqual(ChatInput.gifURL(for: other), other)
    }

    func testGifData() {
        let gif = fakeGif(size: 100_000, width: 480, height: 270)
        XCTAssertTrue(GifData.isGIF(gif))
        XCTAssertFalse(GifData.isGIF(Data("PNG not gif".utf8)))
        XCTAssertFalse(GifData.isGIF(Data("GIF".utf8)))
        XCTAssertEqual(GifData.aspect(gif)!, 480.0 / 270.0, accuracy: 1e-9)
        XCTAssertNil(GifData.problem(gif))
        XCTAssertNotNil(GifData.problem(Data(repeating: 1, count: 10)))
        XCTAssertNotNil(GifData.problem(fakeGif(size: ChatLimits.gifMaxBytes + 1)))
        let parts = GifData.parts(gif)
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(parts.reduce(Data(), +), gif)
        XCTAssertEqual(ChatGifInfo.describing(gif).parts, 4)
        XCTAssertEqual(GifData.sha256(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

final class GifAssemblerTests: XCTestCase {
    func testPartsInAnyOrderMakeTheGif() {
        let gif = fakeGif(size: 200_000)
        let info = ChatGifInfo.describing(gif)
        var a = GifAssembler()
        XCTAssertTrue(a.expect(id: "g", info: info))
        let parts = Array(GifData.parts(gif).enumerated()).reversed()
        var result: GifAssembler.Outcome = .ignored
        for (i, p) in parts {
            result = a.add(id: "g", index: i, data: p)
            if i == parts.first!.offset { XCTAssertEqual(result, .progress(Double(p.count) / Double(gif.count))) }
            XCTAssertEqual(a.add(id: "g", index: i, data: p) == .ignored || result == .done(gif), true, "a repeat is ignored")
        }
        XCTAssertEqual(result, .done(gif))
        XCTAssertEqual(a.inFlight, 0)
        XCTAssertEqual(a.add(id: "g", index: 0, data: Data([1])), .ignored, "nothing left to add to")
    }

    func testDamageIsRefused() {
        let gif = fakeGif(size: 40_000)
        var a = GifAssembler()
        XCTAssertTrue(a.expect(id: "g", info: ChatGifInfo.describing(gif)))
        let parts = GifData.parts(gif)
        XCTAssertEqual(a.add(id: "g", index: 1, data: Data(repeating: 0, count: 10)), .failed("A part of the GIF had the wrong size"))
        XCTAssertEqual(a.inFlight, 0, "a bad part ends that GIF")

        XCTAssertTrue(a.expect(id: "h", info: ChatGifInfo.describing(gif)))
        XCTAssertEqual(a.add(id: "h", index: 5, data: parts[0]), .failed("A part of the GIF didn't fit"))

        XCTAssertTrue(a.expect(id: "i", info: ChatGifInfo.describing(gif)))
        var bad = parts[1]
        bad[bad.startIndex] ^= 0xff
        _ = a.add(id: "i", index: 0, data: parts[0])
        XCTAssertEqual(a.add(id: "i", index: 1, data: bad), .failed("The GIF arrived damaged"))

        let notGif = Data(repeating: 7, count: 1000)
        XCTAssertTrue(a.expect(id: "j", info: ChatGifInfo.describing(notGif)))
        XCTAssertEqual(a.add(id: "j", index: 0, data: notGif), .failed("That wasn't a GIF"))
    }

    func testLimits() {
        var a = GifAssembler()
        let hash = String(repeating: "0", count: 64)
        XCTAssertFalse(a.expect(id: "big", info: ChatGifInfo(bytes: ChatLimits.gifMaxBytes + 1, parts: 65, sha256: hash)))
        XCTAssertFalse(a.expect(id: "odd", info: ChatGifInfo(bytes: 100, parts: 2, sha256: hash)))
        for i in 0..<ChatLimits.gifsInFlight {
            XCTAssertTrue(a.expect(id: "g\(i)", info: ChatGifInfo(bytes: 100, parts: 1, sha256: hash)))
        }
        XCTAssertFalse(a.expect(id: "one-too-many", info: ChatGifInfo(bytes: 100, parts: 1, sha256: hash)))
        XCTAssertEqual(a.add(id: "unknown", index: 0, data: Data([1])), .ignored)
    }

    func testStalledGifsAreGivenUp() {
        let start = Date(timeIntervalSince1970: 0)
        let gif = fakeGif(size: 70_000)
        var a = GifAssembler()
        XCTAssertTrue(a.expect(id: "slow", info: ChatGifInfo.describing(gif), now: start))
        _ = a.add(id: "slow", index: 0, data: GifData.parts(gif)[0], now: start.addingTimeInterval(20))
        XCTAssertEqual(a.dropStalled(now: start.addingTimeInterval(45)), [], "it was heard from 25 s ago")
        XCTAssertEqual(a.dropStalled(now: start.addingTimeInterval(51)), ["slow"])
        XCTAssertTrue(a.expect(id: "x", info: ChatGifInfo.describing(gif)))
        XCTAssertEqual(a.reset(), ["x"])
        XCTAssertEqual(a.inFlight, 0)
    }
}

final class ChatLogTests: XCTestCase {
    func testUnreadAndOpening() {
        var log = ChatLog()
        log.add(ChatEntry(message: ChatMessage(id: "1", text: "hi"), fromPartner: true))
        log.add(ChatEntry(message: ChatMessage(id: "2", text: "you there?"), fromPartner: true))
        log.add(ChatEntry(message: ChatMessage(id: "3", text: "yes"), fromPartner: false))
        XCTAssertEqual(log.unread, 2, "my own messages are never unread")
        XCTAssertFalse(log.add(ChatEntry(message: ChatMessage(id: "1", text: "hi"), fromPartner: true)), "a repeat isn't added")
        XCTAssertEqual(log.unread, 2)
        log.isOpen = true
        XCTAssertEqual(log.unread, 0)
        log.add(ChatEntry(message: ChatMessage(id: "4", text: "😘"), fromPartner: true))
        XCTAssertEqual(log.unread, 0, "read as it arrives while open")
        log.isOpen = false
        log.add(ChatEntry(message: ChatMessage(id: "5", text: "Spark"), fromPartner: false, isSystem: true, isAI: true))
        XCTAssertEqual(log.unread, 0)
        XCTAssertEqual(log.lastFromPartner?.id, "4")
        log.remove("5")
        XCTAssertNil(log.entry("5"))
    }

    func testTyping() {
        let t0 = Date(timeIntervalSince1970: 100)
        var log = ChatLog()
        XCTAssertFalse(log.partnerIsTyping(now: t0))
        log.partnerTyping(true, now: t0)
        XCTAssertTrue(log.partnerIsTyping(now: t0.addingTimeInterval(5)))
        XCTAssertFalse(log.partnerIsTyping(now: t0.addingTimeInterval(7)), "goes away by itself")
        log.partnerTyping(true, now: t0)
        log.add(ChatEntry(message: ChatMessage(id: "1", text: "hi"), fromPartner: true))
        XCTAssertFalse(log.partnerIsTyping(now: t0), "the message came")
        log.partnerTyping(true, now: t0)
        log.partnerTyping(false, now: t0)
        XCTAssertFalse(log.partnerIsTyping(now: t0))
    }

    func testOnlyTheNewestGifsAreKept() {
        var log = ChatLog()
        for i in 0..<(ChatLimits.gifsKept + 5) {
            log.add(ChatEntry(message: ChatMessage(id: "\(i)", text: "g"), fromPartner: false, gif: .ready(fakeGif(size: 20))))
        }
        XCTAssertEqual(log.entries.first?.gif, .missing("GIF"))
        if case .ready = log.entries.last!.gif {} else { XCTFail("the newest stays") }
        let ready = log.entries.filter { if case .ready = $0.gif { return true }; return false }.count
        XCTAssertEqual(ready, ChatLimits.gifsKept)
        for i in 0..<ChatLimits.logMax { log.add(ChatEntry(message: ChatMessage(id: "t\(i)", text: "x"), fromPartner: false)) }
        XCTAssertEqual(log.entries.count, ChatLimits.logMax)
    }

    func testTypingSignal() {
        let t0 = Date(timeIntervalSince1970: 0)
        var s = TypingSignal()
        XCTAssertEqual(s.changed("h", now: t0), true)
        XCTAssertNil(s.changed("he", now: t0.addingTimeInterval(1)))
        XCTAssertNil(s.changed("hel", now: t0.addingTimeInterval(2.9)))
        XCTAssertEqual(s.changed("hell", now: t0.addingTimeInterval(3.1)), true, "said again every few seconds")
        XCTAssertEqual(s.changed("  ", now: t0.addingTimeInterval(4)), false, "emptied")
        XCTAssertNil(s.changed("", now: t0.addingTimeInterval(5)))
        XCTAssertNil(s.stopped())
        XCTAssertEqual(s.changed("x", now: t0.addingTimeInterval(6)), true)
        XCTAssertEqual(s.stopped(), false)
    }

    func testBurstCap() {
        let t0 = Date(timeIntervalSince1970: 0)
        var b = ChatBurst()
        for i in 0..<ChatLimits.burstMax { XCTAssertTrue(b.allow(now: t0.addingTimeInterval(Double(i) * 0.1)), "\(i)") }
        XCTAssertFalse(b.allow(now: t0.addingTimeInterval(3)))
        XCTAssertTrue(b.allow(now: t0.addingTimeInterval(11)))
    }

    func testTimeLabels() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Dublin")!
        let locale = Locale(identifier: "en_IE")
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 21, minute: 30))!
        let earlier = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 21, minute: 4))!
        XCTAssertEqual(ChatTime.label(earlier, now: now, calendar: cal, locale: locale), "21:04")
        let tuesday = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 20, minute: 15))!
        XCTAssertTrue(ChatTime.label(tuesday, now: now, calendar: cal, locale: locale).contains("Tue"))
        let old = cal.date(from: DateComponents(year: 2026, month: 10, day: 9, hour: 20, minute: 15))!
        XCTAssertTrue(ChatTime.label(old, now: now, calendar: cal, locale: locale).contains("Oct"))
    }
}

final class SparkTests: XCTestCase {
    func testFilmTitles() {
        XCTAssertEqual(FilmTitle.clean("The.Grand.Budapest.Hotel.2014.1080p.BluRay.x264.mkv"), "The Grand Budapest Hotel (2014)")
        XCTAssertEqual(FilmTitle.clean("Amelie (2001) [1080p] [YTS.MX].mp4"), "Amelie (2001)")
        XCTAssertEqual(FilmTitle.clean("Evening Light.mp4"), "Evening Light")
        XCTAssertEqual(FilmTitle.clean("spider-man_into_the_spider-verse_2160p_hdr.mkv"), "spider-man into the spider-verse")
        XCTAssertEqual(FilmTitle.clean("Blade Runner 2049 (2017).mkv"), "Blade Runner 2049 (2017)")
        XCTAssertEqual(FilmTitle.clean("1917.2019.720p.mp4"), "1917 (2019)")
        XCTAssertNil(FilmTitle.clean("1080p.x264.mkv"))
        XCTAssertNil(FilmTitle.clean(""))
    }

    func testPrompts() {
        XCTAssertEqual(SparkPrompts.fallback(0), SparkPrompts.generic[0])
        XCTAssertEqual(SparkPrompts.fallback(SparkPrompts.generic.count + 1), SparkPrompts.generic[1])
        XCTAssertEqual(SparkPrompts.fallback(-1), SparkPrompts.generic.last)
        XCTAssertTrue(SparkPrompts.sparkPrompt(film: "Amelie (2001)", variety: 3).contains("\"Amelie (2001)\""))
        XCTAssertFalse(SparkPrompts.sparkPrompt(film: nil, variety: 3).contains("watching"))
        XCTAssertTrue(SparkPrompts.triviaPrompt(film: "Up").contains("\"Up\""))
        XCTAssertEqual(SparkPrompts.tidy("  \"What would you name our cat?\"\n "), "What would you name our cat?")
        XCTAssertEqual(SparkPrompts.tidy(String(repeating: "a", count: 300), limit: 10).count, 10)
        let notes = ConversationNotes(transcript: [TranscriptLine(speaker: .me, text: "I loved the boat scene", at: Date())], films: ["Up"])
        let p = SparkPrompts.eveningPrompt(notes: notes, partnerName: "Nyika")
        XCTAssertTrue(p.contains("Film: Up.") && p.contains("Me: I loved the boat scene"))
        var summed = notes
        summed.summary = "They laughed about balloons."
        XCTAssertTrue(SparkPrompts.eveningPrompt(notes: summed, partnerName: "Nyika").contains("balloons") )
        XCTAssertFalse(SparkPrompts.eveningPrompt(notes: summed, partnerName: "Nyika").contains("boat"), "the summary is enough")
    }

    func testEveningLineIsKeptAndOptional() throws {
        var notes = ConversationNotes(summary: "A cosy night.")
        notes.evening = "A cosy night of popcorn and giggles."
        let back = try JSONDecoder().decode(ConversationNotes.self, from: JSONEncoder().encode(notes))
        XCTAssertEqual(back.evening, notes.evening)
        let old = try JSONDecoder().decode(ConversationNotes.self, from: Data(#"{"transcript":[],"summary":"x"}"#.utf8))
        XCTAssertNil(old.evening, "notes from 1.5 read as before")
    }
}
