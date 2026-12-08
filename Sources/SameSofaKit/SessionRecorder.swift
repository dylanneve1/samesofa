import Combine
import Foundation
import SameSofaCore

/// Writes down one evening as it happens: when the two were together, which
/// films played and how far, reactions, reconnects, how the connection did,
/// and anything worth a word in the report (a Bluetooth microphone switching
/// in, an echo canceller with a lot to do). One `SessionRecord` per stretch of
/// being together; `onFinish` gets it when that stretch ends (the call ends,
/// the partner leaves, or `finish()` is called). Nothing leaves this Mac.
public final class SessionRecorder {
    public var onFinish: ((SessionRecord) -> Void)?
    /// The partner's name at the start of each call (from pairing).
    public var partnerName: () -> String? = { nil }
    /// Conversation notes of the call, if both agreed to them (given the films' titles).
    public var conversation: ([String]) -> ConversationNotes? = { _ in nil }
    /// The sofa diary's recap of each film watched (1.7), given the films as recorded.
    public var recaps: ([FilmWatch]) -> [FilmRecap] = { _ in [] }

    private weak var party: Party?
    private var cancellables: Set<AnyCancellable> = []
    private var timer: Timer?
    private var current: SessionRecord?
    private var reconnectsAtStart = 0
    private var lastTick: Date?
    private var heldSeconds = 0.0
    private var playingSeconds = 0.0
    private var microphoneKinds = Set<String>()
    private var echoSamples: [Double] = []
    private var speakerFilmSeconds = 0.0
    private var micTroubleSeconds = 0.0
    private var ticks = 0
    private var drops: [DropRecord] = []
    private var dropStarted: Date?

    /// Seconds between ticks (tests may go faster).
    public static var tickInterval = 1.0

    public init(party: Party) {
        self.party = party
        party.$phase.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] phase in
            self?.phaseChanged(phase)
        }.store(in: &cancellables)
        // When the call drops and comes back (the report tells it in words).
        party.$reconnecting.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] reconnecting in
            guard let self, self.current != nil else { return }
            if reconnecting {
                self.dropStarted = Date()
            } else if let started = self.dropStarted {
                self.drops.append(DropRecord(at: started, seconds: Date().timeIntervalSince(started)))
                self.dropStarted = nil
            }
        }.store(in: &cancellables)
        party.reactionEvents.receive(on: DispatchQueue.main).sink { [weak self] event in
            guard var r = self?.current else { return }
            if event.fromPartner { r.reactionsReceived[event.emoji, default: 0] += 1 } else { r.reactionsSent[event.emoji, default: 0] += 1 }
            self?.current = r
        }.store(in: &cancellables)
        let previous = party.monitor.onSample
        party.monitor.onSample = { [weak self] figures in
            previous?(figures)
            self?.noteConnection(figures)
        }
    }

    deinit { timer?.invalidate() }

    /// The call in progress, as recorded so far (nil: not together).
    public var inProgress: SessionRecord? {
        guard var r = current else { return nil }
        r.end = Date()
        return r
    }

    private func phaseChanged(_ phase: Party.Phase) {
        if phase == .together {
            if current == nil { begin() }
        } else if current != nil {
            finish()
        }
    }

    private func begin() {
        guard let party else { return }
        current = SessionRecord(start: Date(), end: Date(), partnerName: partnerName())
        reconnectsAtStart = party.reconnects
        heldSeconds = 0
        playingSeconds = 0
        microphoneKinds = []
        echoSamples = []
        speakerFilmSeconds = 0
        micTroubleSeconds = 0
        ticks = 0
        drops = []
        dropStarted = nil
        lastTick = Date()
        party.monitor.setRunning(true)
        timer?.invalidate()
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Ends the current record now (leaving, quitting). Does nothing when not together.
    public func finish() {
        timer?.invalidate()
        timer = nil
        party?.monitor.setRunning(false)
        guard var r = current, let party else { current = nil; return }
        tick()
        r = current ?? r
        current = nil
        r.end = Date()
        r.reconnects = max(0, party.reconnects - reconnectsAtStart)
        var notes: [SessionNote] = []
        if micTroubleSeconds >= 20 { notes.append(.microphoneTrouble) }
        if microphoneKinds.count > 1, microphoneKinds.contains(OutputRoute.Transport.bluetooth.rawValue) { notes.append(.bluetoothMicSwitched) }
        // On loudspeakers with a film for a good while, and the canceller removing a lot.
        let echo = echoSamples.isEmpty ? 0 : echoSamples.reduce(0, +) / Double(echoSamples.count)
        if speakerFilmSeconds >= 300, echo >= 18 { notes.append(.echoWorkingHard) }
        if playingSeconds >= 120, heldSeconds >= max(60, playingSeconds * 0.1) { notes.append(.filmWaited) }
        r.notes = notes
        r.conversation = conversation(r.films.filter { $0.watchedSeconds >= 30 }.map(\.title))
        r.recaps = recaps(r.films)
        if let started = dropStarted { drops.append(DropRecord(at: started, seconds: nil)) }
        r.drops = drops
        // A call of a few seconds (a mis-click, a test) isn't an evening.
        guard r.duration >= 1 else { return }
        onFinish?(r)
    }

    /// Stops without keeping anything (stats switched off mid-call).
    public func discard() {
        onFinish = nil
        current = nil
        timer?.invalidate()
        timer = nil
        party?.monitor.setRunning(false)
    }

    private func tick() {
        guard var r = current, let party else { return }
        let now = Date()
        let dt = min(5, max(0, now.timeIntervalSince(lastTick ?? now)))
        lastTick = now
        let playback = party.playback
        if party.phase == .together, !party.reconnecting, playback.isLoaded, let name = party.filmName {
            var index = r.films.firstIndex { $0.title == name }
            if index == nil {
                r.films.append(FilmWatch(title: name))
                index = r.films.count - 1
            }
            if let i = index {
                if playback.duration > 0 { r.films[i].duration = playback.duration }
                if playback.intendsToPlay {
                    if playback.isHeld {
                        heldSeconds += dt
                    } else {
                        r.films[i].watchedSeconds += dt
                        playingSeconds += dt
                        r.films[i].furthest = max(r.films[i].furthest, playback.currentTime)
                    }
                }
            }
        }
        let hub = party.hub
        if hub.mode == .live, party.micOn, party.phase == .together {
            switch hub.microphoneState {
            case .noDevice, .accessDenied, .unusable, .unavailable: micTroubleSeconds += dt
            default: break
            }
            // Once every ten seconds is plenty for these.
            ticks += 1
            if ticks % 10 == 1 {
                let audio = hub.diagnostics()
                if let mic = audio.inputDevice?.split(separator: ",").first.map(String.init) {
                    microphoneKinds.insert(mic)
                }
                if hub.outputRoute.kind == .speakers, playback.intendsToPlay, !playback.isHeld, let erle = audio.echoReductionDb {
                    echoSamples.append(erle)
                }
            }
            if hub.outputRoute.kind == .speakers, playback.intendsToPlay, !playback.isHeld { speakerFilmSeconds += dt }
        }
        current = r
    }

    private func noteConnection(_ figures: CallFigures) {
        guard var r = current, let rtt = figures.rttMs else { return }
        r.quality.add(rttMs: rtt, lossPercent: figures.lossPercent ?? 0, jitterMs: figures.jitterMs ?? 0, path: figures.path)
        current = r
    }

    /// Test hook: a microphone of this kind was seen (as `AudioDiagnostics.inputDevice` would say).
    public func noteMicrophoneForTesting(_ kind: String) { microphoneKinds.insert(kind) }
}
