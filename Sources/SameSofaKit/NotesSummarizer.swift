import Foundation
import SameSofaCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Sums up a call's notes with Apple's on-device model (Foundation Models,
/// Apple Intelligence; macOS 26 and later). Nothing leaves the Mac. Where the
/// model isn't there, the notes keep their transcript and say why there is
/// no summary.
public enum NotesSummarizer {
    public static let name = "Apple Intelligence, on this Mac"

    /// Why this Mac can't write a summary (nil: it can).
    public static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "This Mac doesn't support Apple Intelligence, so there is no summary; the transcript is kept"
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is switched off (System Settings ▸ Apple Intelligence & Siri), so there is no summary; the transcript is kept"
            case .unavailable(.modelNotReady): return "Apple Intelligence is still getting ready on this Mac, so there is no summary this time; the transcript is kept"
            case .unavailable: return "Apple Intelligence isn't available on this Mac, so there is no summary; the transcript is kept"
            }
        }
        #endif
        return "Summaries need macOS 26 with Apple Intelligence; the transcript is kept"
    }

    /// The notes with a summary, topics, to-dos and moments filled in (or `summaryUnavailable` saying why not).
    public static func summarize(_ notes: ConversationNotes, partnerName: String) async -> ConversationNotes {
        var result = notes
        guard !notes.transcript.isEmpty else {
            result.summaryUnavailable = "Nothing was said while notes were on"
            return result
        }
        if let reason = unavailableReason {
            result.summaryUnavailable = reason
            return result
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                let digest = try await ModelSummary.run(notes, partnerName: partnerName)
                result.summary = digest.summary
                result.topics = Array(digest.topics.prefix(6))
                result.todos = Array(digest.todos.prefix(8))
                // Quotes come back with their quotation marks; the app adds its own.
                result.moments = Array(digest.moments.prefix(5)).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ")) }
                result.summarizer = name
                result.summaryUnavailable = nil
            } catch {
                result.summaryUnavailable = "The on-device model couldn't sum this call up (\(error.localizedDescription)); the transcript is kept"
            }
            return result
        }
        #endif
        result.summaryUnavailable = unavailableReason
        return result
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct NotesDigest {
    @Guide(description: "Two to four warm, plain sentences on what the two people talked about, in the past tense. Mention the film if they discussed it.")
    var summary: String
    @Guide(description: "Up to six short topics (one to three words each) they talked about")
    var topics: [String]
    @Guide(description: "Things either person said they would do, each as a short line starting with who: 'Me: …' or the partner's name. Empty if none.")
    var todos: [String]
    @Guide(description: "Up to four favourite moments or short quotes from the conversation, quoted exactly where possible")
    var moments: [String]
}

@available(macOS 26.0, *)
enum ModelSummary {
    static let instructions = """
        You read the transcript of a video call between two partners who watched a film together, and you sum it up for them. \
        Lines start with "Me:" (the person reading this) or the partner's name. Speech recognition makes small mistakes; read through them. \
        Be kind and factual; never invent things that weren't said.
        """

    /// The model's context is small: a long evening is summed up in parts, then the parts together.
    static let partLength = 6000

    static func run(_ notes: ConversationNotes, partnerName: String) async throws -> NotesDigest {
        let text = notes.transcriptText(partnerName: partnerName)
        let filmLine = notes.films.isEmpty ? "They didn't watch a film." : "The film: \(notes.films.joined(separator: ", "))."
        if text.count <= partLength {
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: "\(filmLine)\n\nTranscript:\n\(text)", generating: NotesDigest.self).content
        }
        var parts: [String] = []
        var current = ""
        for line in text.split(separator: "\n") {
            if current.count + line.count > partLength, !current.isEmpty { parts.append(current); current = "" }
            current += line + "\n"
        }
        if !current.isEmpty { parts.append(current) }
        var digests: [NotesDigest] = []
        for part in parts.prefix(8) {
            let session = LanguageModelSession(instructions: instructions)
            digests.append(try await session.respond(to: "\(filmLine)\n\nPart of the transcript:\n\(part)", generating: NotesDigest.self).content)
        }
        let combined = digests.enumerated().map { i, d in
            "Part \(i + 1): \(d.summary)\nTopics: \(d.topics.joined(separator: ", "))\nTo do: \(d.todos.joined(separator: "; "))\nMoments: \(d.moments.joined(separator: " | "))"
        }.joined(separator: "\n\n")
        let session = LanguageModelSession(instructions: instructions)
        return try await session.respond(to: "\(filmLine)\n\nSummaries of the parts of one call, in order. Combine them into one.\n\n\(combined)",
                                         generating: NotesDigest.self).content
    }
}
#endif
