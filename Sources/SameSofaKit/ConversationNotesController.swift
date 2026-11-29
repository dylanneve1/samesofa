import AVFoundation
import Combine
import Foundation
import SameSofaCore
import Speech

/// A single-producer, single-consumer ring of samples: the microphone thread
/// writes (never waits, drops what doesn't fit), another thread reads.
public final class SampleRing: @unchecked Sendable {
    private let buffer: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let written = AtomicInt()
    private let read = AtomicInt()

    public init(capacity: Int) {
        self.capacity = capacity
        buffer = .allocate(capacity: capacity)
        buffer.initialize(repeating: 0, count: capacity)
    }

    deinit { buffer.deallocate() }

    /// Reader side only, with no writer running.
    public func reset() { read.value = written.value }

    /// Microphone thread.
    public func write(_ samples: UnsafePointer<Float>, count: Int) {
        let w = written.value, r = read.value
        guard count <= capacity - (w - r) else { return }
        for i in 0..<count { buffer[(w + i) % capacity] = samples[i] }
        written.value = w + count
    }

    /// Everything written since the last read.
    public func drain() -> [Float] {
        let w = written.value, r = read.value
        guard w > r else { return [] }
        let out = (r..<w).map { buffer[$0 % capacity] }
        read.value = w
        return out
    }
}

/// Writes down what this Mac's user says, a line at a time.
public protocol Transcriber: AnyObject {
    /// Lines as they are recognised (main thread).
    var onLine: ((String) -> Void)? { get set }
    func start()
    func stop()
}

/// What this Mac can do for conversation notes.
public enum NotesAvailability {
    /// On-device recognition for the user's language; nothing is ever sent to Apple's servers.
    public static var speechOnDevice: Bool {
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    /// Why notes can't be written on this Mac (nil: they can, given permission).
    public static var speechProblem: String? {
        guard speechOnDevice else { return "On-device speech recognition isn't available for your language on this Mac" }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .denied, .restricted: return "macOS isn't letting SameSofa use speech recognition (System Settings ▸ Privacy & Security ▸ Speech Recognition)"
        default: return nil
        }
    }

    /// Asks for permission to use speech recognition (once; macOS remembers).
    public static func requestPermission(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in DispatchQueue.main.async { done(status == .authorized) } }
    }
}

/// Apple's speech recognition on the cleaned microphone, **on-device only**
/// (`requiresOnDeviceRecognition`): if this Mac can't do it on-device, it
/// does nothing rather than send audio anywhere. A new request starts after
/// each pause (or every 50 s), so each line is a sentence or so. No audio is kept.
public final class SpeechTranscriber: Transcriber {
    public var onLine: ((String) -> Void)?
    private let hub: AudioHub
    private let recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var requestStarted = Date()
    private var heardSpeech = false
    private var quietFor = 0.0
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    public private(set) var running = false

    public init(hub: AudioHub) {
        self.hub = hub
        recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    public func start() {
        guard !running, let recognizer, recognizer.supportsOnDeviceRecognition,
              SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
        running = true
        hub.setSpeechTap(true)
        newRequest()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.pump() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func stop() {
        guard running else { return }
        running = false
        timer?.invalidate()
        timer = nil
        hub.setSpeechTap(false)
        request?.endAudio()
        request = nil
    }

    private func newRequest() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        self.request = request
        requestStarted = Date()
        heardSpeech = false
        quietFor = 0
        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let result, result.isFinal else { return }
            let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            DispatchQueue.main.async { self?.onLine?(text) }
        }
    }

    private func pump() {
        guard running, let request else { return }
        let samples = hub.speechRing.drain()
        if !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) {
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { src in buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count) }
            request.append(buffer)
            let peak = samples.reduce(0) { max($0, abs($1)) }
            if peak > 0.02 { heardSpeech = true; quietFor = 0 } else { quietFor += Double(samples.count) / 48_000 }
        }
        // A pause after speech, or a long stretch: this line is done, the next one starts.
        let age = Date().timeIntervalSince(requestStarted)
        if (heardSpeech && quietFor > 1.2) || age > 50 {
            request.endAudio()
            newRequest()
        }
    }
}

/// Tests and screenshots: says the given lines at the given times (seconds after `start()`).
public final class ScriptedTranscriber: Transcriber {
    public var onLine: ((String) -> Void)?
    private let lines: [(after: Double, text: String)]
    private var items: [DispatchWorkItem] = []

    public init(lines: [(after: Double, text: String)]) { self.lines = lines }

    /// "3:Hello there|8:Let's watch Kites next week"
    public convenience init(script: String) {
        self.init(lines: script.split(separator: "|").compactMap { item in
            let parts = item.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let after = Double(parts[0]) else { return nil }
            return (after, String(parts[1]))
        })
    }

    public func start() {
        stop()
        for line in lines {
            let item = DispatchWorkItem { [weak self] in self?.onLine?(line.text) }
            items.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + line.after, execute: item)
        }
    }

    public func stop() {
        items.forEach { $0.cancel() }
        items = []
    }
}

/// Conversation notes in a call: the two sides' consent, the indicator, the
/// lines both ways. Runs only while both partners have notes on and both Macs
/// can transcribe on-device; either one switching off stops it on both.
public final class ConversationNotesController: ObservableObject {
    /// Both said yes: lines are being written down (shown to both as "Notes on").
    @Published public private(set) var active = false
    /// This person's yes, for this call (Settings, or the stop button in the call).
    @Published public var on: Bool { didSet { if on != oldValue { update() } } }
    /// The transcript so far (both sides, in order).
    @Published public private(set) var lines: [TranscriptLine] = []
    /// Notes ran in this call and were stopped (by "you" or the partner's name).
    @Published public private(set) var stoppedBy: TranscriptLine.Speaker?

    public let available: Bool
    private weak var party: Party?
    private let transcriber: Transcriber
    private var cancellables: Set<AnyCancellable> = []
    private var wasActive = false

    public init(party: Party, transcriber: Transcriber, on: Bool, available: Bool) {
        self.party = party
        self.transcriber = transcriber
        self.on = on
        self.available = available
        transcriber.onLine = { [weak self] text in self?.said(text) }
        party.controlReady.receive(on: DispatchQueue.main).sink { [weak self] in self?.announce() }.store(in: &cancellables)
        party.$partnerNotes.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &cancellables)
        party.$phase.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &cancellables)
        party.partnerNoteLines.receive(on: DispatchQueue.main).sink { [weak self] line in
            guard let self, self.active else { return }
            self.lines.append(line)
        }.store(in: &cancellables)
        announce()
    }

    deinit { transcriber.stop() }

    public var mine: NotesState { NotesState(on: on, available: available) }

    private func announce() {
        party?.sendNotesState(mine)
    }

    private func update() {
        guard let party else { return }
        let now = party.phase == .together && NotesState.active(mine: mine, partner: party.partnerNotes)
        if now != active {
            if !now, wasActive { stoppedBy = !on ? .me : .partner }
            if now { stoppedBy = nil; wasActive = true }
            active = now
            now ? transcriber.start() : transcriber.stop()
        }
        announce()
    }

    private func said(_ text: String) {
        guard active, let party else { return }
        let line = TranscriptLine(speaker: .me, text: text, at: Date())
        lines.append(line)
        party.sendNoteLine(text, at: line.at)
    }

    /// The transcript, with the film(s), for the evening's record (nil: notes never ran).
    public func notes(films: [String]) -> ConversationNotes? {
        guard wasActive else { return nil }
        return ConversationNotes(transcript: lines.sorted { $0.at < $1.at }, films: films)
    }

    /// The call is over: nothing more is written down.
    public func end() {
        transcriber.stop()
        active = false
        cancellables.removeAll()
    }
}
