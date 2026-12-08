import SameSofaCore
import SameSofaKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    /// The Mac's microphones, read when the settings open.
    @State private var microphones: [AudioDeviceInfo] = AudioDevices.inputs().filter { !$0.uid.isEmpty }

    var body: some View {
        ScrollViewReader { scroller in
        Form {
            Section {
                Text("The film always plays untouched, at full quality, through speakers or headphones. SameSofa removes the film and your partner's voice from your microphone so they hear no echo.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Microphone", selection: $settings.microphoneChoice) {
                    Text("Automatic (prefer built-in with Bluetooth headphones)").tag(MicrophoneChoice.automatic)
                    Text("System default").tag(MicrophoneChoice.systemDefault)
                    let devices = microphones
                    if !devices.isEmpty { Divider() }
                    ForEach(devices, id: \.uid) { device in
                        Text(device.name).tag(MicrophoneChoice.device(uid: device.uid))
                    }
                    if case .device(let uid) = settings.microphoneChoice, !devices.contains(where: { $0.uid == uid }) {
                        Text("A microphone that isn't connected (automatic until it is)").tag(settings.microphoneChoice)
                    }
                }
                .help("Applies at once, in a call too. The system's default microphone is not changed.")
                .onAppear { microphones = AudioDevices.inputs().filter { !$0.uid.isEmpty } }
                Text("Automatic records from the Mac's built-in microphone when your Bluetooth headphones' own microphone is the default: using it would switch the headphones to their telephone mode, in which the film sounds poor and the microphone often doesn't work. The system's default microphone is never changed.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Echo cancellation", selection: $settings.echoCancellation) {
                    Text("Apple voice processing (recommended)").tag(EchoCancellationMode.appleVoiceProcessing)
                    Text("SameSofa only").tag(EchoCancellationMode.sameSofaOnly)
                }
                .help("Applies at once, in a call too")
                Text("On speakers, Apple's voice processing (as in FaceTime) removes your partner's voice from your microphone, and SameSofa then removes the film; the film is not turned down. With headphones it isn't needed and stays off. SameSofa only uses SameSofa's own echo canceller for both, as in 1.4.0; choose it if your partner's voice sounds wrong with Apple's.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Spatial audio", selection: $settings.systemSpatialAudio) {
                    Text("Off").tag(false)
                    Text("System").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Takes effect with the next film")
                Text("Off plays surround films as a plain, level-true downmix. System leaves Dolby Atmos and spatial audio to macOS; the film then can't be removed from your microphone, so use it with headphones only. Takes effect with the next film.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Audio") }

            Section {
                Toggle("Match the display to the film's frame rate", isOn: $settings.matchFrameRate)
                    .help("For displays with a variable refresh rate")
                Text("On displays with a variable refresh rate (ProMotion, adaptive sync), every film frame is shown for the same time.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Match display to film in full screen", selection: $settings.displayMatch) {
                    Text("Automatic").tag("automatic")
                    Text("Off").tag("off")
                }
                .pickerStyle(.segmented)
                .help("Automatic switches a fixed-rate display in full screen and back again")
                Text("For displays with a fixed refresh rate, such as most TVs and monitors. A 24 fps film can't be shown evenly at 60 Hz. In full screen, Automatic switches the display to a rate that suits the film (24 or 120 Hz, say) if it offers one at the same resolution, and switches back when you leave full screen. The screen may go black for a moment while it changes.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Video") }

            SeasonalSettingsSection().id("appearance")

            Section {
                Picker("Keep films to resume them", selection: $settings.keepFilmsGB) {
                    Text("Off").tag(0.0)
                    Text("5 GB").tag(5.0)
                    Text("20 GB").tag(20.0)
                    Text("50 GB").tag(50.0)
                }
                .pickerStyle(.segmented)
                .help("How much disk space films kept for resuming may take")
                Text("A film your partner shares stays on this Mac for 24 hours, so that if you watch it again (or the app is reopened in the middle) only the missing part is sent. Films you converted to share are kept the same way. The oldest go first when the limit is reached.")
                    .font(.caption).foregroundStyle(.secondary)
                KeptFilmsRow()
            } header: { Text("Films") }

            PairingSettingsSection()

            StatsSettingsSection().id("sofa")

            NotesSettingsSection()

            SparklesSettingsSection()

            InsightsSettingsSection().id("ai")

            Section {
                TextField("Server address", text: $settings.serverURL, prompt: Text(AppSettings.placeholderServer))
                    .textFieldStyle(.roundedBorder)
                    .help("Looks like wss://sofa.example.org. Both of you need the same one.")
                Text("The small room server that lets two copies of SameSofa find each other. Both of you need the same address. It never sees your film, voice or video.")
                    .font(.caption).foregroundStyle(.secondary)
                ConnectionTestRow()
            } header: { Text("Connection") }

            Section {
                TextField("STUN servers (comma separated)", text: $settings.stunURLs)
                    .textFieldStyle(.roundedBorder)
                    .help("Servers that tell each Mac its public address. The default ones are fine.")
                TextField("TURN server (e.g. turn:turn.example.org:3478)", text: $settings.turnURL)
                    .textFieldStyle(.roundedBorder)
                    .help("A relay for networks that block direct connections. Starts with turn: or turns:")
                TextField("TURN username", text: $settings.turnUsername)
                    .textFieldStyle(.roundedBorder)
                    .help("The user name for the TURN server above")
                SecureField("TURN password", text: $settings.turnCredential)
                    .textFieldStyle(.roundedBorder)
                    .help("The password for the TURN server above")
                Text("Only needed if the two of you can't connect directly (some office, hotel or mobile networks). A TURN server relays the encrypted connection."
                     + (AppSettings.builtInRelay != nil ? " This copy of SameSofa comes with a relay; it is used while the TURN server field is empty." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Advanced networking") }
        }
        .formStyle(.grouped)
        .onAppear {
            // Screenshots: Our sofa and conversation notes.
            if LaunchOptions.shared.show == "settings-sofa" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { scroller.scrollTo("sofa", anchor: .top) }
            }
            if LaunchOptions.shared.show == "settings-appearance" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { scroller.scrollTo("appearance", anchor: .top) }
            }
            if LaunchOptions.shared.show == "settings-ai" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { scroller.scrollTo("ai", anchor: .top) }
            }
        }
        }
        .frame(width: 540, height: 780)
        .padding(.vertical, 8)
    }
}

/// How much the kept films take, and a button to remove them now.
struct KeptFilmsRow: View {
    @State private var bytes: Int64 = 0
    @State private var cleared = false

    var body: some View {
        HStack(spacing: 10) {
            Button("Remove kept films now") {
                DispatchQueue.global(qos: .userInitiated).async {
                    FilmCache.shared.clear()
                    let left = FilmCache.shared.totalBytes
                    DispatchQueue.main.async { bytes = left; cleared = true }
                }
            }
            .disabled(bytes == 0)
            .accessibilityHint("Deletes the films kept for resuming, except one being watched right now")
            Text(bytes == 0 ? (cleared ? "Removed." : "Nothing is kept at the moment.")
                 : "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) kept at the moment.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            DispatchQueue.global(qos: .userInitiated).async {
                let now = FilmCache.shared.totalBytes
                DispatchQueue.main.async { bytes = now }
            }
        }
    }
}

/// "Test connection": the room server, and the TURN relay if there is one. One line each.
struct ConnectionTestRow: View {
    @EnvironmentObject var settings: AppSettings
    @State private var running = false
    @State private var result: ConnectionTester.Result?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button("Test connection") { run() }
                    .disabled(running)
                    .accessibilityHint("Checks the room server and, if one is set, the TURN relay")
                if running {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Testing…").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let result {
                line(result.server)
                if let relay = result.relay {
                    line(relay)
                } else {
                    Text("Relay (TURN): none set. Most connections work without one.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            // Screenshot runs: press the button without a click.
            if LaunchOptions.shared.testConnectionOutput != nil, result == nil, !running { run() }
        }
        // A changed address makes the old answer stale.
        .onChange(of: settings.serverURL) { result = nil }
        .onChange(of: settings.turnURL) { result = nil }
    }

    private func line(_ line: ConnectionTester.Line) -> some View {
        Label {
            Text(line.text).font(.caption).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: line.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(line.ok ? Color.green : Color.orange)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel((line.ok ? "Passed. " : "Failed. ") + line.text)
        .accessibilityAddTraits(.isStaticText)
    }

    private func run() {
        running = true
        result = nil
        ConnectionTester.run(serverURL: settings.serverURL, ice: settings.ice) { outcome in
            result = outcome
            running = false
            if let path = LaunchOptions.shared.testConnectionOutput {
                let text = [outcome.server.text, outcome.relay?.text ?? "Relay (TURN): none set."].joined(separator: "\n")
                try? text.write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
    }
}

/// Settings ▸ Our sofa: keep stats or not, and forget them.
struct StatsSettingsSection: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var stats: StatsModel
    @State private var confirmClear = false

    var body: some View {
        Section {
            Toggle("Keep stats about our evenings", isOn: $settings.statsEnabled)
                .help("Time together, films, reactions and a report after each call")
            Text("Time spent together, the films you watched and how far you got, reactions, and a short report on each call's connection (Window ▸ Our Sofa). Kept only on this Mac, in its Application Support folder: nothing about it is ever sent, not to the server and not to your partner. \(stats.sessions.count) evening\(stats.sessions.count == 1 ? "" : "s") kept.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Clear Stats…") { confirmClear = true }
                .disabled(stats.sessions.isEmpty && !stats.readOnly)
                .confirmationDialog("Clear all stats?", isPresented: $confirmClear) {
                    Button("Clear Stats", role: .destructive) { stats.clear() }
                } message: {
                    Text("Every evening, film and reaction count on this Mac is forgotten.")
                }
        } header: { Text("Our sofa") }
    }
}

/// Settings ▸ Conversation notes: off unless switched on here, and only ever with both partners' yes.
struct NotesSettingsSection: View {
    @EnvironmentObject var settings: AppSettings
    @State private var speechProblem = NotesAvailability.speechProblem
    @State private var summaryProblem = NotesSummarizer.unavailableReason

    var body: some View {
        Section {
            Toggle("Conversation notes", isOn: Binding(get: { settings.conversationNotes }, set: { on in
                if on {
                    NotesAvailability.requestPermission { granted in
                        speechProblem = NotesAvailability.speechProblem
                        settings.conversationNotes = granted && speechProblem == nil
                    }
                } else {
                    settings.conversationNotes = false
                }
            }))
            .disabled(!settings.statsEnabled || (speechProblem != nil && !settings.conversationNotes))
            Text("""
                Off unless you both switch it on: notes run only in a call where you and your partner have this on, and \
                both of you see "📝 Notes on" while they do. Either of you can stop them in the call, for both. \
                Each Mac writes down only what its own person says, with Apple's on-device speech recognition \
                (never Apple's servers), and the two exchange the lines over the call's encrypted connection. \
                After the call this Mac sums it up (summary, topics, things you said you'd do, favourite moments, the film) \
                with Apple Intelligence's on-device model, if this Mac has it. No sound is ever recorded or kept; \
                the notes are kept with your evenings (Window ▸ Our Sofa), where you can delete them.
                """)
                .font(.caption).foregroundStyle(.secondary)
            if !settings.statsEnabled {
                Label("Needs \"Keep stats about our evenings\" (that is where notes are kept)", systemImage: "info.circle").font(.caption)
            }
            Label(speechProblem ?? "On-device speech recognition: available", systemImage: speechProblem == nil ? "checkmark.circle" : "xmark.circle")
                .font(.caption)
            Label(summaryProblem.map { "Summaries: \($0)" } ?? "Summaries: Apple Intelligence, on this Mac", systemImage: summaryProblem == nil ? "checkmark.circle" : "info.circle")
                .font(.caption)
        } header: { Text("Conversation notes") }
    }
}

/// Settings ▸ Sofa sparkles (1.6): off unless switched on here; hidden features where the on-device model isn't there.
struct SparklesSettingsSection: View {
    @EnvironmentObject var settings: AppSettings
    @State private var problem = SofaSparkles.unavailableReason
    @State private var asking = false

    var body: some View {
        Section {
            Toggle("Sofa sparkles ✨", isOn: Binding(get: { settings.sofaSparkles }, set: { on in
                if on { asking = true } else { settings.sofaSparkles = false }
            }))
            .disabled(problem != nil && !settings.sofaSparkles)
            .confirmationDialog("Switch on Sofa sparkles?", isPresented: $asking) {
                Button("Switch On") { settings.sofaSparkles = true }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Apple Intelligence on this Mac suggests things to talk about and film trivia when you ask in the chat, and adds a line about your evening to the report when you had conversation notes. It runs on this Mac only and can be wrong.")
            }
            Text("""
                Little extras in the chat (✨): a conversation spark (a light question about the film you're watching, \
                or a sweet one when there's no film) and a bit of film trivia, clearly marked as AI-generated and possibly wrong. \
                With conversation notes on, the report after a call gets one sweet line about your evening. \
                Everything is made by Apple Intelligence's on-device model on this Mac: it is told only the film's title \
                (and, for the evening's line, the notes you both agreed to), never your chat, and nothing is sent anywhere. \
                Sparks and trivia appear only on your screen until you choose to send them.
                """)
                .font(.caption).foregroundStyle(.secondary)
            Label(problem.map { "On-device model: \($0)" } ?? "On-device model: Apple Intelligence, on this Mac",
                  systemImage: problem == nil ? "checkmark.circle" : "xmark.circle")
                .font(.caption)
        } header: { Text("Sofa sparkles") }
    }
}

/// Settings ▸ Appearance ▸ Seasonal theme (1.7). This person's own; never sent.
struct SeasonalSettingsSection: View {
    @Bindable private var seasonal = Seasonal.shared

    var body: some View {
        Section {
            Picker("Seasonal theme", selection: $seasonal.setting) {
                Text("Automatic").tag(SeasonalThemeSetting.automatic)
                Text("Always on").tag(SeasonalThemeSetting.alwaysOn)
                Text("Off").tag(SeasonalThemeSetting.off)
            }
            .pickerStyle(.segmented)
            .help("Automatic: from 1 December to 6 January")
            Text("On the screens without a film: falling snow, a night sky with a little lit tree, twinkling fairy lights, snow on the cards and around your partner's picture, a Christmas countdown, and snow on the Dock icon. Gold instead of orange for buttons and highlights, and six festive reactions that do something of their own (R). Automatic: on from 1 December to 6 January. Nothing is ever drawn over a playing film except a reaction someone sends. Snow and lights stop while the window can't be seen, and stand still with Reduce Motion. Only for this Mac: your partner's SameSofa follows its own setting. They see your festive reactions if they have SameSofa 1.7 or later (the bell and the hot chocolate need 1.7.1).")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Festive sounds", isOn: $seasonal.soundsOn)
                .disabled(!seasonal.isOn)
            Text("Small, soft sounds while the theme is on: a jingle, chime, sparkle, pop, crunch or clink with each festive reaction (sent or received), a quiet chime when your partner arrives while you wait, and a short welcome the first time the app opens each day. Never anything during a film except a reaction's sound, quieter than the film. None when the Mac is muted or \"Play user interface sound effects\" is off in the system's Sound settings. Only on this Mac; nothing is sent.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text("Appearance") }
    }
}
