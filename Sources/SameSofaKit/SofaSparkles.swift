import Foundation
import SameSofaCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Sofa sparkles (1.6): a conversation spark, film trivia and one sweet line about the evening,
/// from Apple's on-device model (Foundation Models, as the notes summary uses). Nothing is sent
/// anywhere to make them: the model runs on this Mac, and it is only told the film's title (or,
/// for the evening line, the notes both partners agreed to). Off unless switched on in Settings;
/// where the model isn't there, the features aren't shown.
public enum SofaSparkles {
    /// Why the on-device model can't be used on this Mac (nil: it can).
    public static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "This Mac doesn't support Apple Intelligence"
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is switched off (System Settings ▸ Apple Intelligence & Siri)"
            case .unavailable(.modelNotReady): return "Apple Intelligence is still getting ready on this Mac"
            case .unavailable: return "Apple Intelligence isn't available on this Mac"
            }
        }
        #endif
        return "Needs macOS 26 with Apple Intelligence"
    }

    public static var isAvailable: Bool { unavailableReason == nil }

    /// A light question to ask each other (about the film when there is one). Falls back to a built-in one.
    public static func spark(film: String?, variety: Int) async -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            do {
                let session = LanguageModelSession(instructions: SparkPrompts.sparkInstructions)
                let answer = try await session.respond(to: SparkPrompts.sparkPrompt(film: film, variety: variety),
                                                       options: GenerationOptions(temperature: 0.9))
                let text = SparkPrompts.tidy(answer.content, limit: 200)
                if !text.isEmpty { return text }
            } catch {
                Log.debug("sparkles: spark failed: \(error.localizedDescription)")
            }
        }
        #endif
        return SparkPrompts.fallback(variety)
    }

    /// One or two facts about the film; nil when the model can't (or won't) say anything.
    public static func trivia(film: String) async -> [String]? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            do {
                let session = LanguageModelSession(instructions: SparkPrompts.triviaInstructions)
                let facts = try await session.respond(to: SparkPrompts.triviaPrompt(film: film), generating: FilmTrivia.self).content
                let tidy = facts.facts.prefix(2).map { SparkPrompts.tidy($0, limit: 220) }.filter { !$0.isEmpty }
                return tidy.isEmpty ? nil : Array(tidy)
            } catch {
                Log.debug("sparkles: trivia failed: \(error.localizedDescription)")
            }
        }
        #endif
        return nil
    }

    /// A sweet line about the evening, from the notes (only called when there are notes, i.e. both said yes).
    public static func eveningLine(_ notes: ConversationNotes, partnerName: String) async -> String? {
        guard !notes.transcript.isEmpty || notes.summary != nil else { return nil }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            do {
                let session = LanguageModelSession(instructions: SparkPrompts.eveningInstructions)
                let answer = try await session.respond(to: SparkPrompts.eveningPrompt(notes: notes, partnerName: partnerName))
                let text = SparkPrompts.tidy(answer.content, limit: 200)
                return text.isEmpty ? nil : text
            } catch {
                Log.debug("sparkles: evening line failed: \(error.localizedDescription)")
            }
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct FilmTrivia {
    @Guide(description: "One or two short, fun, true facts about the film (its making, cast or release), each one sentence. No spoilers. Empty if you don't know the film.")
    var facts: [String]
}
#endif
