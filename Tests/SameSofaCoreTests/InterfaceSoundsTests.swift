import Foundation
import XCTest
@testable import SameSofaCore

final class InterfaceSoundsTests: XCTestCase {
    private let everyEvent: [InterfaceEvent] = [
        .appOpened(festiveWelcomeDue: true), .appOpened(festiveWelcomeDue: false),
        .partnerJoined, .partnerLeft, .callConnected, .filmLoaded, .play, .pause, .seek, .filmFinished,
        .chatSent, .chatReceived, .reaction(emoji: "❤️", fromPartner: false), .reaction(emoji: "🎄", fromPartner: true),
        .refused, .connectionDropped, .reconnected,
    ]

    func testClassicIsTheDefaultAndNormalVolume() {
        XCTAssertEqual(InterfaceSoundSet(stored: nil), .classic)
        XCTAssertEqual(InterfaceSoundSet(stored: "nonsense"), .classic)
        XCTAssertEqual(InterfaceSoundSet(stored: "off"), .off)
        XCTAssertEqual(InterfaceSoundLevel(stored: nil), .normal)
        XCTAssertEqual(InterfaceSoundLevel(stored: "quiet"), .quiet)
        XCTAssertLessThan(InterfaceSoundLevel.quiet.gain, InterfaceSoundLevel.normal.gain)
    }

    func testEveryEventSoundsWithClassicOutsideAFilm() {
        for e in everyEvent {
            let cue = InterfaceSoundRules.cue(for: e, in: InterfaceSoundState())
            XCTAssertNotNil(cue, "\(e)")
            XCTAssertEqual(cue?.gain, 1, "\(e)")
            if case .classic? = cue?.sound {} else { XCTFail("\(e) should be Classic without the festive sounds") }
        }
    }

    func testNothingWhenOffMutedOrSystemSoundsOff() {
        for e in everyEvent {
            for festive in [false, true] {
                XCTAssertNil(InterfaceSoundRules.cue(for: e, in: InterfaceSoundState(set: .off, festive: festive)), "off \(e)")
                XCTAssertNil(InterfaceSoundRules.cue(for: e, in: InterfaceSoundState(festive: festive, systemUISounds: false)), "system \(e)")
                XCTAssertNil(InterfaceSoundRules.cue(for: e, in: InterfaceSoundState(festive: festive, outputMuted: true)), "muted \(e)")
            }
        }
    }

    func testDuringAFilmOnlyTheFewAndQuieter() {
        let playing = InterfaceSoundState(filmPlaying: true)
        let allowed: [InterfaceEvent] = [.reaction(emoji: "😂", fromPartner: true), .reaction(emoji: "😂", fromPartner: false),
                                         .chatReceived, .connectionDropped, .reconnected, .pause]
        for e in allowed {
            let cue = InterfaceSoundRules.cue(for: e, in: playing)
            XCTAssertEqual(cue?.gain, InterfaceSoundRules.duringFilmGain, "\(e)")
        }
        for e in everyEvent where !allowed.contains(e) && !{ if case .reaction = e { return true }; return false }() {
            XCTAssertNil(InterfaceSoundRules.cue(for: e, in: playing), "\(e) must be silent during a film")
        }
        // Explicitly: play, seek, a message sent, the film loading are silent while it plays.
        for e: InterfaceEvent in [.play, .seek, .chatSent, .filmLoaded, .partnerJoined, .refused] {
            XCTAssertNil(InterfaceSoundRules.cue(for: e, in: playing), "\(e)")
        }
        XCTAssertLessThanOrEqual(InterfaceSoundRules.duringFilmGain, 0.5)
        // Quiet and playing: both reductions.
        let quiet = InterfaceSoundRules.cue(for: .chatReceived, in: InterfaceSoundState(level: .quiet, filmPlaying: true))
        XCTAssertEqual(quiet?.gain ?? 0, 0.25, accuracy: 1e-9)
    }

    func testFestiveTakesOnlyWelcomePartnerArrivingAndFestiveReactions() {
        let festive = InterfaceSoundState(festive: true)
        XCTAssertEqual(InterfaceSoundRules.cue(for: .appOpened(festiveWelcomeDue: true), in: festive)?.sound, .festive(.welcome))
        XCTAssertEqual(InterfaceSoundRules.cue(for: .appOpened(festiveWelcomeDue: false), in: festive)?.sound, .classic(.hello),
                       "the welcome once a day; the Classic start-up otherwise")
        XCTAssertEqual(InterfaceSoundRules.cue(for: .partnerJoined, in: festive)?.sound, .festive(.partnerJoined))
        for emoji in Reactions.festive {
            let f = FestiveSoundPolicy.sound(forReaction: emoji)!
            XCTAssertEqual(InterfaceSoundRules.cue(for: .reaction(emoji: emoji, fromPartner: true), in: festive)?.sound, .festive(f))
            // Without the festive sounds, a festive reaction still gets the Classic boing.
            XCTAssertEqual(InterfaceSoundRules.cue(for: .reaction(emoji: emoji, fromPartner: true), in: InterfaceSoundState())?.sound, .classic(.boing))
        }
        for emoji in Reactions.standard {
            XCTAssertEqual(InterfaceSoundRules.cue(for: .reaction(emoji: emoji, fromPartner: false), in: festive)?.sound, .classic(.boing))
        }
        // Everything else stays Classic with the festive sounds on.
        for e: InterfaceEvent in [.partnerLeft, .callConnected, .filmLoaded, .play, .pause, .seek, .filmFinished, .chatSent,
                                  .chatReceived, .refused, .connectionDropped, .reconnected] {
            guard case .classic? = InterfaceSoundRules.cue(for: e, in: festive)?.sound else { return XCTFail("\(e)") }
        }
        // A festive reaction during a film keeps its festive sound, quieter.
        let cue = InterfaceSoundRules.cue(for: .reaction(emoji: "🔔", fromPartner: true), in: InterfaceSoundState(festive: true, filmPlaying: true))
        XCTAssertEqual(cue, InterfaceCue(sound: .festive(.sleighBells), gain: InterfaceSoundRules.duringFilmGain))
    }

    func testCallStages() {
        XCTAssertEqual(InterfaceSoundRules.event(from: .waiting, to: .connecting), .partnerJoined)
        XCTAssertEqual(InterfaceSoundRules.event(from: .connecting, to: .together), .callConnected)
        XCTAssertEqual(InterfaceSoundRules.event(from: .together, to: .waiting), .partnerLeft)
        XCTAssertEqual(InterfaceSoundRules.event(from: .together, to: .partnerGone), .partnerLeft)
        XCTAssertEqual(InterfaceSoundRules.event(from: .other, to: .failed), .refused)
        XCTAssertNil(InterfaceSoundRules.event(from: .other, to: .connecting))
        XCTAssertNil(InterfaceSoundRules.event(from: .together, to: .other), "leaving yourself is silent")
        XCTAssertNil(InterfaceSoundRules.event(from: .other, to: .waiting))
        XCTAssertFalse(InterfaceSoundRules.connectedSoundWanted(secondsSincePartnerJoined: 0.8))
        XCTAssertTrue(InterfaceSoundRules.connectedSoundWanted(secondsSincePartnerJoined: nil))
        XCTAssertTrue(InterfaceSoundRules.connectedSoundWanted(secondsSincePartnerJoined: 10))
    }

    func testClassicSoundsAreShortQuietAndClean() {
        XCTAssertEqual(ClassicSound.allCases.count, 15)
        for sound in ClassicSound.allCases {
            let s = sound.samples()
            XCTAssertFalse(s.isEmpty)
            XCTAssertTrue(s.allSatisfy { $0.isFinite }, "\(sound)")
            let peak = Double(s.map(abs).max()!)
            XCTAssertEqual(20 * log10(peak), sound.peakDBFS, accuracy: 0.1, "\(sound)")
            XCTAssertLessThanOrEqual(sound.peakDBFS, -20, "\(sound) is too loud")
            if sound == .hello {
                XCTAssertLessThanOrEqual(sound.duration, 1.5)
            } else if sound == .fin {
                XCTAssertLessThanOrEqual(sound.duration, 0.8)
            } else {
                XCTAssertLessThan(sound.duration, 0.6, "\(sound) is too long")
            }
            XCTAssertEqual(Double(s.first!), 0, accuracy: 1e-6, "\(sound) starts with a click")
            XCTAssertEqual(Double(s.last!), 0, accuracy: 1e-6, "\(sound) ends with a click")
            let mean = s.reduce(0) { $0 + Double($1) } / Double(s.count)
            XCTAssertLessThan(abs(mean), 0.01, "\(sound) has a DC offset")
            let wav = sound.wav()
            XCTAssertEqual(wav.count, 44 + s.count * 2)
            XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        }
        // The ticks of play, pause and seek are the quietest.
        for quiet in [ClassicSound.play, .pause, .tick] {
            XCTAssertLessThanOrEqual(quiet.peakDBFS, -26)
            XCTAssertLessThan(quiet.duration, 0.1)
        }
        // Most are under 0.6 s.
        XCTAssertGreaterThanOrEqual(ClassicSound.allCases.filter { $0.duration < 0.6 }.count, 13)
    }

    func testClassicSoundsAreEightBitAt22kHz() {
        // Every other sample is one of the 8-bit levels (before the level is set), the ones between are halfway.
        for sound in ClassicSound.allCases {
            let s = sound.samples().map(Double.init)
            let step = (s.map(abs).max() ?? 1) / 127
            var off = 0
            // Skip the faded start and end.
            for i in stride(from: 100, to: s.count - 800, by: 2) {
                let levels = s[i] / step
                if abs(levels - levels.rounded()) > 1e-3 { off += 1 }
            }
            XCTAssertEqual(off, 0, "\(sound) isn't on 8-bit steps")
        }
    }

    func testEverySoundIsItsOwn() {
        let all = ClassicSound.allCases.map { $0.samples() }
        for i in all.indices { for j in all.indices where j > i { XCTAssertNotEqual(all[i], all[j]) } }
        XCTAssertEqual(Set(ClassicSound.allCases.map(\.purpose)).count, ClassicSound.allCases.count)
    }
}
