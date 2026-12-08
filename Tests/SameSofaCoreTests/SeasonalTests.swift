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
        XCTAssertEqual(Reactions.offered(festiveTheme: true), olderBuilds + ["🎄", "⛄", "🎁", "❄️", "🔔", "☕"])
        for e in Reactions.festive {
            XCTAssertTrue(Reactions.isKnown(e), e)
            XCTAssertFalse(olderBuilds.contains(e), "an older build would show \(e)")
        }
        XCTAssertFalse(Reactions.isKnown("🎅🏻"))
        XCTAssertFalse(Reactions.isKnown(""))
        XCTAssertFalse(Reactions.isKnown("not an emoji we know"))
    }

    func testNewOnesAreUnknownTo170AndTheFirstFourUnchanged() {
        // What SameSofa 1.7.0 accepts (Reactions.isKnown there): it must keep dropping the bell and the hot chocolate.
        let v170 = olderBuilds + ["🎄", "⛄", "🎁", "❄️"]
        XCTAssertEqual(Reactions.festive170, ["🎄", "⛄", "🎁", "❄️"])
        XCTAssertEqual(Array(Reactions.festive.prefix(4)), Reactions.festive170, "the four 1.7.0 knows keep their exact text")
        for e in Reactions.festive.dropFirst(4) {
            XCTAssertFalse(v170.contains(e), "1.7.0 would show \(e)")
            XCTAssertTrue(Reactions.isKnown(e))
        }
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

final class ChristmasCountdownTests: XCTestCase {
    private func calendar(_ zone: String = "Europe/Dublin") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, in cal: Calendar) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testSleepsFromFirstToTwentyFourthOfDecember() {
        let cal = calendar()
        XCTAssertNil(SeasonalTheme.sleepsUntilChristmas(date(2026, 11, 30, 23, 59, in: cal), calendar: cal))
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(date(2026, 12, 1, 0, 0, in: cal), calendar: cal), 24)
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(date(2026, 12, 8, 23, 59, in: cal), calendar: cal), 17)
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(date(2026, 12, 13, in: cal), calendar: cal), 12)
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(date(2026, 12, 24, 23, 59, in: cal), calendar: cal), 1)
        XCTAssertNil(SeasonalTheme.sleepsUntilChristmas(date(2026, 12, 25, 0, 0, in: cal), calendar: cal))
        XCTAssertNil(SeasonalTheme.sleepsUntilChristmas(date(2026, 12, 31, 23, 59, in: cal), calendar: cal))
        // Across the year boundary: nothing in January, nothing all year until 1 December again.
        XCTAssertNil(SeasonalTheme.sleepsUntilChristmas(date(2027, 1, 1, 0, 0, in: cal), calendar: cal))
        XCTAssertNil(SeasonalTheme.sleepsUntilChristmas(date(2027, 7, 14, in: cal), calendar: cal))
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(date(2027, 12, 1, in: cal), calendar: cal), 24)
        // A leap year makes no difference (25 December is always the 25th).
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(date(2028, 12, 10, in: cal), calendar: cal), 15)
        // Every day of a year: exactly 24 days count down, each one less than the day before.
        var day = date(2027, 1, 1, in: cal), seen: [Int] = []
        for _ in 0..<365 {
            if let n = SeasonalTheme.sleepsUntilChristmas(day, calendar: cal) { seen.append(n) }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        XCTAssertEqual(seen, Array((1...24).reversed()))
    }

    func testCountdownFollowsTheMacsLocalDate() {
        // 23:30 on 24 December in Dublin is already Christmas Day in Auckland, and still the 24th in Los Angeles.
        let instant = date(2026, 12, 24, 23, 30, in: calendar("Europe/Dublin"))
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(instant, calendar: calendar("Europe/Dublin")), 1)
        XCTAssertNil(SeasonalTheme.sleepsUntilChristmas(instant, calendar: calendar("Pacific/Auckland")))
        XCTAssertTrue(SeasonalTheme.isChristmasDay(instant, calendar: calendar("Pacific/Auckland")))
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(instant, calendar: calendar("America/Los_Angeles")), 1)
        // A minute after midnight on 1 December in Tokyo is still 30 November in Dublin.
        let early = date(2026, 12, 1, 0, 1, in: calendar("Asia/Tokyo"))
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(early, calendar: calendar("Asia/Tokyo")), 24)
        XCTAssertNil(SeasonalTheme.sleepsUntilChristmas(early, calendar: calendar("Europe/Dublin")))
        // The Southern Hemisphere's summer-time change is in the countdown's way nowhere: it counts days, not hours.
        XCTAssertEqual(SeasonalTheme.sleepsUntilChristmas(date(2026, 12, 20, 0, 30, in: calendar("Australia/Sydney")),
                                                          calendar: calendar("Australia/Sydney")), 5)
    }

    func testCountdownWordsAndChristmasDay() {
        let cal = calendar()
        XCTAssertEqual(SeasonalTheme.countdown(for: date(2026, 12, 13, in: cal), calendar: cal), "12 sleeps till Christmas")
        XCTAssertEqual(SeasonalTheme.countdown(for: date(2026, 12, 23, in: cal), calendar: cal), "2 sleeps till Christmas")
        XCTAssertEqual(SeasonalTheme.countdown(for: date(2026, 12, 24, in: cal), calendar: cal), "one more sleep")
        XCTAssertNil(SeasonalTheme.countdown(for: date(2026, 12, 25, in: cal), calendar: cal))
        XCTAssertNil(SeasonalTheme.countdown(for: date(2027, 1, 2, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isChristmasDay(date(2026, 12, 25, 0, 0, in: cal), calendar: cal))
        XCTAssertTrue(SeasonalTheme.isChristmasDay(date(2026, 12, 25, 23, 59, in: cal), calendar: cal))
        XCTAssertFalse(SeasonalTheme.isChristmasDay(date(2026, 12, 24, 23, 59, in: cal), calendar: cal))
        XCTAssertFalse(SeasonalTheme.isChristmasDay(date(2026, 12, 26, 0, 0, in: cal), calendar: cal))
    }
}

final class ReactionMotionTests: XCTestCase {
    func testEveryFestiveReactionHasAFlourishAndTheStandardOnesNone() {
        XCTAssertEqual(Set(Reactions.festive.compactMap(ReactionFlourish.init(emoji:))), Set(ReactionFlourish.allCases))
        for e in Reactions.standard { XCTAssertNil(ReactionFlourish(emoji: e), e) }
    }

    func testPosesAreFiniteFadeInAndOutAndStayInTheirLane() {
        for kind in ReactionFlourish.allCases {
            for step in 0...64 {
                let t = ReactionMotion.lifetime * Double(step) / 64
                let p = ReactionMotion.pose(kind, at: t, drift: 45)
                for v in [p.lift, p.dx, p.scaleX, p.scaleY, p.rotation, p.opacity, p.effect] { XCTAssertTrue(v.isFinite, "\(kind) at \(t)") }
                XCTAssertTrue((0...1.05).contains(p.lift), "\(kind) lift \(p.lift) at \(t)")
                XCTAssertLessThanOrEqual(abs(p.dx), 60, "\(kind) wanders off at \(t)")
                XCTAssertTrue((0...1).contains(p.opacity))
                XCTAssertTrue((0...1).contains(p.effect))
                XCTAssertTrue(p.scaleX > 0.3 && p.scaleX < 1.3 && p.scaleY > 0.3 && p.scaleY < 1.3)
            }
            XCTAssertEqual(ReactionMotion.pose(kind, at: 0).opacity, 0, accuracy: 1e-9, "\(kind) pops in")
            XCTAssertEqual(ReactionMotion.pose(kind, at: 3.0).opacity, 0, accuracy: 1e-9, "\(kind) still showing when it is taken away")
            XCTAssertEqual(ReactionMotion.pose(kind, at: 1.0).opacity, 1, accuracy: 1e-9)
        }
    }

    func testEachDoesItsOwnThing() {
        // The snowflake comes down, the others go up.
        XCTAssertGreaterThan(ReactionMotion.pose(.snowflake, at: 0.3).lift, ReactionMotion.pose(.snowflake, at: 2.5).lift + 0.4)
        for kind in [ReactionFlourish.present, .tree, .snowman, .bell, .cocoa] {
            XCTAssertLessThan(ReactionMotion.pose(kind, at: 0.2).lift, ReactionMotion.pose(kind, at: 2.0).lift, "\(kind)")
        }
        // It spins.
        XCTAssertGreaterThan(abs(ReactionMotion.pose(.snowflake, at: 2).rotation - ReactionMotion.pose(.snowflake, at: 1).rotation), 90)
        // The present lands with a squash, and its sparkles come after.
        let landing = ReactionMotion.pose(.present, at: 1.07)
        XCTAssertGreaterThan(landing.scaleX, landing.scaleY + 0.2)
        XCTAssertEqual(ReactionMotion.pose(.present, at: 0.5).effect, 0)
        XCTAssertGreaterThan(ReactionMotion.pose(.present, at: 1.6).effect, 0.4)
        // The tree's lights: off at first, all on by 1.4 s.
        XCTAssertEqual(ReactionMotion.pose(.tree, at: 0.3).effect, 0)
        XCTAssertEqual(ReactionMotion.pose(.tree, at: 1.5).effect, 1)
        // Snowman and bell: a wobble or swing that dies down.
        for kind in [ReactionFlourish.snowman, .bell] {
            let early = (0..<40).map { abs(ReactionMotion.pose(kind, at: 0.2 + Double($0) * 0.02).rotation) }.max()!
            let late = (0..<40).map { abs(ReactionMotion.pose(kind, at: 2.2 + Double($0) * 0.02).rotation) }.max()!
            XCTAssertGreaterThan(early, 8, "\(kind)")
            XCTAssertLessThan(late, early / 3, "\(kind)")
        }
        XCTAssertEqual(ReactionMotion.pose(.bell, at: 1).anchorY, 0)
        XCTAssertEqual(ReactionMotion.pose(.snowman, at: 1).anchorY, 1)
    }
}

final class FestiveSoundTests: XCTestCase {
    func testPlaysOnlyWhenEverythingAllowsIt() {
        XCTAssertTrue(FestiveSoundPolicy.shouldPlay(themeOn: true, soundsSwitch: true, systemUISounds: true, outputMuted: false))
        for (theme, sw, ui, muted) in [(false, true, true, false), (true, false, true, false), (true, true, false, false),
                                       (true, true, true, true), (false, false, false, true)] {
            XCTAssertFalse(FestiveSoundPolicy.shouldPlay(themeOn: theme, soundsSwitch: sw, systemUISounds: ui, outputMuted: muted))
        }
    }

    func testOneSoundPerFestiveReactionAndNoneForTheStandardSix() {
        let sounds = Reactions.festive.compactMap(FestiveSoundPolicy.sound(forReaction:))
        XCTAssertEqual(sounds.count, Reactions.festive.count)
        XCTAssertEqual(Set(sounds).count, sounds.count, "each has its own")
        for e in Reactions.standard + ["", "🎅🏻", "not an emoji"] { XCTAssertNil(FestiveSoundPolicy.sound(forReaction: e), e) }
    }

    func testWelcomeOncePerLocalDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Dublin")!
        let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 20))!
        let later = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 23, minute: 59))!
        let next = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 0, minute: 1))!
        XCTAssertEqual(FestiveSoundPolicy.dayKey(evening, calendar: cal), "2026-12-08")
        XCTAssertTrue(FestiveSoundPolicy.welcomeDue(lastPlayed: nil, now: evening, calendar: cal))
        XCTAssertFalse(FestiveSoundPolicy.welcomeDue(lastPlayed: "2026-12-08", now: later, calendar: cal))
        XCTAssertTrue(FestiveSoundPolicy.welcomeDue(lastPlayed: "2026-12-08", now: next, calendar: cal))
    }

    func testSoundsAreShortQuietAndClean() {
        for sound in FestiveSound.allCases {
            let s = sound.samples()
            XCTAssertFalse(s.isEmpty)
            XCTAssertTrue(s.allSatisfy { $0.isFinite }, "\(sound)")
            let peak = Double(s.map(abs).max()!)
            XCTAssertEqual(20 * log10(peak), sound.peakDBFS, accuracy: 0.1, "\(sound)")
            XCTAssertLessThanOrEqual(sound.peakDBFS, -20)
            XCTAssertLessThanOrEqual(sound.duration, 1.35, "\(sound) is too long")
            XCTAssertEqual(Double(s.last!), 0, accuracy: 1e-6, "\(sound) ends with a click")
            let wav = sound.wav()
            XCTAssertEqual(wav.count, 44 + s.count * 2)
            XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        }
    }
}
