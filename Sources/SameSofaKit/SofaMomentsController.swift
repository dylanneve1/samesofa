import AVFoundation
import Combine
import Foundation
import SameSofaCore
import SoundAnalysis

/// Listens to this Mac's own person for Sofa moments: laughs and talking time.
public protocol MomentsListener: AnyObject {
    /// This person laughed (main thread).
    var onLaugh: (() -> Void)? { get set }
    /// A block of the microphone: its peak and length (main thread), for the talking time.
    var onBlock: ((Float, Double) -> Void)? { get set }
    func start()
    func stop()
}

/// What this Mac can do for Sofa moments.
public enum MomentsAvailability {
    /// Apple's built-in sound classifier (SoundAnalysis, on this Mac) knows laughter.
    public static var laughterOnDevice: Bool { (try? SNClassifySoundRequest(classifierIdentifier: .version1))?.knownClassifications.contains("laughter") ?? false }
}

/// Laughs from the cleaned microphone with Apple's on-device sound classifier (SoundAnalysis,
/// version 1, which knows "laughter", "giggling", "belly laugh", ...). The classifier runs on
/// this Mac on 1.5 s windows; nothing is recorded or sent; only "a laugh, now" comes out.
public final class LaughListener: MomentsListener {
    public var onLaugh: (() -> Void)?
    public var onBlock: ((Float, Double) -> Void)?
    private let feed: MicFeed
    private var feedID: UUID?
    private let queue = DispatchQueue(label: "samesofa.moments.laughs", qos: .utility)
    private var analyzer: SNAudioStreamAnalyzer?
    private var observer: Observer?
    private var frame: AVAudioFramePosition = 0
    /// The classifier works at 16 kHz anyway: the microphone (48 kHz) is averaged down 3:1 first, which costs
    /// almost nothing and spares the analyser a resampler.
    static let analysisRate = 16_000.0
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: LaughListener.analysisRate, channels: 1, interleaved: false)!
    static let laughLabels: Set<String> = ["laughter", "giggling", "belly_laugh", "chuckle_chortle", "snicker", "baby_laughter"]

    private final class Observer: NSObject, SNResultsObserving {
        var gate = LaughGate()
        let laughed: () -> Void
        init(laughed: @escaping () -> Void) { self.laughed = laughed }
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            let confidence = result.classifications.filter { LaughListener.laughLabels.contains($0.identifier) }.map(\.confidence).max() ?? 0
            if gate.reading(confidence: confidence, at: result.timeRange.start.seconds) { laughed() }
        }
    }

    public init(feed: MicFeed) { self.feed = feed }

    deinit { stop() }

    public func start() {
        guard feedID == nil, let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return }
        request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 16_000)
        request.overlapFactor = 0.25
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let observer = Observer { [weak self] in DispatchQueue.main.async { self?.onLaugh?() } }
        guard (try? analyzer.add(request, withObserver: observer)) != nil else { return }
        self.analyzer = analyzer
        self.observer = observer
        frame = 0
        feedID = feed.add { [weak self] samples in self?.take(samples) }
    }

    public func stop() {
        feed.remove(feedID)
        feedID = nil
        let analyzer = self.analyzer
        self.analyzer = nil
        observer = nil
        queue.async { analyzer?.completeAnalysis() }
    }

    private func take(_ samples: [Float]) {
        guard !samples.isEmpty, let analyzer else { return }
        let peak = samples.reduce(0) { max($0, abs($1)) }
        onBlock?(peak, Double(samples.count) / MicFeed.sampleRate)
        let count = samples.count / 3
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        let out = buffer.floatChannelData![0]
        samples.withUnsafeBufferPointer { src in
            for i in 0..<count { out[i] = (src[3 * i] + src[3 * i + 1] + src[3 * i + 2]) / 3 }
        }
        let at = frame
        frame += AVAudioFramePosition(count)
        queue.async { analyzer.analyze(buffer, atAudioFramePosition: at) }
    }
}

/// Tests and screenshots: laughs at the given times (seconds after `start()`), and steady "talk".
public final class ScriptedMoments: MomentsListener {
    public var onLaugh: (() -> Void)?
    public var onBlock: ((Float, Double) -> Void)?
    private let laughs: [Double]
    private let talking: Bool
    private var items: [DispatchWorkItem] = []
    private var timer: Timer?
    public private(set) var running = false

    public init(laughs: [Double], talking: Bool = false) {
        self.laughs = laughs
        self.talking = talking
    }

    public func start() {
        stop()
        running = true
        for t in laughs {
            let item = DispatchWorkItem { [weak self] in self?.onLaugh?() }
            items.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: item)
        }
        var ticks = 0
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            // "Talking": a couple of seconds in every ten.
            ticks += 1
            self.onBlock?(self.talking && ticks % 100 < 20 ? 0.2 : 0.001, 0.1)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func stop() {
        running = false
        items.forEach { $0.cancel() }
        items = []
        timer?.invalidate()
        timer = nil
    }
}

/// Sofa moments in a call: the two sides' consent (exactly like conversation notes: both must say yes,
/// either one stopping stops both at once), laughs and talking time while the film plays, and the
/// recap of each film at the end. Also keeps, for the recap, how long each film played and stood paused
/// (that is about the film, not about either of you, so it is kept whatever the switch says).
public final class SofaMomentsController: ObservableObject {
    @Published public private(set) var active = false
    @Published public var on: Bool { didSet { if on != oldValue { update() } } }
    @Published public private(set) var stoppedBy: TranscriptLine.Speaker?
    /// Listening right now (active, and a film is playing).
    @Published public private(set) var listening = false

    public let available: Bool
    private weak var party: Party?
    private let listener: MomentsListener
    private var cancellables: Set<AnyCancellable> = []
    private var wasActive = false
    private var timer: Timer?
    private var lastTick: Date?

    /// Per film (by name): what this side noticed.
    struct FilmTally {
        var myLaughs: [Double] = []
        var partnerLaughs: [Double] = []
        var talk = TalkMeter()
        var partnerTalk: Double?
        var playing = 0.0
        var paused = 0.0
        var hasPlayed = false
        var momentsOn = false
        var lastSentTalk = 0.0
    }
    private var films: [String: FilmTally] = [:]
    /// Seconds between ticks (tests may go faster).
    public static var tickInterval = 1.0
    /// How often the talking time so far is sent to the partner (seconds).
    public static var tallyInterval = 15.0
    private var sinceTally = 0.0

    public init(party: Party, listener: MomentsListener, on: Bool, available: Bool) {
        self.party = party
        self.listener = listener
        self.on = on
        self.available = available
        listener.onLaugh = { [weak self] in self?.laughed() }
        listener.onBlock = { [weak self] peak, seconds in self?.block(peak: peak, seconds: seconds) }
        party.controlReady.receive(on: DispatchQueue.main).sink { [weak self] in self?.announce() }.store(in: &cancellables)
        party.$partnerMoments.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &cancellables)
        party.$phase.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.update() }.store(in: &cancellables)
        party.partnerLaughs.receive(on: DispatchQueue.main).sink { [weak self] mark in
            guard let self, self.active else { return }
            self.films[mark.film, default: FilmTally()].partnerLaughs.append(mark.at)
        }.store(in: &cancellables)
        party.partnerTalk.receive(on: DispatchQueue.main).sink { [weak self] tally in
            guard let self, self.active else { return }
            self.films[tally.film, default: FilmTally()].partnerTalk = tally.seconds
        }.store(in: &cancellables)
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        announce()
    }

    deinit {
        timer?.invalidate()
        listener.stop()
    }

    public var mine: NotesState { NotesState(on: on, available: available) }

    private func announce() {
        party?.sendMomentsState(mine)
        // Test hook (SAMESOFA_TEST_MOMENTS_PROBE=1): also send one of each 1.7 message with made-up figures
        // whatever the consent, to check that an older partner drops what it doesn't know.
        if Self.probe, let party {
            party.sendLaugh(LaughMark(film: "probe", at: 1))
            party.sendTalkTally(film: "probe", seconds: 1)
            Log.debug("moments probe: sent momentsState, laughMark and momentsTally")
        }
    }
    private static let probe = ProcessInfo.processInfo.environment["SAMESOFA_TEST_MOMENTS_PROBE"] == "1"

    private func update() {
        guard let party else { return }
        let now = party.phase == .together && NotesState.active(mine: mine, partner: party.partnerMoments)
        if now != active {
            if !now, wasActive { stoppedBy = !on ? .me : .partner }
            if now { stoppedBy = nil; wasActive = true }
            active = now
            if !now { sendTally(force: true) }
            refreshListening()
        }
        announce()
    }

    /// The film is playing and both said yes: listen. Otherwise not (no film, paused, waiting, stopped).
    private func refreshListening() {
        guard let party else { return }
        let playback = party.playback
        let want = active && party.phase == .together && !party.reconnecting && playback.isLoaded && playback.intendsToPlay && !playback.isHeld
            && party.filmName != nil
        guard want != listening else { return }
        listening = want
        want ? listener.start() : listener.stop()
    }

    private var currentFilm: String? { party?.filmName }

    private func laughed() {
        guard active, listening, let party, let film = currentFilm else { return }
        let at = party.playback.currentTime
        guard at.isFinite else { return }
        films[film, default: FilmTally()].myLaughs.append(at)
        party.sendLaugh(LaughMark(film: film, at: at))
    }

    private func block(peak: Float, seconds: Double) {
        guard active, listening, let film = currentFilm else { return }
        films[film, default: FilmTally()].talk.block(peak: peak, duration: seconds)
    }

    private func sendTally(force: Bool = false) {
        guard let party else { return }
        for (film, tally) in films where tally.momentsOn && (force || tally.talk.seconds - tally.lastSentTalk >= 1) {
            party.sendTalkTally(film: film, seconds: tally.talk.seconds)
            films[film]?.lastSentTalk = tally.talk.seconds
        }
    }

    private func tick() {
        refreshListening()
        guard let party else { return }
        let now = Date()
        let dt = min(5, max(0, now.timeIntervalSince(lastTick ?? now)))
        lastTick = now
        let playback = party.playback
        guard party.phase == .together, !party.reconnecting, playback.isLoaded, let film = currentFilm else { return }
        var t = films[film, default: FilmTally()]
        if active { t.momentsOn = true }
        if playback.intendsToPlay, !playback.isHeld {
            t.playing += dt
            t.hasPlayed = true
        } else if !playback.intendsToPlay, t.hasPlayed, !playback.reachedEnd {
            t.paused += dt
        }
        films[film] = t
        sinceTally += dt
        if sinceTally >= Self.tallyInterval, active {
            sinceTally = 0
            sendTally()
        }
    }

    /// A film played for less than this (seconds) gets no recap.
    public static var recapMinimum = 60.0

    /// The recap of each film watched (at least a minute), for the evening's record and the sofa diary.
    public func recaps(films watched: [FilmWatch]) -> [FilmRecap] {
        watched.compactMap { w in
            guard let t = films[w.title], t.playing >= Self.recapMinimum || w.watchedSeconds >= Self.recapMinimum else { return nil }
            var r = FilmRecap(film: w.title, duration: w.duration, playingSeconds: max(t.playing, w.watchedSeconds), pausedSeconds: t.paused)
            if t.momentsOn {
                r.momentsOn = true
                r.sharedLaughs = SharedLaughs.match(mine: t.myLaughs, partner: t.partnerLaughs)
                r.talkSeconds = t.talk.seconds + (t.partnerTalk ?? 0)
            }
            return r
        }
    }

    /// The call is over: nothing more is listened to.
    public func end() {
        sendTally(force: true)
        listener.stop()
        listening = false
        active = false
        timer?.invalidate()
        timer = nil
        cancellables.removeAll()
    }

    /// Tests: what this side has noticed for a film (my laughs, the partner's, talk seconds, paused seconds).
    public func tallyForTesting(_ film: String) -> (mine: [Double], partner: [Double], talk: Double, partnerTalk: Double?, paused: Double, playing: Double)? {
        films[film].map { ($0.myLaughs, $0.partnerLaughs, $0.talk.seconds, $0.partnerTalk, $0.paused, $0.playing) }
    }
}
