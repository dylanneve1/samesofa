// Sofa sparkles (1.6) with the real on-device model, where this Mac has one: a spark with and
// without a film, trivia, the evening's line. Nothing leaves the Mac. Prints what the model said.
//
//   samesofa-itest --sparkles-test 1

import Foundation
import SameSofaCore
import SameSofaKit

enum SparklesSuite {
    static func run() -> Never {
        final class Tally: @unchecked Sendable { var passed = 0, failed = 0 }
        let tally = Tally()
        @Sendable func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL") \(name) \(detail)")
            if ok { tally.passed += 1 } else { tally.failed += 1 }
        }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if let reason = SofaSparkles.unavailableReason {
                print("SPARKLES model unavailable: \(reason) (the features are hidden on such a Mac)")
                let spark = await SofaSparkles.spark(film: "Up (2009)", variety: 1)
                check("without the model, a spark is a built-in one", SparkPrompts.generic.contains(spark), spark)
                check("without the model, no trivia", await SofaSparkles.trivia(film: "Up (2009)") == nil)
            } else {
                print("SPARKLES model: available (Apple Intelligence, on this Mac)")
                let t0 = Date()
                let filmSpark = await SofaSparkles.spark(film: "Amélie (2001)", variety: 2)
                print("SPARK with film (\(String(format: "%.1f", Date().timeIntervalSince(t0))) s): \(filmSpark)")
                check("a spark about the film", !filmSpark.isEmpty && filmSpark.count <= 200)
                let plain = await SofaSparkles.spark(film: nil, variety: 5)
                print("SPARK without film: \(plain)")
                check("a spark without a film", !plain.isEmpty && plain.count <= 200)
                let facts = await SofaSparkles.trivia(film: "The Grand Budapest Hotel (2014)")
                print("TRIVIA: \(facts ?? ["(none)"])")
                check("trivia: one or two facts", facts.map { (1...2).contains($0.count) } ?? false)
                let notes = ConversationNotes(transcript: [
                    TranscriptLine(speaker: .me, text: "I love how yellow everything is in this film", at: Date()),
                    TranscriptLine(speaker: .partner, text: "We should go to Paris and find that café", at: Date()),
                    TranscriptLine(speaker: .me, text: "Yes! Next summer, I promise", at: Date()),
                ], summary: "They watched Amélie, loved its colours and promised each other a trip to Paris next summer.", films: ["Amélie (2001)"])
                let line = await SofaSparkles.eveningLine(notes, partnerName: "Nyika")
                print("EVENING: \(line ?? "(none)")")
                check("an evening line", line.map { !$0.isEmpty && $0.count <= 200 } ?? false)
            }
            check("no notes, no evening line", await SofaSparkles.eveningLine(ConversationNotes(), partnerName: "Nyika") == nil)
            done.signal()
        }
        while done.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        print("SUMMARY \(tally.passed)/\(tally.passed + tally.failed) checks passed")
        exit(tally.failed == 0 ? 0 : 1)
    }
}
