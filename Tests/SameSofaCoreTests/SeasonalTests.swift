import Foundation
import XCTest
@testable import SameSofaCore

final class SeasonalThemeTests: XCTestCase {
    private func calendar(_ zone: String = "Europe/Dublin") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, in cal: Calendar) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testSeasonIsFirstOfDecemberToSixthOfJanuaryInclusive() {
        let cal = calendar()
        // The edges, to the minute, across the year boundary.
        XCTAssertFalse(SeasonalTheme.isSeason(date(2026, 11, 30, 23, 59, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isSeason(date(2026, 12, 1, 0, 0, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isSeason(date(2026, 12, 8, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isSeason(date(2026, 12, 25, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isSeason(date(2026, 12, 31, 23, 59, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isSeason(date(2027, 1, 1, 0, 0, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isSeason(date(2027, 1, 6, 23, 59, in: cal), calendar: cal))
        XCTAssertFalse(SeasonalTheme.isSeason(date(2027, 1, 7, 0, 0, in: cal), calendar: cal))
        // Every day of a year: exactly 31 + 6 days are in season.
        var day = date(2027, 1, 1, in: cal), count = 0
        for _ in 0..<365 {
            if SeasonalTheme.isSeason(day, calendar: cal) { count += 1 }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        XCTAssertEqual(count, 37)
        // A leap year changes nothing.
        XCTAssertFalse(SeasonalTheme.isSeason(date(2028, 2, 29, in: cal), calendar: cal))
    }

    func testSeasonFollowsTheMacsLocalDate() {
        // 23:30 on 30 November in Dublin is already 1 December in Tokyo, and the other way round on 6/7 January.
        let instant = date(2026, 11, 30, 23, 30, in: calendar("Europe/Dublin"))
        XCTAssertFalse(SeasonalTheme.isSeason(instant, calendar: calendar("Europe/Dublin")))
        XCTAssertTrue(SeasonalTheme.isSeason(instant, calendar: calendar("Asia/Tokyo")))
        let end = date(2027, 1, 7, 1, 0, in: calendar("Asia/Tokyo"))
        XCTAssertFalse(SeasonalTheme.isSeason(end, calendar: calendar("Asia/Tokyo")))
        XCTAssertTrue(SeasonalTheme.isSeason(end, calendar: calendar("Europe/Dublin")))
    }

    func testTheThreeSettings() {
        let cal = calendar()
        let inSeason = date(2026, 12, 24, in: cal), summer = date(2027, 7, 14, in: cal)
        XCTAssertTrue(SeasonalTheme.isActive(.automatic, on: inSeason, calendar: cal))
        XCTAssertFalse(SeasonalTheme.isActive(.automatic, on: summer, calendar: cal))
        XCTAssertTrue(SeasonalTheme.isActive(.alwaysOn, on: inSeason, calendar: cal))
        XCTAssertTrue(SeasonalTheme.isActive(.alwaysOn, on: summer, calendar: cal))
        XCTAssertFalse(SeasonalTheme.isActive(.off, on: inSeason, calendar: cal))
        XCTAssertFalse(SeasonalTheme.isActive(.off, on: summer, calendar: cal))
    }

    func testSettingIsStoredByNameAndDefaultsToAutomatic() {
        for s in SeasonalThemeSetting.allCases { XCTAssertEqual(SeasonalThemeSetting(stored: s.rawValue), s) }
        XCTAssertEqual(SeasonalThemeSetting(stored: nil), .automatic)
        XCTAssertEqual(SeasonalThemeSetting(stored: "something newer"), .automatic)
    }

    func testGreetings() {
        let cal = calendar()
        XCTAssertEqual(SeasonalTheme.greeting(for: date(2026, 12, 8, in: cal), calendar: cal), "Happy December, you two")
        XCTAssertEqual(SeasonalTheme.greeting(for: date(2026, 12, 24, in: cal), calendar: cal), "Happy Christmas Eve, you two")
        XCTAssertEqual(SeasonalTheme.greeting(for: date(2026, 12, 25, in: cal), calendar: cal), "Happy Christmas, you two")
        XCTAssertEqual(SeasonalTheme.greeting(for: date(2026, 12, 28, in: cal), calendar: cal), "Cosy evenings, you two")
        XCTAssertEqual(SeasonalTheme.greeting(for: date(2026, 12, 31, in: cal), calendar: cal), "Happy New Year's Eve, you two")
        XCTAssertEqual(SeasonalTheme.greeting(for: date(2027, 1, 6, in: cal), calendar: cal), "Happy New Year, you two")
        XCTAssertEqual(SeasonalTheme.greeting(for: date(2027, 6, 1, in: cal), calendar: cal), "Cosy evenings, you two")
    }
}

final class FestiveReactionTests: XCTestCase {
    /// What SameSofa 1.4 to 1.6 accept (Party.reactionEmoji there); anything else they drop.
    private let olderBuilds = ["❤️", "😂", "😮", "😢", "👏", "🍿"]

    func testStandardReactionsUnchanged() {
        XCTAssertEqual(Reactions.standard, olderBuilds)
        XCTAssertEqual(Reactions.offered(festiveTheme: false), olderBuilds)
    }

    func testFestiveReactionsOfferedOnlyWithTheThemeButAlwaysAccepted() {
        XCTAssertEqual(Reactions.offered(festiveTheme: true), olderBuilds + ["🎄", "⛄", "🎁", "❄️"])
        for e in Reactions.festive {
            XCTAssertTrue(Reactions.isKnown(e), e)
            XCTAssertFalse(olderBuilds.contains(e), "an older build would show \(e)")
        }
        XCTAssertFalse(Reactions.isKnown("🎅🏻"))
        XCTAssertFalse(Reactions.isKnown(""))
        XCTAssertFalse(Reactions.isKnown("not an emoji we know"))
    }

    func testFestiveReactionTravelsInTheSameMessageAsBefore() throws {
        // Same wire shape as a heart: an older build decodes it, then ignores it as an unknown emoji.
        for e in Reactions.festive {
            let data = ControlMessage.reaction(emoji: e).encoded()
            guard case .reaction(let back)? = ControlMessage.decode(data) else { return XCTFail("didn't decode \(e)") }
            XCTAssertEqual(back, e)
            let heart = String(decoding: ControlMessage.reaction(emoji: "❤️").encoded(), as: UTF8.self)
            let festive = String(decoding: data, as: UTF8.self)
            XCTAssertEqual(heart.replacingOccurrences(of: "❤️", with: e), festive)
        }
    }
}
