import AppKit
import AVFoundation
import Combine
import ImageIO
import SameSofaCore
import SameSofaKit
import SameSofaVideo
import SwiftUI
import UniformTypeIdentifiers

/// Settings the user (well, the technical one of the two) can change.
final class AppSettings: ObservableObject {
    static let placeholderServer = "wss://CHANGE-ME.example"

    /// Baked in at build time by scripts/build.sh (SAMESOFA_SERVER_URL), else the placeholder.
    static var builtInServer: String {
        (Bundle.main.object(forInfoDictionaryKey: "SameSofaDefaultServerURL") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? placeholderServer
    }

    /// A TURN relay baked in at build time by scripts/build.sh (SAMESOFA_TURN_URL,
    /// SAMESOFA_TURN_USERNAME, SAMESOFA_TURN_CREDENTIAL), if any. Used while the
    /// TURN server field in Settings is empty; never shown there.
    static var builtInRelay: (url: String, username: String, credential: String)? {
        func value(_ key: String) -> String { (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? "" }
        let url = value("SameSofaDefaultTurnURL")
        return url.isEmpty ? nil : (url, value("SameSofaDefaultTurnUsername"), value("SameSofaDefaultTurnCredential"))
    }

    private let defaults = UserDefaults.standard
    @Published var serverURL: String { didSet { defaults.set(serverURL, forKey: "serverURL") } }
    @Published var stunURLs: String { didSet { defaults.set(stunURLs, forKey: "stunURLs") } }
    @Published var turnURL: String { didSet { defaults.set(turnURL, forKey: "turnURL") } }
    @Published var turnUsername: String { didSet { defaults.set(turnUsername, forKey: "turnUsername") } }
    @Published var turnCredential: String { didSet { defaults.set(turnCredential, forKey: "turnCredential") } }
    /// Leave spatial audio (Dolby Atmos, AirPods) to the system instead of a plain downmix.
    @Published var systemSpatialAudio: Bool { didSet { defaults.set(systemSpatialAudio, forKey: "systemSpatialAudio") } }
    /// Apple's voice processing on loudspeakers (standard), or SameSofa's echo canceller only.
    @Published var echoCancellation: EchoCancellationMode { didSet { defaults.set(echoCancellation.rawValue, forKey: "echoCancellation") } }
    /// Which microphone a call records from: automatic (built-in rather than a Bluetooth headset's), the system's default, or a device.
    @Published var microphoneChoice: MicrophoneChoice { didSet { defaults.set(microphoneChoice.stored, forKey: "microphone") } }
    /// Ask variable-refresh displays to follow the film's frame rate.
    @Published var matchFrameRate: Bool { didSet { defaults.set(matchFrameRate, forKey: "matchFrameRate") } }
    /// "automatic" or "off": in full screen, switch a fixed-rate display to a refresh rate that suits the film.
    @Published var displayMatch: String { didSet { defaults.set(displayMatch, forKey: "displayMatch") } }

    /// How much disk space films kept for resuming may take, in GB (0: keep nothing).
    @Published var keepFilmsGB: Double { didSet { defaults.set(keepFilmsGB, forKey: "keepFilmsGB") } }

    /// Camera effects (background, look) on what this Mac sends.
    @Published var videoEffects: VideoEffectsSettings { didSet { defaults.set(videoEffects.encoded, forKey: "videoEffects") } }

    /// Keep "Our sofa" stats (on this Mac only).
    @Published var statsEnabled: Bool { didSet { defaults.set(statsEnabled, forKey: "statsEnabled") } }
    /// Conversation notes: this person says yes (off unless switched on; they run only when both partners say yes).
    @Published var conversationNotes: Bool { didSet { defaults.set(conversationNotes, forKey: "conversationNotes") } }
    /// Sofa sparkles (1.6): sparks, film trivia and the evening's line, from the on-device model. Off unless switched on.
    @Published var sofaSparkles: Bool { didSet { defaults.set(sofaSparkles, forKey: "sofaSparkles") } }

    init() {
        serverURL = defaults.string(forKey: "serverURL") ?? AppSettings.builtInServer
        stunURLs = defaults.string(forKey: "stunURLs") ?? IceSettings.defaultSTUN.joined(separator: ", ")
        turnURL = defaults.string(forKey: "turnURL") ?? ""
        turnUsername = defaults.string(forKey: "turnUsername") ?? ""
        turnCredential = defaults.string(forKey: "turnCredential") ?? ""
        systemSpatialAudio = defaults.bool(forKey: "systemSpatialAudio")
        echoCancellation = EchoCancellationMode(stored: defaults.string(forKey: "echoCancellation"))
        microphoneChoice = MicrophoneChoice(stored: defaults.string(forKey: "microphone"))
        matchFrameRate = defaults.object(forKey: "matchFrameRate") as? Bool ?? true
        displayMatch = defaults.string(forKey: "displayMatch") ?? "automatic"
        keepFilmsGB = defaults.object(forKey: "keepFilmsGB") as? Double ?? Double(FilmCachePolicy.defaultCapacity >> 30)
        statsEnabled = defaults.object(forKey: "statsEnabled") as? Bool ?? true
        conversationNotes = LaunchOptions.shared.isScripted ? LaunchOptions.shared.notes : defaults.bool(forKey: "conversationNotes")
        sofaSparkles = LaunchOptions.shared.isScripted ? false : defaults.bool(forKey: "sofaSparkles")
        // Scripted runs (tests, screenshots) start from what they are given, not from this Mac's choice.
        videoEffects = LaunchOptions.shared.isScripted ? (LaunchOptions.shared.effects ?? VideoEffectsSettings())
            : VideoEffectsSettings.decode(defaults.data(forKey: "videoEffects"))
        // A command-line override is handy for testing two copies on one Mac.
        if let override = LaunchOptions.shared.server { serverURL = override }
    }

    var isConfigured: Bool {
        guard let url = URL(string: serverURL), let scheme = url.scheme, ["ws", "wss"].contains(scheme) else { return false }
        return !serverURL.contains("CHANGE-ME")
    }

    /// The user's own relay if the TURN server field is filled in, else the built-in one, else none.
    var ice: IceSettings {
        let stun = stunURLs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if turnURL.trimmingCharacters(in: .whitespaces).isEmpty, let relay = Self.builtInRelay {
            return IceSettings(stunURLs: stun, turnURL: relay.url, turnUsername: relay.username, turnCredential: relay.credential)
        }
        return IceSettings(stunURLs: stun, turnURL: turnURL, turnUsername: turnUsername, turnCredential: turnCredential)
    }
}

/// Command-line switches, used for demos, screenshots and testing two copies
/// on one Mac. Normal users never see these.
struct LaunchOptions {
    static let shared = LaunchOptions()
    var server: String?
    var hostFilm: URL?
    var joinCode: String?
    var codeFile: URL?
    /// Synthetic camera and microphone, no audio hardware.
    var synthetic = false
    var label = "Me"
    var autoPlay = false
    /// Screenshots only: the host starts the film before anyone has joined.
    var playAlone = false
    /// Turn subtitles on as soon as the film has them.
    var subtitles = false
    /// Screenshots only: open on a given screen with a partly typed code.
    var screen: String?
    /// Screenshots only: open "quality", "acknowledgements", "about", "shortcuts" or "settings" without a click.
    var show: String?
    var prefill: String?
    /// Self-test: deliver these key presses to the join screen through the
    /// window (not the system), and record what code the app tried to join.
    var typeTest: String?
    var typeTestOutput: URL?
    /// Screenshots only: with `--show settings`, press "Test connection" by itself; the result is also written to this file.
    var testConnectionOutput: String?
    /// Scripted runs never change the display's refresh rate unless this is given.
    var allowDisplayMatch = false
    /// Host: open a room without a film.
    var room = false
    /// Things to do by themselves once the two are together (or, with `--script-alone`, once the room is
    /// open), for tests and screenshots: "8:film=/path/a.mp4;20:close;25:film=/path/b.mkv;40:drop;50:leave".
    /// Seconds count from that moment. Actions: film=<path>, close, play, pause, seek=<seconds>, drop,
    /// camera=on|off, mic=on|off, queue=<path>, next, cancelnext, react=<emoji>, say=<chat message>, leave.
    var script: [(after: Double, action: String, argument: String)] = []
    var scriptAlone = false
    /// Camera effects to start with: "blur", "blur=0.3", "preset=dusk", "custom=/path.jpg", "look=warm", comma-separated.
    var effects: VideoEffectsSettings?
    /// Stats in this file instead of memory (scripted runs never touch the real ones).
    var statsFile: URL?
    /// Screenshots: "Our sofa" filled with made-up evenings.
    var statsDemo = false
    /// Scripted runs: say yes to conversation notes, and what "is said" ("3:Hello|8:Let's go"), as no microphone is used.
    var notes = false
    var notesScript: String?
    /// Screenshots: the main window's content size, e.g. "820x520".
    var windowSize: CGSize?
    /// Scripted runs: the seasonal theme "on", "off" or "auto", without touching the person's own setting.
    var seasonal: SeasonalThemeSetting?
    /// Screenshots and CPU measurements: the snow keeps falling even when the window counts as hidden (a locked screen).
    var keepSnowing = false
    /// Scripted runs: the festive sounds "on" or "off", without touching the person's own setting.
    var festiveSounds: Bool?
    /// Scripted runs: the interface sounds "off" or "classic" and their volume, without touching the person's own setting.
    var sounds: InterfaceSoundSet?
    var soundLevel: InterfaceSoundLevel?
    #if DEBUG
    /// Screenshots: the theme believes it is this day ("2026-12-25").
    var today: Date?
    /// Screenshots: festive reactions stand still this many seconds into their flight.
    var freezeReactions: Double?
    /// Tests: print each interface sound as it is asked for, and whether it plays.
    var logSounds = false
    /// Renders the winter Dock icon from an .icns to a PNG, then quits: "base.icns,out.png"; or, with one path,
    /// saves the icon the running app has set for its Dock tile there.
    var renderDockIcon: String?
    #endif

    init() {
        var args = ArraySlice(CommandLine.arguments.dropFirst())
        while let key = args.popFirst() {
            switch key {
            case "--server": server = args.popFirst()
            case "--host": hostFilm = args.popFirst().map { URL(fileURLWithPath: $0) }
            case "--join": joinCode = args.popFirst()
            case "--code-file": codeFile = args.popFirst().map { URL(fileURLWithPath: $0) }
            case "--synthetic": synthetic = true
            case "--label": label = args.popFirst() ?? label
            case "--autoplay": autoPlay = true
            case "--play-alone": playAlone = true
            case "--subtitles": subtitles = true
            case "--screen": screen = args.popFirst()
            case "--show": show = args.popFirst()
            case "--prefill": prefill = args.popFirst()
            case "--type-test": typeTest = args.popFirst()
            case "--type-test-output": typeTestOutput = args.popFirst().map { URL(fileURLWithPath: $0) }
            case "--allow-display-match": allowDisplayMatch = true
            case "--test-connection": testConnectionOutput = args.popFirst()
            case "--room": room = true
            case "--script-alone": scriptAlone = true
            case "--stats-file": statsFile = args.popFirst().map { URL(fileURLWithPath: $0) }
            case "--stats-demo": statsDemo = true
            case "--notes": notes = true
            case "--keep-snowing": keepSnowing = true
            case "--festive-sounds": festiveSounds = args.popFirst() != "off"
            case "--sounds": sounds = args.popFirst().flatMap(InterfaceSoundSet.init(rawValue:))
            case "--sound-level": soundLevel = args.popFirst().flatMap(InterfaceSoundLevel.init(rawValue:))
            #if DEBUG
            case "--today":
                let f = DateFormatter()
                f.calendar = Calendar(identifier: .gregorian)
                f.dateFormat = "yyyy-MM-dd HH:mm"
                today = args.popFirst().flatMap { f.date(from: "\($0) 19:30") }
            case "--freeze-reactions": freezeReactions = args.popFirst().flatMap(Double.init)
            case "--log-sounds": logSounds = true
            case "--render-dock-icon": renderDockIcon = args.popFirst()
            #endif
            case "--seasonal":
                switch args.popFirst() {
                case "on": seasonal = .alwaysOn
                case "off": seasonal = .off
                default: seasonal = .automatic
                }
            case "--window-size":
                let parts = (args.popFirst() ?? "").split(separator: "x").compactMap { Double($0) }
                if parts.count == 2 { windowSize = CGSize(width: parts[0], height: parts[1]) }
            case "--notes-script": notesScript = args.popFirst()
            case "--effects":
                var e = VideoEffectsSettings()
                for item in (args.popFirst() ?? "").split(separator: ",") {
                    let kv = item.split(separator: "=", maxSplits: 1).map(String.init)
                    let value = kv.count > 1 ? kv[1] : ""
                    switch kv[0] {
                    case "blur": e.background = .blur; if let v = Double(value) { e.blurStrength = v }
                    case "preset": e.background = .preset; e.presetID = value
                    case "custom": e.background = .custom; e.customImagePath = value
                    case "look": e.look = VideoEffectsSettings.Look(rawValue: value) ?? .natural
                    default: break
                    }
                }
                effects = e
            case "--script":
                for step in (args.popFirst() ?? "").split(separator: ";") {
                    let parts = step.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2, let after = Double(parts[0]) else { continue }
                    let action = parts[1].split(separator: "=", maxSplits: 1)
                    script.append((after, String(action[0]), action.count > 1 ? String(action[1]) : ""))
                }
            default: break
            }
        }
    }
}

final class AppModel: ObservableObject {
    enum Screen: Equatable {
        case welcome
        case join
        case party
    }

    @Published var screen: Screen = .welcome {
        didSet { updateStayAwake() }
    }
    @Published var party: Party?
    /// The interface sounds for the current room.
    private var soundWatcher: PartySoundWatcher?
    @Published var notice: String?

    // While a room is open, keep the Mac (and its display) from idle-sleeping, so
    // the call and the film transfer carry on untouched. This uses the idle
    // assertion only, so closing the lid still sleeps the Mac as usual.
    private var stayAwakeToken: NSObjectProtocol?
    private func updateStayAwake() {
        let shouldStayAwake = screen == .party
        if shouldStayAwake, stayAwakeToken == nil {
            stayAwakeToken = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .userInitiated],
                reason: "SameSofa room open")
        } else if !shouldStayAwake, let token = stayAwakeToken {
            ProcessInfo.processInfo.endActivity(token)
            stayAwakeToken = nil
        }
    }
    let settings = AppSettings()
    /// Applies the camera effects to every call's outgoing picture.
    let effects = VideoEffectsEngine()
    /// The camera effects and reactions panels (buttons, E and R).
    @Published var effectsPanelShown = LaunchOptions.shared.show == "effects"
    @Published var reactionsPanelShown = LaunchOptions.shared.show == "reactions"
    /// The chat panel (T, or the bubble button).
    @Published var chatShown = LaunchOptions.shared.show == "chat"
    /// Spark and trivia cards in the chat (by message id): what they say and what kind they are.
    @Published var sparkleCards: [String: SparkleCard] = [:]
    /// "Stats for nerds" over the call (I, or the ⓘ panel).
    @Published var nerdStatsShown = LaunchOptions.shared.show == "nerds"
    /// "Our sofa": the evenings together, kept on this Mac.
    let stats = StatsModel.make()
    /// Writes down the call in progress (nil: no party, or stats are off).
    private var recorder: SessionRecorder?
    /// Conversation notes in the call in progress (nil: no party).
    @Published private(set) var notes: ConversationNotesController?
    /// Sofa moments in the call in progress (nil: no party). See InsightsViews.swift.
    @Published private(set) var moments: SofaMomentsController?
    /// The cleaned microphone for notes and Sofa moments (only ever on with consent).
    private var micFeed: MicFeed?
    /// Remembering each other (PairingViews.swift).
    lazy var pairing = PairingGlue(model: self)
    private var cancellables: Set<AnyCancellable> = []
    private let options = LaunchOptions.shared

    /// The host's Mac is checking the film it was given (ffprobe), before the room opens.
    @Published var inspecting = false
    private var sweepTimer: Timer?

    private func observeSettings() {
        // Effects change at once, in the call too.
        settings.$videoEffects.sink { [effects] value in effects.settings = value }.store(in: &cancellables)
        // The limit for kept films applies straight away.
        settings.$keepFilmsGB.sink { value in
            FilmCache.shared.capacity = Int64(max(0, value) * Double(1 << 30))
            DispatchQueue.global(qos: .utility).async { FilmCache.shared.sweep() }
        }.store(in: &cancellables)
        // The echo cancellation choice applies to the call in progress (the call's sound restarts for a moment).
        settings.$echoCancellation.dropFirst().removeDuplicates().sink { [weak self] value in
            self?.party?.hub.echoCancellation = value
        }.store(in: &cancellables)
        settings.$microphoneChoice.dropFirst().removeDuplicates().sink { [weak self] value in
            self?.party?.hub.microphoneChoice = value
        }.store(in: &cancellables)
        // Stats off: the call in progress is not written down either; on again: from now.
        settings.$statsEnabled.dropFirst().removeDuplicates().sink { [weak self] on in
            guard let self else { return }
            if on, let party = self.party { self.startRecording(party) } else if !on { self.recorder?.discard(); self.recorder = nil }
            self.notes?.on = self.notesWanted
        }.store(in: &cancellables)
        // Switching notes off in Settings stops them at once, on both sides.
        settings.$conversationNotes.dropFirst().removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { if let self { self.notes?.on = self.notesWanted } }
        }.store(in: &cancellables)
        // The same for Sofa moments (and stats off stops them too, as that is where they are kept).
        InsightsSettings.shared.$sofaMoments.dropFirst().removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { if let self { self.moments?.on = self.momentsWanted } }
        }.store(in: &cancellables)
        settings.$statsEnabled.dropFirst().removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { if let self { self.moments?.on = self.momentsWanted } }
        }.store(in: &cancellables)
    }

    init() {
        // Converted films from a session that didn't end cleanly.
        FilmPreparer.removeLeftovers()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            // The evening is written down; then a running conversion stops and the converted film goes.
            self?.endRecording()
            self?.party?.leave()
            FilmPreparer.removeLeftovers()
        }
        observeSettings()
        // Films kept for resuming: remove what is too old now and every hour.
        DispatchQueue.global(qos: .utility).async { FilmCache.shared.sweep() }
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            DispatchQueue.global(qos: .utility).async { FilmCache.shared.sweep() }
        }
        DisplayMatcher.shared.start(model: self)
        DispatchQueue.main.async { self.runLaunchOptions() }
        pairing.start()
    }

    /// Containers the host can pick. MP4/MOV are shared as they are; the rest
    /// are converted to MP4 by the FFmpeg helper first.
    static let filmExtensions = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "divx", "xvid", "ts", "m2ts", "mts",
                                 "flv", "wmv", "asf", "mpg", "mpeg", "vob", "ogv", "ogm", "3gp", "3g2", "rm", "rmvb"]

    private func runLaunchOptions() {
        if let film = options.hostFilm { startHosting(film: film) } else if options.room { startRoom() }
        if let code = options.joinCode { join(code: code) }
        if options.screen == "join" { screen = .join }
        if let text = options.typeTest { runTypeTest(text) }
    }

    private func partySettings() -> PartySettings? {
        guard settings.isConfigured, let url = URL(string: settings.serverURL) else {
            notice = "This copy of SameSofa doesn't know its server yet. Open SameSofa ▸ Settings… and enter the server address."
            return nil
        }
        let synthetic = options.synthetic
        var party = PartySettings(serverURL: url, ice: settings.ice,
                             audioMode: synthetic ? .synthetic : .live,
                             camera: synthetic ? .synthetic(label: options.label, hue: options.joinCode == nil ? 0.62 : 0.05) : .camera)
        party.systemSpatialAudio = settings.systemSpatialAudio
        party.echoCancellation = settings.echoCancellation
        party.microphoneChoice = settings.microphoneChoice
        party.videoEffects = effects
        return party
    }

    // MARK: Choosing a film

    /// A film can be chosen now: on the first screen (it opens a room with
    /// it), or by the host of a room (it replaces the film; the call goes on).
    var canChooseFilm: Bool {
        switch screen {
        case .welcome: return !inspecting
        case .join: return false
        case .party: return party?.canChangeFilm ?? false
        }
    }

    var canCloseFilm: Bool {
        guard screen == .party, let party else { return false }
        return party.canChangeFilm && party.hasFilmActivity
    }

    /// The button, File ▸ Open… and ⌘O: shows the file panel, then `openFilm`.
    func chooseFilm() {
        guard canChooseFilm else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose a film to watch together"
        panel.prompt = "Watch this"
        let extra = Self.filmExtensions.compactMap { UTType(filenameExtension: $0, conformingTo: .movie) }
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .audiovisualContent] + extra
        panel.allowsMultipleSelection = false
        // Not modal: the call and the film go on while the panel is open.
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.openFilm(url)
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    /// A film was picked or dropped on the window.
    func openFilm(_ url: URL) {
        guard canChooseFilm else { return }
        if screen == .party, let party {
            // In a room: the film changes, nothing else does.
            party.changeFilm(to: url)
        } else {
            startHosting(film: url)
        }
    }

    func closeFilm() {
        guard canCloseFilm else { return }
        party?.closeFilm()
    }

    /// Films can be queued behind the one being watched (the host, with a partner on 1.3 or nobody yet).
    var canQueue: Bool {
        guard screen == .party, let party else { return false }
        return party.canQueue && party.hasFilmActivity && party.queue.count < Party.maxQueue
    }

    /// "Add to Up Next…": one or several films that follow by themselves.
    func addToQueue() {
        guard canQueue else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose what to watch next"
        panel.prompt = "Add"
        let extra = Self.filmExtensions.compactMap { UTType(filenameExtension: $0, conformingTo: .movie) }
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .audiovisualContent] + extra
        panel.allowsMultipleSelection = true
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let party = self?.party else { return }
            for url in panel.urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                party.addToQueue(url)
            }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    /// "Start a room": no film; the two see and hear each other, and a film can be chosen later.
    func startRoom() {
        guard let ps = partySettings() else { return }
        notice = nil
        Task { @MainActor in
            await Self.requestPermissions(synthetic: options.synthetic)
            let party = Party(role: .host, settings: ps)
            party.openRoom()
            self.attach(party)
        }
    }

    func startHosting(film: URL) {
        guard let ps = partySettings() else { return }
        notice = nil
        Task { @MainActor in
            await Self.requestPermissions(synthetic: options.synthetic)
            // Check the film before opening a room: shared as it is, converted
            // first (MKV, AVI, ...), or not usable at all.
            self.inspecting = true
            let check: FilmCheck
            do {
                check = try await FilmPreparer.inspect(film)
            } catch {
                self.inspecting = false
                self.notice = error.localizedDescription
                return
            }
            self.inspecting = false
            let party = Party(role: .host, settings: ps)
            do {
                try party.host(film: film, check: check)
            } catch {
                self.notice = "Couldn't open that file (\(error.localizedDescription)). Check that it is still where it was, or pick another film."
                return
            }
            self.attach(party)
        }
    }

    /// The code a guest just tried, when it didn't work: the join screen comes
    /// back with it filled in, so a mistyped character is one fix, not six.
    @Published var retryCode: String?
    private var lastJoinCode: String?

    func join(code: String) {
        lastJoinCode = code
        retryCode = nil
        if let out = options.typeTestOutput { try? "join:\(code)".write(to: out, atomically: true, encoding: .utf8) }
        guard let ps = partySettings() else { return }
        notice = nil
        Task { @MainActor in
            await Self.requestPermissions(synthetic: options.synthetic)
            let party = Party(role: .guest, settings: ps)
            party.join(code: code)
            self.attach(party)
        }
    }

    private func attach(_ party: Party) {
        self.party = party
        soundWatcher = PartySoundWatcher(party: party)
        screen = .party
        stats.lastReport = nil
        startNotes(party)
        if settings.statsEnabled { startRecording(party) }
        var scriptStarted = false
        party.$phase.sink { [weak self] phase in
            guard let self else { return }
            if case .waitingForPartner(let code) = phase, let file = self.options.codeFile {
                try? code.write(to: file, atomically: true, encoding: .utf8)
            }
            if case .waitingForPartner = phase, self.options.playAlone, party.role == .host {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if !party.playback.intendsToPlay { party.playback.play() } }
            }
            if phase == .together, self.options.autoPlay, party.role == .host {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { party.playback.play() }
            }
            var begin = phase == .together
            if case .waitingForPartner = phase, self.options.scriptAlone { begin = true }
            if begin, !scriptStarted {
                scriptStarted = true
                self.runScript(on: party)
            }
        }.store(in: &cancellables)
        if options.subtitles {
            party.playback.$hasSubtitles.filter { $0 }.first().receive(on: DispatchQueue.main)
                .sink { [weak party] _ in party?.playback.setSubtitles(true) }.store(in: &cancellables)
        }
        // Forward changes so views observing the model refresh.
        party.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
    }

    /// Tests and screenshots: the steps of `--script`, each at its time.
    private func runScript(on party: Party) {
        for step in options.script {
            DispatchQueue.main.asyncAfter(deadline: .now() + step.after) { [weak self, weak party] in
                guard let self, let party, party === self.party else { return }
                switch step.action {
                // Straight to the party, so that a refusal (an older partner) is on record in its log.
                case "film": party.changeFilm(to: URL(fileURLWithPath: step.argument))
                case "close": party.closeFilm()
                case "play": party.playback.play()
                case "pause": party.playback.pause()
                case "seek": party.playback.seek(to: Double(step.argument) ?? 0)
                case "drop": party.dropConnectionForTesting()
                case "queue": party.addToQueue(URL(fileURLWithPath: step.argument))
                case "next": party.playNext()
                case "cancelnext": party.cancelNext()
                case "camera": party.cameraOn = step.argument != "off"
                case "mic": party.micOn = step.argument != "off"
                case "react": party.sendReaction(step.argument)
                case "say": party.chat.send(typed: step.argument)
                case "nerds": self.nerdStatsShown = step.argument != "off"
                case "leave": self.leaveParty()
                default: break
                }
            }
        }
    }

    // MARK: Stats

    private func startRecording(_ party: Party) {
        recorder?.discard()
        let recorder = SessionRecorder(party: party)
        recorder.partnerName = { [weak self] in self?.pairing.controller.partner?.name }
        recorder.conversation = { [weak self] films in self?.notes?.notes(films: films) }
        recorder.recaps = { [weak self] films in self?.moments?.recaps(films: films) ?? [] }
        recorder.onFinish = { [weak self] record in
            guard let self, self.settings.statsEnabled else { return }
            self.stats.add(record)
            if record.conversation != nil { self.stats.summarize(record, sparkles: self.settings.sofaSparkles) }
        }
        self.recorder = recorder
    }

    /// Notes need both: this person's yes, and stats kept (that is where notes live).
    var notesWanted: Bool { settings.conversationNotes && settings.statsEnabled }

    /// Can this Mac write notes? On-device speech recognition, or a script in test runs.
    static var notesAvailable: Bool {
        LaunchOptions.shared.synthetic ? LaunchOptions.shared.notesScript != nil || LaunchOptions.shared.notes : NotesAvailability.speechProblem == nil
    }

    private func startNotes(_ party: Party) {
        notes?.end()
        moments?.end()
        let feed = MicFeed(hub: party.hub)
        micFeed = feed
        let transcriber: Transcriber
        if let script = options.notesScript {
            transcriber = ScriptedTranscriber(script: script)
        } else if options.synthetic {
            transcriber = ScriptedTranscriber(lines: [])
        } else {
            transcriber = SpeechTranscriber(feed: feed)
        }
        notes = ConversationNotesController(party: party, transcriber: transcriber, on: notesWanted, available: Self.notesAvailable)
        let listener: MomentsListener
        if let laughs = InsightsLaunch.shared.scriptedLaughs {
            listener = ScriptedMoments(laughs: laughs, talking: true)
        } else if options.synthetic {
            listener = ScriptedMoments(laughs: [])
        } else {
            listener = LaughListener(feed: feed)
        }
        moments = SofaMomentsController(party: party, listener: listener, on: momentsWanted, available: Self.momentsAvailable)
    }

    /// Sofa moments need this person's yes and stats kept (that is where the recap lives).
    var momentsWanted: Bool { InsightsSettings.shared.sofaMoments && settings.statsEnabled }

    /// Can this Mac listen for laughs on-device? (Scripted runs: when told to.)
    static var momentsAvailable: Bool {
        LaunchOptions.shared.synthetic ? InsightsLaunch.shared.scriptedLaughs != nil || InsightsLaunch.shared.moments : MomentsAvailability.laughterOnDevice
    }

    /// The call is over (or the app quits): its record is kept and its report shown.
    private func endRecording() {
        recorder?.finish()
        recorder = nil
        notes?.end()
        notes = nil
        moments?.end()
        moments = nil
        micFeed = nil
    }

    func leaveParty() {
        soundWatcher = nil
        endRecording()
        party?.leave()
        party = nil
        cancellables.removeAll()
        observeSettings()
        screen = .welcome
        if let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    func handleEnded(_ message: String) {
        // A guest whose code didn't work goes straight back to typing it.
        let retryJoin = party?.role == .guest && !(party?.wasTogether ?? false) && !message.isEmpty
        soundWatcher = nil
        endRecording()
        party?.leave()
        party = nil
        cancellables.removeAll()
        observeSettings()
        notice = message.isEmpty ? nil : message
        retryCode = retryJoin ? lastJoinCode : nil
        screen = retryJoin ? .join : .welcome
    }

    private func runTypeTest(_ text: String) {
        screen = .join
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
            var delay = 0.0
            for ch in text {
                delay += 0.15
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    let keyCode: UInt16 = ch == "-" ? 27 : 0
                    if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, characters: String(ch),
                                                    charactersIgnoringModifiers: String(ch), isARepeat: false, keyCode: keyCode) {
                        window.sendEvent(event)
                    }
                }
            }
        }
    }

    /// "Your own" background: a picture from this Mac. A copy is kept (at most
    /// 1920 pixels across), so moving or deleting the original changes nothing.
    func chooseCustomBackground() {
        let panel = NSOpenPanel()
        panel.title = "Choose a picture for your background"
        panel.prompt = "Use as background"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let stored = Self.storeBackground(url)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let stored {
                        self.settings.videoEffects.customImagePath = stored
                        self.settings.videoEffects.background = .custom
                    } else {
                        InterfaceSounds.refused()   // not a picture this Mac can read
                    }
                }
            }
        }
        // While the effects panel (a popover) is open the sheet would close it: a free-standing panel instead.
        panel.begin(completionHandler: done)
    }

    static func storeBackground(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1920,
              ] as CFDictionary) else { return nil }
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = support.appendingPathComponent("SameSofa/Backgrounds", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // Only one picture of your own is kept.
        for old in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("custom-") {
            try? fm.removeItem(at: old)
        }
        let target = dir.appendingPathComponent("custom-\(UUID().uuidString).jpg")
        guard let dest = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? target.path : nil
    }

    static func requestPermissions(synthetic: Bool) async {
        guard !synthetic else { return }
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        _ = await AVCaptureDevice.requestAccess(for: .video)
    }
}
