import AVFoundation
import Foundation
import SameSofaCore
import Speech
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Film helpers (1.7): "What did they just say?" and a spoiler-free "Previously…". They read the FILM
/// on this Mac (its subtitle track, or a short stretch of its sound through on-device speech recognition),
/// only when asked, on a separate reader: the player, its sound and the sync are untouched. Nothing is
/// sent anywhere, nothing is kept, and no consent switch is needed because nobody's voice or face is involved.
public enum FilmHelpers {
    public struct Answer: Equatable, Sendable {
        public enum Source: String, Sendable { case subtitles, sound }
        public var lines: [FilmLine]
        public var source: Source
        /// The catch-up's prose, from the on-device model (nil: none, the lines are shown instead).
        public var recap: String?
        /// Why there is nothing (nil: there is something).
        public var problem: String?

        public init(lines: [FilmLine], source: Source, recap: String? = nil, problem: String? = nil) {
            self.lines = lines
            self.source = source
            self.recap = recap
            self.problem = problem
        }
    }

    // MARK: Subtitles

    /// The film's text subtitle lines from `from` to `to` (seconds); nil when the film has no text subtitles.
    public static func subtitleLines(file: URL, from: Double = 0, to: Double) async -> [FilmLine]? {
        let asset = AVURLAsset(url: file)
        var track: AVAssetTrack?
        for type in [AVMediaType.subtitle, .text, .closedCaption] {
            if let t = try? await asset.loadTracks(withMediaType: type).first { track = t; break }
        }
        guard let track, let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        let start = max(0, from)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       end: CMTime(seconds: max(start, to), preferredTimescale: 600))
        guard reader.startReading() else { return nil }
        var lines: [FilmLine] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
                  let pointer, length > 0 else { continue }
            let data = Data(bytes: pointer, count: length)
            guard let raw = FilmLines.tx3gText(data) else { continue }
            let text = FilmLines.clean(raw)
            guard !text.isEmpty else { continue }
            let at = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let duration = CMSampleBufferGetDuration(sample).seconds
            guard at.isFinite else { continue }
            lines.append(FilmLine(start: at, end: at + (duration.isFinite ? duration : 2), text: text))
        }
        reader.cancelReading()
        return lines
    }

    // MARK: The film's own sound, recognised on this Mac

    /// Asks for speech recognition permission if it hasn't been asked yet (the film helpers need it only without subtitles).
    public static func ensureSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        default: return false
        }
    }

    /// What is said in the film between `from` and `to`, from its sound, with on-device recognition only.
    /// Throws `OnDeviceRule.Refusal` when this Mac can't recognise on-device (it never falls back to a server).
    public static func recognizeSound(file: URL, from: Double, to: Double) async throws -> [FilmLine] {
        let recognizer = try OnDeviceSpeech.recognizer()
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        var lines: [FilmLine] = []
        // Pieces of at most 50 s, each its own request.
        var start = max(0, from)
        while start < to - 0.5 {
            let end = min(to, start + 50)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ])
            guard reader.canAdd(output) else { break }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
            guard reader.startReading() else { break }
            let request = OnDeviceSpeech.bufferRequest()
            precondition(request.requiresOnDeviceRecognition, "film helpers only ever recognise on this Mac")
            let pieceStart = start
            let text: String? = await withCheckedContinuation { c in
                let lock = NSLock()
                var done = false
                func finish(_ value: String?) {
                    lock.lock(); defer { lock.unlock() }
                    guard !done else { return }
                    done = true
                    c.resume(returning: value)
                }
                _ = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal { finish(result.bestTranscription.formattedString) } else if error != nil { finish(nil) }
                }
                while let sample = output.copyNextSampleBuffer() { request.appendAudioSampleBuffer(sample) }
                reader.cancelReading()
                request.endAudio()
            }
            if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                lines.append(FilmLine(start: pieceStart, end: end, text: text))
            }
            start = end
        }
        return lines
    }

    // MARK: The two helpers

    /// "What did they just say?": the last 20 seconds of the film's dialogue before `position`.
    public static func lastWords(file: URL, position: Double) async -> Answer {
        let from = max(0, position - FilmLines.lastWordsWindow)
        if let subs = await subtitleLines(file: file, from: from - 10, to: position + 0.01) {
            let lines = FilmLines.lastWords(subs, at: position)
            return Answer(lines: lines, source: .subtitles, problem: lines.isEmpty ? "No subtitles in the last 20 seconds" : nil)
        }
        guard await ensureSpeechPermission() else {
            return Answer(lines: [], source: .sound, problem: OnDeviceRule.Refusal.notAllowed.description)
        }
        do {
            let lines = try await recognizeSound(file: file, from: from, to: position)
            return Answer(lines: lines, source: .sound, problem: lines.isEmpty ? "Couldn't make out any words in the last 20 seconds" : nil)
        } catch {
            return Answer(lines: [], source: .sound, problem: "\(error)")
        }
    }

    /// "Previously…": a recap of the film up to `resumePoint` only (never a word from after it).
    public static func catchUp(file: URL, film: String?, resumePoint: Double) async -> Answer {
        var answer: Answer
        if let subs = await subtitleLines(file: file, to: resumePoint) {
            answer = Answer(lines: FilmLines.before(subs, resumePoint: resumePoint), source: .subtitles)
        } else if await ensureSpeechPermission() {
            do {
                let from = max(0, resumePoint - CatchUpOffer.audioLookback)
                answer = Answer(lines: FilmLines.before(try await recognizeSound(file: file, from: from, to: resumePoint), resumePoint: resumePoint), source: .sound)
            } catch {
                return Answer(lines: [], source: .sound, problem: "\(error)")
            }
        } else {
            return Answer(lines: [], source: .sound, problem: OnDeviceRule.Refusal.notAllowed.description)
        }
        guard !answer.lines.isEmpty else {
            answer.problem = "There's no dialogue to go on before this point"
            return answer
        }
        answer.recap = await modelRecap(film: film, lines: answer.lines, fromSubtitles: answer.source == .subtitles)
        return answer
    }

    /// The on-device model's "previously", or nil where there isn't one (the last lines are shown then).
    static func modelRecap(film: String?, lines: [FilmLine], fromSubtitles: Bool) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), SofaSparkles.isAvailable {
            do {
                let session = LanguageModelSession(instructions: CatchUpPrompts.instructions)
                let answer = try await session.respond(to: CatchUpPrompts.prompt(film: film, dialogue: FilmLines.transcript(lines), fromSubtitles: fromSubtitles))
                let text = SparkPrompts.tidy(answer.content, limit: 600)
                return text.isEmpty ? nil : text
            } catch {
                Log.debug("film helpers: catch-up failed: \(error.localizedDescription)")
            }
        }
        #endif
        return nil
    }
}
