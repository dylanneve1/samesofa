import AVFoundation
import Combine
import Foundation
import os
import SameSofaCore

/// Test hook: every buffer of film sound exactly as the player goes on to
/// play it (buffers, frames, channels, position in frames if known).
public typealias FilmAudioMonitor = (UnsafeMutableAudioBufferListPointer, Int, Int, Int64?) -> Void

/// Drives one AVPlayer so that it follows the shared timeline in a SyncEngine.
/// Lives on the main thread.
public final class PlaybackController: ObservableObject {
    public let player = AVPlayer()
    @Published public private(set) var position: Double = 0
    @Published public private(set) var duration: Double = 0
    /// Someone pressed play (even if we are currently held for buffering).
    @Published public private(set) var intendsToPlay = false
    /// Paused because one side is still buffering.
    @Published public private(set) var isHeld = false
    @Published public private(set) var localBuffering = false
    @Published public private(set) var isLoaded = false
    @Published public private(set) var hasVideo = true
    /// The film carries a text subtitle track (from MKV or a .srt, converted to MP4).
    @Published public private(set) var hasSubtitles = false
    @Published public private(set) var subtitlesOn = false
    private var subtitleGroup: AVMediaSelectionGroup?
    /// What is being played (codecs, sizes, bit rates), for the quality readout.
    @Published public private(set) var quality = PlaybackQuality()
    /// Test hook, set before `load`.
    public var filmAudioMonitor: FilmAudioMonitor?
    /// The film ran to its end (until someone plays, seeks or another film is loaded).
    @Published public private(set) var reachedEnd = false
    /// How often the playback speed was nudged to stay in sync (diagnostics).
    public private(set) var nudgeCount = 0
    private var nudge = NudgeState()
    /// The film's frame rate (0 if unknown), for matching the display to it.
    @Published public private(set) var frameRate = 0.0
    /// Let the system apply spatial audio (Dolby Atmos, AirPods) instead of
    /// a plain downmix. Set before `load`.
    public var systemSpatialAudio = false
    /// How often an item's sound was set up (must be once per film) and how
    /// often the playback speed was changed: both make the system rebuild its
    /// audio pipeline, so tests keep an eye on them.
    public private(set) var audioSetupCount = 0
    public private(set) var rateChangeCount = 0
    /// Host: how often the timeline was moved to the player instead of nudging.
    public private(set) var reanchorCount = 0
    private var loadGeneration = 0
    /// Makes the listening tap for the current film, until it has been attached.
    private var listening: (() -> AVAudioMix?)?
    private var hostSlipTicks = 0

    /// The clock the call's echo canceller reads the film's position from (nil: the film is not listened to).
    private var filmClock: CMTimebase?
    /// How often the player gave the film a new clock in mid-film and the canceller was told (diagnostics, tests).
    public private(set) var filmClockChanges = 0

    private func setFilmClock(_ timebase: CMTimebase?) {
        filmClock = timebase
        hub.setFilmTimebase(timebase)
    }

    private func setRate(_ rate: Float) {
        guard player.rate != rate else { return }
        player.rate = rate
        rateChangeCount += 1
    }

    public private(set) var engine: SyncEngine
    private let hub: AudioHub
    /// Shared clock = local clock + offset (0 on the host).
    public internal(set) var clockOffset: Double = 0
    /// Guest: the clock estimate's best round trip and how far off it can be at most (seconds, diagnostics).
    public internal(set) var clockRoundTrip: Double = 0
    public internal(set) var clockUncertainty: Double = 0

    // MARK: Diagnostics (the "sync" log, 1.5.2)

    static let syncLog = Logger(subsystem: "app.samesofa", category: "sync")
    /// Seeks made to correct the gap to the timeline (not asked for by anyone).
    public private(set) var correctionSeekCount = 0
    /// Times the film starved here (stalled) while playing.
    public private(set) var stallCount = 0
    private var stallStartedAt: Double?
    private var lastSyncLogAt: Double = 0
    /// The sound output and what Core Audio says about its latency (refreshed when the output changes).
    public private(set) var outputLatencyReading = OutputLatency.Reading(seconds: 0, transport: .other)
    /// Extra delay of this Mac's sound beyond what the player makes up for
    /// (a manual trim for headphones that under-report their latency):
    /// `defaults write app.samesofa.mac SameSofaAudioDelayMs -int 120`. 0 by default.
    public var extraOutputLatency: Double {
        get { engine.outputLatency }
        set { engine.outputLatency = max(-0.5, min(0.5, newValue)) }
    }

    /// How far this side's film is from the timeline right now (seconds, positive: ahead), nil when not playing.
    public var offsetFromTimeline: Double? {
        guard !seeking, localNow() > pendingStartUntil else { return nil }
        return engine.offset(actualPosition: currentTime, now: sharedNow)
    }

    /// Guest: how far this side's film is from the host's, from the last heartbeat (seconds, positive: ahead).
    public func offsetFromPartner(roundTrip: Double) -> Double? {
        guard let remote = remoteActual, engine.effectivePlaying, !seeking, localNow() > pendingStartUntil else { return nil }
        let age = sharedNow - remote.sharedTime
        guard age >= 0, age < 3 else { return nil }
        return currentTime - engine.outputLatency - (remote.position + age + roundTrip / 2)
    }
    var send: ((ControlMessage) -> Void)?
    /// Guest only: is there enough film downloaded ahead of `position`?
    var hasEnoughAhead: ((Double) -> Bool)?
    /// Last position the other side reported (heartbeat), for diagnostics/tests.
    public private(set) var remoteActual: (position: Double, sharedTime: Double)?

    private var timer: Timer?
    private var seeking = false
    private var pendingStartUntil: Double = 0
    private var lastSeekAt: Double = -10
    private var lastCorrectionAt: Double = 0
    private var stallWatch: (position: Double, since: Double)?
    private var lastHeartbeat: Double = 0
    private var correctionSeeks: [Double] = []
    private var observers: [NSKeyValueObservation] = []
    private var stallObserver: NSObjectProtocol?

    public init(role: PeerRole, hub: AudioHub) {
        engine = SyncEngine(role: role)
        self.hub = hub
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        // The film's sound goes straight from the player to the normal sound
        // output; nothing of ours sits in between.
        player.volume = hub.filmVolume
        if hub.mode == .synthetic { player.isMuted = true }
        engine.outputLatency = max(-0.5, min(0.5, Double(UserDefaults.standard.integer(forKey: "SameSofaAudioDelayMs")) / 1000))
        outputLatencyReading = OutputLatency.current()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    deinit { timer?.invalidate() }

    public static func hostClockNow() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    /// Test hook: pretend this machine's clock is off by this many seconds,
    /// to exercise clock synchronisation inside one process.
    public var testClockSkew: Double = 0
    /// This side's clock (seconds).
    public func localNow() -> Double { Self.hostClockNow() + testClockSkew }
    public var sharedNow: Double { localNow() + clockOffset }
    public private(set) var holdCount = 0

    // MARK: Loading

    public func load(asset: AVURLAsset) {
        // A film already in the player stops here, not when the new one happens to be ready.
        if player.currentItem != nil { unload() }
        isLoaded = false
        loadGeneration += 1
        let generation = loadGeneration
        Task { [weak self] in
            let duration = (try? await asset.load(.duration))?.seconds ?? 0
            let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            let quality = await PlaybackQuality.describe(video: videoTracks.first, audio: audioTracks.first)
            var roles: [ChannelRole]?
            if let format = (try? await audioTracks.first?.load(.formatDescriptions))?.first {
                roles = ChannelLayoutReader.roles(for: format)
            }
            let channelRoles = roles
            let frameRate = Double((try? await videoTracks.first?.load(.nominalFrameRate)) ?? 0)
            await MainActor.run {
                guard let self, self.loadGeneration == generation else { return }
                // Everything about the item's sound is decided here, once,
                // before the player gets the item: changing it later makes the
                // system rebuild its audio pipeline (audible with Dolby
                // Atmos and other spatial formats).
                let item = AVPlayerItem(asset: asset)
                // Plain resampling: bit-transparent at normal speed, and free of
                // the artefacts of time stretching during a guest's rare, tiny sync nudges.
                item.audioTimePitchAlgorithm = .varispeed
                item.preferredForwardBufferDuration = 20
                if self.systemSpatialAudio {
                    // The system decides (Dolby Atmos, spatial audio with AirPods...).
                    // Nothing listens in, so the film cannot be removed from the microphone.
                    self.setFilmClock(nil)
                } else {
                    // A plain stereo or multichannel signal, folded down by the
                    // system when the output has fewer channels.
                    item.allowedAudioSpatializationFormats = []
                    // Listen in (a copy only: the sound itself is not touched)
                    // so the film can be removed from the microphone during a
                    // call, with speakers and headphones alike.
                    self.listening = audioTracks.first.map { track in
                        { [hub = self.hub, monitor = self.filmAudioMonitor] in FilmAudioTap.audioMix(for: track, roles: channelRoles, hub: hub, monitor: monitor) }
                    }
                    if self.hub.wantsFilmReference, let mix = self.listening?() {
                        item.audioMix = mix
                        self.listening = nil
                        self.setFilmClock(item.timebase)
                    } else {
                        self.setFilmClock(nil)
                    }
                }
                self.audioSetupCount += 1
                self.subtitleGroup = legible
                self.hasSubtitles = !(legible?.options.isEmpty ?? true)
                // Off by default; the toggle in the controls turns them on.
                if let legible { item.select(nil, in: legible) }
                self.subtitlesOn = false
                self.duration = duration.isFinite ? duration : 0
                self.hasVideo = !videoTracks.isEmpty
                self.quality = quality
                self.frameRate = frameRate
                self.stallObserver.map(NotificationCenter.default.removeObserver)
                self.stallObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main) { [weak self] _ in
                    self?.playerStalled()
                }
                self.observers = [item.observe(\.status) { [weak self] item, _ in
                    // Only for the item the player holds now: a film replaced or unloaded in the meantime must not count as loaded.
                    DispatchQueue.main.async { if item.status == .readyToPlay, self?.player.currentItem === item { self?.isLoaded = true; self?.apply() } }
                }]
                self.player.replaceCurrentItem(with: item)
            }
        }
    }

    /// The sound output changed. If nothing listens to the film yet, start
    /// listening (once; it is never removed again for this film).
    public func soundOutputChanged() {
        let before = outputLatencyReading
        outputLatencyReading = OutputLatency.current()
        if outputLatencyReading != before {
            Self.syncLog.log("sync output changed: \(self.outputLatencyReading.transport.rawValue, privacy: .public), latency \(Int((self.outputLatencyReading.seconds * 1000).rounded()), privacy: .public) ms (was \(before.transport.rawValue, privacy: .public), \(Int((before.seconds * 1000).rounded()), privacy: .public) ms)")
            // The player rebuilds its sound for the new output: check the gap again at once.
            lastCorrectionAt = 0
        }
        guard hub.wantsFilmReference, let item = player.currentItem, item.audioMix == nil, let mix = listening?() else { return }
        listening = nil
        item.audioMix = mix
        audioSetupCount += 1
        setFilmClock(item.timebase)
    }

    /// Shows or hides the film's subtitles (each side chooses for itself).
    public func setSubtitles(_ on: Bool) {
        guard let group = subtitleGroup, let item = player.currentItem else { return }
        item.select(on ? group.options.first : nil, in: group)
        subtitlesOn = on && !group.options.isEmpty
    }

    /// The subtitle option the player is showing, if any (for tests).
    public var selectedSubtitle: AVMediaSelectionOption? {
        guard let group = subtitleGroup else { return nil }
        return player.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
    }

    public func unload() {
        hasSubtitles = false
        subtitlesOn = false
        subtitleGroup = nil
        loadGeneration += 1
        listening = nil
        player.pause()
        stallObserver.map(NotificationCenter.default.removeObserver)
        stallObserver = nil
        player.replaceCurrentItem(with: nil)
        setFilmClock(nil)
        frameRate = 0
        quality = PlaybackQuality()
        observers = []
        isLoaded = false
    }

    // MARK: Another film in the same room

    private func forgetFilm() {
        unload()
        reachedEnd = false
        hasEnoughAhead = nil
        nudge.reset()
        hostSlipTicks = 0
        pendingStartUntil = 0
        stallWatch = nil
        correctionSeeks = []
        remoteActual = nil
        position = 0
        duration = 0
        hasVideo = true
    }

    /// Host: the film is over (another one follows, or none). The player is
    /// emptied and a fresh timeline starts, paused at the beginning, with
    /// sequence numbers above everything sent for the film before.
    @discardableResult
    func startOver(partnerLoading: Bool = false) -> Timeline {
        forgetFilm()
        let timeline = engine.startOver(now: sharedNow, partnerLoading: partnerLoading)
        publishState()
        return timeline
    }

    /// Guest: the host said the film is over; the next timeline starts at `seq`.
    func startOver(at seq: Int) {
        forgetFilm()
        engine.startOver(at: seq)
        publishState()
    }

    // MARK: User actions (from either side's UI)

    public func togglePlay() { intendsToPlay ? pause() : play() }

    public func play() {
        reachedEnd = false
        let t = engine.play(now: sharedNow)
        send?(.timeline(t))
        apply()
    }

    public func pause() {
        let t = engine.pause(now: sharedNow, at: currentTime)
        send?(.timeline(t))
        apply()
    }

    public func seek(to seconds: Double) {
        reachedEnd = false
        let clamped = max(0, duration > 0 ? min(seconds, duration - 0.5) : seconds)
        let t = engine.seek(to: clamped, now: sharedNow)
        send?(.timeline(t))
        position = clamped
        apply()
        holdIfUnbuffered(at: clamped)
    }

    public func skip(by delta: Double) { seek(to: engine.targetPosition(at: sharedNow) + delta) }

    // MARK: From the other side

    /// Test hook: every timeline that arrives from the other side, and whether it was adopted.
    public var onRemoteTimeline: ((Timeline, Bool) -> Void)?

    /// How often a command given here lost a tie and was given again (diagnostics, tests).
    public private(set) var reissuedCommands = 0
    /// Test hook: behave like 1.2.1, where such a command was silently dropped.
    public var reissuesLostCommands = true

    func receive(_ timeline: Timeline) {
        let adopted = engine.receive(timeline)
        onRemoteTimeline?(timeline, adopted)
        if adopted {
            if let command = engine.takeOverriddenCommand(), reissuesLostCommands {
                // The other side changed the timeline at the same moment
                // without having seen what was pressed here: press it again on top.
                reissuedCommands += 1
                Log.debug("\(engine.role) command \(command) lost a tie; giving it again")
                switch command {
                case .play: play()
                case .pause: pause()
                case .seek(let position): seek(to: position)
                }
                return
            }
            apply()
            holdIfUnbuffered(at: engine.targetPosition(at: sharedNow))
        }
    }

    func receiveHeartbeat(_ timeline: Timeline, actual: Double) {
        remoteActual = (actual, sharedNow)
        receive(timeline)
    }

    func remoteBuffering(_ buffering: Bool, at remotePosition: Double) {
        if buffering { holdCount += 1 }
        // Resume from whichever side stopped earlier, so nobody misses a moment.
        let position = buffering ? min(currentTime, remotePosition) : currentTime
        if let restart = engine.setRemoteBuffering(buffering, now: sharedNow, actualPosition: position) {
            send?(.timeline(restart))
        }
        apply()
    }

    /// After a reconnect: the partner's film stopped at `position`. If that
    /// is earlier than where this side stopped, the restart is from there.
    func partnerStopped(at position: Double) {
        engine.lowerHeldPosition(to: position)
        apply()
    }

    /// Clears hold state, e.g. when the other person leaves.
    func resetRemote() {
        _ = engine.setRemoteBuffering(false, now: sharedNow, actualPosition: currentTime)
        apply()
    }

    // MARK: Applying the timeline

    public var currentTime: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : 0
    }

    private func publishState() {
        intendsToPlay = engine.timeline.playing
        isHeld = engine.isHeld
        localBuffering = engine.localBuffering
    }

    func apply() {
        publishState()
        guard player.currentItem != nil else { return }
        // Whatever follows sets the player's speed itself: a nudge under way is over.
        nudge.reset()
        let now = sharedNow
        let target = engine.targetPosition(at: now)
        Log.debug("\(engine.role) apply playing=\(engine.timeline.playing) effective=\(engine.effectivePlaying) held=\(engine.isHeld) target=\(String(format: "%.2f", target)) actual=\(String(format: "%.2f", currentTime)) anchorIn=\(String(format: "%.2f", engine.timeline.anchor - now))")
        guard engine.effectivePlaying else {
            pendingStartUntil = 0
            setRate(0)
            if abs(currentTime - target) > 0.04 { seekPrecisely(to: target, thenPlay: false) }
            return
        }
        let anchorLocal = engine.timeline.anchor - clockOffset
        let local = localNow()
        if anchorLocal > local + 0.03 {
            // Scheduled start: be at the right frame and start at the same instant as the other side.
            startSynced(atLocal: anchorLocal)
        } else if abs(currentTime - engine.outputLatency - target) > 0.5 {
            logSeek("far off when the timeline changed", gap: currentTime - engine.outputLatency - target)
            startSynced(atLocal: local + 0.5)
        } else {
            setRate(1)
        }
    }

    /// Seeks to wherever the timeline will be at local time `startLocal` and
    /// starts playing exactly then. Precise seeks in films with sparse
    /// keyframes can be slow; if the seek finishes too late, it tries again
    /// with a longer lead instead of starting behind.
    private func startSynced(atLocal startLocal: Double, attempt: Int = 0) {
        let timeline = engine.timeline
        let startShared = startLocal + clockOffset
        let position = engine.targetPosition(at: startShared) + engine.outputLatency
        nudge.reset()
        setRate(0)
        pendingStartUntil = startLocal + 0.4
        let began = localNow()
        seekPrecisely(to: position, thenPlay: false) { [weak self] in
            guard let self, self.engine.timeline == timeline, self.engine.effectivePlaying else { return }
            let local = self.localNow()
            Log.debug("\(self.engine.role) seek done after \(String(format: "%.2f", local - began)) s, start in \(String(format: "%.2f", startLocal - local)) s")
            if local > startLocal - 0.01 {
                guard attempt < 4 else { self.setRate(1); return }
                Self.syncLog.log("sync start: the seek took \(Int(((local - began) * 1000).rounded()), privacy: .public) ms, past the start time; trying again with a longer lead (attempt \(attempt + 1, privacy: .public))")
                let took = local - began
                self.startSynced(atLocal: local + min(3, max(0.5, took * 1.5)), attempt: attempt + 1)
                return
            }
            let hostTime = CMTime(seconds: startLocal - self.testClockSkew, preferredTimescale: 1_000_000_000)
            self.player.setRate(1, time: CMTime(seconds: position, preferredTimescale: 600), atHostTime: hostTime)
            self.rateChangeCount += 1
        }
    }

    private func seekPrecisely(to seconds: Double, thenPlay: Bool, completion: (() -> Void)? = nil) {
        seeking = true
        lastSeekAt = localNow()
        position = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self else { return }
                self.seeking = false
                guard finished else { return }
                if let completion { completion() } else if thenPlay, self.engine.effectivePlaying { self.setRate(1) }
                self.stallWatch = nil
            }
        }
    }

    // MARK: Periodic work

    private func tick() {
        let now = sharedNow
        let local = localNow()
        let actual = currentTime
        if !seeking { position = actual }
        guard player.currentItem != nil else { return }

        // When the sound output changes, the player may rebuild its pipeline and give the item a
        // new clock; the old one then stands still. The echo canceller must follow, or it would
        // stop hearing the film for the rest of it.
        if let known = filmClock, let current = player.currentItem?.timebase, current !== known {
            filmClockChanges += 1
            Log.debug("\(engine.role) the film has a new clock; telling the echo canceller")
            setFilmClock(current)
        }

        // The end of the film: the host stops the timeline there (for both), instead of
        // both players standing at the end of a film that is still "playing".
        if engine.role == .host, isLoaded, duration > 1, engine.effectivePlaying, !seeking, actual >= duration - 0.25 {
            let t = engine.pause(now: now, at: duration)
            send?(.timeline(t))
            apply()
            reachedEnd = true
        }

        // Host heartbeat.
        if engine.role == .host, local - lastHeartbeat >= 1 {
            lastHeartbeat = local
            send?(.heartbeat(engine.timeline, actualPosition: actual))
        }

        checkBuffering(now: now, local: local, actual: actual)
        logSyncIfDue(local: local)

        // Drift correction, at most every half second and not mid-seek/start.
        guard !seeking, local > pendingStartUntil, local - lastCorrectionAt >= 0.5 else { return }
        lastCorrectionAt = local
        switch engine.correction(actualPosition: actual, now: now, nudging: nudge.isNudging) {
        case .none(let rate):
            nudge.reset()
            hostSlipTicks = 0
            setRate(Float(rate))
        case .adjustRate(let rate):
            if engine.role == .host {
                // The host is the reference and never changes speed. If its
                // player has slipped (and stays off for a second), the
                // timeline moves to the player and the guest follows.
                hostSlipTicks += 1
                if hostSlipTicks >= 2 {
                    hostSlipTicks = 0
                    reanchorCount += 1
                    let gap = Int(((actual - engine.outputLatency - engine.targetPosition(at: now)) * 1000).rounded())
                    Self.syncLog.log("sync host: the player slipped \(gap, privacy: .public) ms; moving the timeline to it")
                    send?(.timeline(engine.reanchor(now: now, actualPosition: actual)))
                }
            } else if let speed = nudge.adjust(to: rate) {
                // One speed for the whole correction, chosen at its start and
                // held until the gap is closed: every change of speed is a
                // small disturbance in itself.
                nudgeCount += 1
                setRate(Float(speed))
                let gap = Int(((actual - engine.outputLatency - engine.targetPosition(at: now)) * 1000).rounded())
                Self.syncLog.log("sync nudge: speed \(speed, format: .fixed(precision: 4), privacy: .public) for a gap of \(gap, privacy: .public) ms")
            }
        case .seek(let target):
            nudge.reset()
            hostSlipTicks = 0
            guard local - lastSeekAt > 1.5 else { return }
            if engine.effectivePlaying {
                let gap = actual - engine.outputLatency - engine.targetPosition(at: now)
                // Falling behind because the film hasn't arrived yet is buffering,
                // not drift: seeking forward into missing data would just stall again.
                correctionSeeks = correctionSeeks.filter { local - $0 < 8 } + [local]
                if !(hasEnoughAhead?(target) ?? true) || correctionSeeks.count >= 3 {
                    correctionSeeks.removeAll()
                    Self.syncLog.log("sync hold: \(Int((gap * 1000).rounded()), privacy: .public) ms off and the film is not here yet (or keeps slipping); holding both sides")
                    holdCount += 1
                    _ = engine.setLocalBuffering(true, now: now, actualPosition: actual)
                    send?(.buffering(true, position: actual))
                    apply()
                    return
                }
                correctionSeekCount += 1
                logSeek("correction", gap: gap)
                startSynced(atLocal: local + 0.5)
            } else {
                seekPrecisely(to: target, thenPlay: false)
            }
        }
        publishState()
    }

    /// A seek to a place the film hasn't reached yet: show buffering at once (both
    /// sides pause together) and start fetching there, instead of waiting to notice a stall.
    private func holdIfUnbuffered(at target: Double) {
        guard let hasEnoughAhead, !engine.localBuffering, player.currentItem != nil, abs(target - currentTime) > 2, !hasEnoughAhead(target) else { return }
        holdCount += 1
        _ = engine.setLocalBuffering(true, now: sharedNow, actualPosition: target)
        send?(.buffering(true, position: target))
        seekPrecisely(to: target, thenPlay: false)
        apply()
    }

    private func checkBuffering(now: Double, local: Double, actual: Double) {
        let item = player.currentItem
        let ready = item?.status == .readyToPlay
        if !engine.localBuffering {
            var starved = !ready && engine.role == .guest
            if engine.effectivePlaying, !seeking, local > pendingStartUntil {
                if let watch = stallWatch, abs(actual - watch.position) < 0.05 {
                    // 1.5.2: half a second (was 1): the other side plays on meanwhile, and that is heard.
                    if local - watch.since > 0.5, !(hasEnoughAhead?(actual) ?? true) || item?.isPlaybackBufferEmpty == true { starved = true }
                    if local - watch.since > 3.0 { starved = true }
                } else {
                    stallWatch = (actual, local)
                }
            } else {
                stallWatch = nil
            }
            if starved {
                beginStall(position: actual, why: ready ? "no progress" : "not ready")
                holdCount += 1
                _ = engine.setLocalBuffering(true, now: now, actualPosition: actual)
                send?(.buffering(true, position: actual))
                apply()
            }
        } else {
            let enough = ready && (hasEnoughAhead?(actual) ?? true)
            if enough {
                stallWatch = nil
                endStall(position: actual)
                let restart = engine.setLocalBuffering(false, now: now, actualPosition: actual)
                send?(.buffering(false, position: actual))
                if let restart { send?(.timeline(restart)) }
                apply()
            }
        }
    }

    /// Guest: before the film is ready it counts as buffering.
    func startBuffering() {
        _ = engine.setLocalBuffering(true, now: sharedNow, actualPosition: 0)
        publishState()
    }
    // MARK: Stalls and the sync log (1.5.2)

    /// The player says it ran out of film: hold both sides at once instead
    /// of noticing a second later (meanwhile the other side plays on, and
    /// the restart then has to go back further).
    private func playerStalled() {
        guard player.currentItem != nil, engine.effectivePlaying, !engine.localBuffering, !seeking else { return }
        let local = localNow()
        guard local > pendingStartUntil else { return }
        let actual = currentTime
        beginStall(position: actual, why: "the player stalled")
        holdCount += 1
        _ = engine.setLocalBuffering(true, now: sharedNow, actualPosition: actual)
        send?(.buffering(true, position: actual))
        apply()
    }

    private func beginStall(position: Double, why: StaticString) {
        stallCount += 1
        stallStartedAt = localNow()
        Self.syncLog.log("sync stall at \(position, format: .fixed(precision: 2), privacy: .public) s (\(String(describing: why), privacy: .public)); holding both sides")
    }

    private func endStall(position: Double) {
        // (Waiting for the film before it first plays is not a stall.)
        guard let started = stallStartedAt else { return }
        let lasted = localNow() - started
        stallStartedAt = nil
        Self.syncLog.log("sync stall over at \(position, format: .fixed(precision: 2), privacy: .public) s after \(Int((lasted * 1000).rounded()), privacy: .public) ms")
    }

    private func logSeek(_ reason: StaticString, gap: Double) {
        Self.syncLog.log("sync seek (\(String(describing: reason), privacy: .public)): \(Int((gap * 1000).rounded()), privacy: .public) ms off at \(self.currentTime, format: .fixed(precision: 2), privacy: .public) s")
    }

    /// Every 10 s while a film is meant to play: the figures needed to tell
    /// from the log afterwards whether the two sides were together.
    /// 99999 stands for "no figure" (not playing, no heartbeat yet).
    private func logSyncIfDue(local: Double) {
        guard engine.timeline.playing, local - lastSyncLogAt >= 10 else { return }
        lastSyncLogAt = local
        let ms = { (v: Double?) -> Int in v.map { Int(($0 * 1000).rounded()) } ?? 99999 }
        let role = engine.role == .host ? "host" : "guest"
        let position = currentTime
        let vsTimeline = ms(offsetFromTimeline)
        let vsHost = engine.role == .guest ? ms(offsetFromPartner(roundTrip: clockRoundTrip)) : 0
        let clock = clockOffset * 1000
        let rtt = ms(clockRoundTrip), uncertainty = ms(clockUncertainty)
        let speed = Double(player.rate)
        let route = outputLatencyReading
        let latency = ms(route.seconds), trim = ms(engine.outputLatency)
        let (nudges, seeks, reanchors, holds, stalls, held) = (nudgeCount, correctionSeekCount, reanchorCount, holdCount, stallCount, engine.isHeld)
        Self.syncLog.log("sync \(role, privacy: .public) at \(position, format: .fixed(precision: 1), privacy: .public) s: vs timeline \(vsTimeline, privacy: .public) ms, vs host \(vsHost, privacy: .public) ms, clock offset \(clock, format: .fixed(precision: 1), privacy: .public) ms, rtt \(rtt, privacy: .public) ms, uncertainty \(uncertainty, privacy: .public) ms, speed \(speed, format: .fixed(precision: 4), privacy: .public), nudges \(nudges, privacy: .public), correction seeks \(seeks, privacy: .public), reanchors \(reanchors, privacy: .public), holds \(holds, privacy: .public), stalls \(stalls, privacy: .public), held \(held, privacy: .public), output \(route.transport.rawValue, privacy: .public) latency \(latency, privacy: .public) ms, trim \(trim, privacy: .public) ms")
    }
}
