import AppKit
import Combine
import Observation
import SameSofaCore
import SameSofaKit
import SwiftUI

/// Settings ▸ Sounds: this person's own; never sent.
@Observable final class SoundSettings {
    static let shared = SoundSettings()
    static let setKey = "interfaceSounds"
    static let levelKey = "interfaceSoundLevel"

    var set: InterfaceSoundSet {
        didSet { if persists { UserDefaults.standard.set(set.rawValue, forKey: Self.setKey) } }
    }
    var level: InterfaceSoundLevel {
        didSet { if persists { UserDefaults.standard.set(level.rawValue, forKey: Self.levelKey) } }
    }

    /// Scripted runs (`--sounds`) never change the person's own setting.
    @ObservationIgnored private let persists: Bool

    private init() {
        let options = LaunchOptions.shared
        if let forced = options.sounds {
            set = forced
            level = options.soundLevel ?? .normal
            persists = false
        } else {
            set = InterfaceSoundSet(stored: UserDefaults.standard.string(forKey: Self.setKey))
            level = options.soundLevel ?? InterfaceSoundLevel(stored: UserDefaults.standard.string(forKey: Self.levelKey))
            persists = options.soundLevel == nil
        }
    }
}

/// The interface sounds: the Classic set, with the festive set taking
/// the welcome, the partner arriving and the festive reactions while the
/// Christmas theme and its sounds are on. Made in code (Core), played with
/// NSSound on the default output, apart from the call's audio engine, the echo
/// canceller and the film's sound: nothing here ducks, pauses or touches either.
/// Each Mac plays its own from what it already knows; nothing is sent.
@MainActor enum InterfaceSounds {
    private static var cache: [InterfaceSound: NSSound] = [:]
    /// NSSound volume at the "normal" level. Kept low: next to a film and a call, and
    /// on speakers a sound can reach the microphone (the echo canceller has no copy of it).
    static let volume: Float = 0.55

    static func state(filmPlaying: Bool) -> InterfaceSoundState {
        InterfaceSoundState(set: SoundSettings.shared.set, level: SoundSettings.shared.level,
                            festive: Theme.festive && Seasonal.shared.soundsOn,
                            systemUISounds: FestiveSounds.systemUISoundsOn, outputMuted: FestiveSounds.outputMuted,
                            filmPlaying: filmPlaying)
    }

    /// Plays the event's sound if the rules allow it. true: it played.
    @discardableResult
    static func handle(_ event: InterfaceEvent, filmPlaying: Bool = false) -> Bool {
        let state = state(filmPlaying: filmPlaying)
        let cue = InterfaceSoundRules.cue(for: event, in: state)
        #if DEBUG
        if LaunchOptions.shared.logSounds {
            let line = "[samesofa] sound for \(event): " + (cue.map { "\($0.sound.name) at \(String(format: "%.2f", $0.gain))" }
                ?? "none (set \(state.set.rawValue), film playing \(filmPlaying), system UI sounds \(state.systemUISounds), output muted \(state.outputMuted))")
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
        #endif
        guard let cue else { return false }
        play(cue)
        return true
    }

    /// "Can't do that": the Classic nope, or the system's own alert when sounds are off.
    static func refused() {
        if !handle(.refused), SoundSettings.shared.set == .off { NSSound.beep() }
    }

    /// Settings ▸ Sounds ▸ Listen: the start-up sound at the chosen volume (system and mute rules still apply).
    static func preview() { handle(.appOpened(festiveWelcomeDue: false)) }

    private static func play(_ cue: InterfaceCue) {
        let player: NSSound
        if let cached = cache[cue.sound] {
            player = cached
            player.stop()
        } else {
            let data: Data
            switch cue.sound {
            case .classic(let s): data = s.wav()
            case .festive(let s): data = s.wav()
            }
            guard let made = NSSound(data: data) else { return }
            cache[cue.sound] = made
            player = made
        }
        player.volume = volume * Float(cue.gain)
        player.play()
    }

    // MARK: The app opening

    private static var openedThisRun = false

    /// The first screen shows: the start-up sound, once per run (the festive welcome instead, once a day).
    static func lobbyAppeared() {
        guard !openedThisRun else { return }
        openedThisRun = true
        let last = UserDefaults.standard.string(forKey: Seasonal.welcomeKey)
        let now = Seasonal.now
        let due = FestiveSoundPolicy.welcomeDue(lastPlayed: last, now: now)
        let state = state(filmPlaying: false)
        let cue = InterfaceSoundRules.cue(for: .appOpened(festiveWelcomeDue: due), in: state)
        // Only a welcome actually heard counts; scripted runs never mark the person's own day as done.
        if cue?.sound == .festive(.welcome), LaunchOptions.shared.seasonal == nil {
            UserDefaults.standard.set(FestiveSoundPolicy.dayKey(now), forKey: Seasonal.welcomeKey)
        }
        handle(.appOpened(festiveWelcomeDue: due))
    }
}

/// Listens to one room's party and turns what changes into interface events.
/// The party publishes on the main thread; anything that doesn't is moved there.
final class PartySoundWatcher {
    private weak var party: Party?
    private var bag: Set<AnyCancellable> = []
    private var stage: CallStage = .other
    private var joinedAt: Date?
    private var ownMessages = 0
    private var lastTick = Date.distantPast
    private var lastPausedPosition: Double?

    init(party: Party) {
        self.party = party
        stage = Self.stage(party.phase)
        ownMessages = party.chat.log.entries.filter { !$0.fromPartner }.count
        let playback = party.playback

        party.$phase.sink { [weak self] phase in self?.phaseChanged(phase) }.store(in: &bag)
        party.$reconnecting.removeDuplicates().dropFirst().sink { [weak self] on in
            self?.fire(on ? .connectionDropped : .reconnected)
        }.store(in: &bag)
        party.reactionEvents.sink { [weak self] event in
            self?.fire(.reaction(emoji: event.emoji, fromPartner: event.fromPartner))
        }.store(in: &bag)
        party.chat.arrivals.sink { [weak self] _ in self?.fire(.chatReceived) }.store(in: &bag)
        party.chat.$log.sink { [weak self] log in
            guard let self else { return }
            let mine = log.entries.filter { !$0.fromPartner }.count
            if mine > self.ownMessages { self.fire(.chatSent) }
            self.ownMessages = mine
        }.store(in: &bag)
        playback.$isLoaded.removeDuplicates().dropFirst().sink { [weak self] loaded in
            if loaded { self?.fire(.filmLoaded, filmPlaying: false) }
        }.store(in: &bag)
        playback.$intendsToPlay.removeDuplicates().dropFirst().sink { [weak self] playing in
            guard let self, let playback = self.party?.playback, playback.isLoaded else { return }
            if playing {
                self.fire(.play, filmPlaying: false)
            } else {
                // The film running out stops it too: that one says "fin", not "pause".
                DispatchQueue.main.async { [weak self] in
                    guard let self, let playback = self.party?.playback, !playback.reachedEnd else { return }
                    self.fire(.pause, filmPlaying: true)
                }
            }
        }.store(in: &bag)
        playback.$reachedEnd.removeDuplicates().dropFirst().sink { [weak self] ended in
            if ended { self?.fire(.filmFinished, filmPlaying: false) }
        }.store(in: &bag)
        // A seek while paused (from either side) moves the paused position: a tick. While the film
        // plays a seek is silent, so the playing position isn't watched at all.
        playback.$position.sink { [weak self] position in
            guard let self, let playback = self.party?.playback else { return }
            guard playback.isLoaded, !playback.intendsToPlay, !playback.reachedEnd else { self.lastPausedPosition = nil; return }
            defer { self.lastPausedPosition = position }
            guard let last = self.lastPausedPosition, abs(position - last) > 0.25 else { return }
            let now = Date()
            guard now.timeIntervalSince(self.lastTick) > 0.12 else { return }
            self.lastTick = now
            self.fire(.seek, filmPlaying: false)
        }.store(in: &bag)
    }

    private var filmPlaying: Bool {
        guard let playback = party?.playback else { return false }
        return playback.isLoaded && playback.intendsToPlay && !playback.reachedEnd
    }

    private func fire(_ event: InterfaceEvent, filmPlaying: Bool? = nil) {
        let playing = filmPlaying ?? self.filmPlaying
        if Thread.isMainThread {
            MainActor.assumeIsolated { _ = InterfaceSounds.handle(event, filmPlaying: playing) }
        } else {
            Task { @MainActor in InterfaceSounds.handle(event, filmPlaying: playing) }
        }
    }

    private func phaseChanged(_ phase: Party.Phase) {
        let new = Self.stage(phase)
        defer { stage = new }
        guard new != stage, let event = InterfaceSoundRules.event(from: stage, to: new) else { return }
        switch event {
        case .partnerJoined:
            joinedAt = Date()
        case .callConnected:
            guard InterfaceSoundRules.connectedSoundWanted(secondsSincePartnerJoined: joinedAt.map { Date().timeIntervalSince($0) }) else { return }
        default: break
        }
        fire(event)
    }

    static func stage(_ phase: Party.Phase) -> CallStage {
        switch phase {
        case .waitingForPartner: return .waiting
        case .connecting: return .connecting
        case .together: return .together
        case .ended(let message):
            if message.isEmpty { return .other }
            return message.hasPrefix("Your partner") ? .partnerGone : .failed
        case .idle, .creatingRoom, .joining: return .other
        }
    }
}

/// Settings ▸ Sounds.
struct SoundSettingsSection: View {
    @Bindable private var sounds = SoundSettings.shared
    @Bindable private var seasonal = Seasonal.shared

    var body: some View {
        Section {
            Picker("Interface sounds", selection: $sounds.set) {
                Text("Off").tag(InterfaceSoundSet.off)
                Text("Classic").tag(InterfaceSoundSet.classic)
            }
            .pickerStyle(.segmented)
            .help("Classic: little beeps, boings, clicks and chimes, made in the spirit of a 1980s Mac")
            HStack {
                Picker("Volume", selection: $sounds.level) {
                    Text("Quiet").tag(InterfaceSoundLevel.quiet)
                    Text("Normal").tag(InterfaceSoundLevel.normal)
                }
                .pickerStyle(.segmented)
                Button("Listen") { InterfaceSounds.preview() }
                    .help("Plays the start-up sound")
            }
            .disabled(sounds.set == .off)
            Toggle("Festive sounds", isOn: $seasonal.soundsOn)
                .disabled(sounds.set == .off || !seasonal.isOn)
            Text("Classic: a little start-up chime, a knock when your partner arrives and a goodbye when they leave, a bloop when the call connects, clicks for play and pause, a blip for each message, a boing for reactions, a ta-da at the end of the film, a bonk for \"can't do that\", and a soft step down and up if the connection drops and comes back. While the Christmas theme is on, Festive sounds take over the welcome, your partner arriving and the six festive reactions; everything else stays Classic. Off: no sounds at all, festive ones included.")
                .font(.caption).foregroundStyle(.secondary)
            Text("During a film only a reaction, a message from your partner, a pause click and the connection dropping or coming back make a sound, at half the volume; play and seeking are silent. Nothing ever lowers or pauses the film or the call. None when the Mac is muted or \"Play user interface sound effects\" is off in the system's Sound settings. On speakers your partner may faintly hear a sound through your microphone. Only on this Mac; nothing is sent.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text("Sounds") }
    }
}
