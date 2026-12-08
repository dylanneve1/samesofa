import AppKit
import SameSofaCore
import SameSofaKit
import SwiftUI

// 1.7: Sofa moments (laughs together, the recap and the sofa diary), the film helpers
// ("What did they just say?", "Previously…") and the connection told in sentences.
// All of it runs on this Mac. Kept apart from the views of earlier versions on purpose.

// MARK: Settings and launch switches

/// This person's choices for the 1.7 features (UserDefaults; scripted runs never touch them).
final class InsightsSettings: ObservableObject {
    static let shared = InsightsSettings()
    private let defaults = UserDefaults.standard
    private let scripted = LaunchOptions.shared.isScripted

    /// Sofa moments: this person says yes (off unless switched on; runs only when both say yes).
    @Published var sofaMoments: Bool { didSet { if !scripted { defaults.set(sofaMoments, forKey: "sofaMoments") } } }
    /// "What did they just say?" and "Previously…" (on: they do nothing until asked).
    @Published var filmHelpers: Bool { didSet { if !scripted { defaults.set(filmHelpers, forKey: "filmHelpers") } } }

    init() {
        sofaMoments = scripted ? InsightsLaunch.shared.moments : defaults.bool(forKey: "sofaMoments")
        filmHelpers = scripted ? true : (defaults.object(forKey: "filmHelpers") as? Bool ?? true)
    }
}

/// Command-line switches for tests and screenshots (synthetic data only).
struct InsightsLaunch {
    static let shared = InsightsLaunch()
    /// Say yes to Sofa moments.
    var moments = false
    /// Scripted laughs (seconds after both are listening), instead of a microphone: "3,9,14".
    var scriptedLaughs: [Double]?
    /// Screenshots: show the "what did they say" or "previously" card at once ("what", "previously").
    var showHelper: String?

    init() {
        var args = ArraySlice(CommandLine.arguments.dropFirst())
        while let key = args.popFirst() {
            switch key {
            case "--moments": moments = true
            case "--moments-laughs":
                moments = true
                scriptedLaughs = (args.popFirst() ?? "").split(separator: ",").compactMap { Double($0) }
            case "--show-helper": showHelper = args.popFirst()
            default: break
            }
        }
    }
}

extension StatsModel {
    /// Keeps (or un-keeps) a quote in an evening's recap of `film`.
    func toggleQuote(_ quote: KeptQuote, film: String, in id: UUID) {
        guard var record = store.sessions.first(where: { $0.id == id }), let i = record.recaps.firstIndex(where: { $0.film == film }) else { return }
        if let k = record.recaps[i].keptQuotes.firstIndex(where: { $0.text == quote.text }) {
            record.recaps[i].keptQuotes.remove(at: k)
        } else if record.recaps[i].keptQuotes.count < 4 {
            record.recaps[i].keptQuotes.append(quote)
        }
        store.update(record)
        refresh()
        if lastReport?.id == id { lastReport = record }
    }

    func deleteRecaps(of id: UUID) {
        store.deleteRecaps(of: id)
        refresh()
        if lastReport?.id == id { lastReport?.recaps = [] }
    }

    /// Settings' one button: every recap, kept quote and conversation note on this Mac.
    func deleteAllInsights() {
        store.deleteAllInsights()
        refresh()
        lastReport?.recaps = []
        lastReport?.conversation = nil
    }

    var hasInsights: Bool { sessions.contains { $0.conversation != nil || !$0.recaps.isEmpty } }
}

/// Settings ▸ AI on this Mac: Sofa moments, the film helpers, and one button to forget it all.
struct InsightsSettingsSection: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var stats: StatsModel
    @ObservedObject var insights = InsightsSettings.shared
    @State private var askMoments = false
    @State private var confirmDelete = false
    private let laughsOnDevice = MomentsAvailability.laughterOnDevice

    var body: some View {
        Section {
            Toggle("Sofa moments 😂", isOn: Binding(get: { insights.sofaMoments }, set: { on in
                if on { askMoments = true } else { insights.sofaMoments = false }
            }))
            .disabled(!settings.statsEnabled || (!laughsOnDevice && !insights.sofaMoments))
            .confirmationDialog("Switch on Sofa moments?", isPresented: $askMoments) {
                Button("Switch On") { insights.sofaMoments = true }
            } message: {
                Text("While a film plays, this Mac listens to your own microphone for laughs, on this Mac only. It runs only if your partner switches it on too; either of you can stop it.")
            }
            Text("""
                Off unless you both switch it on. While a film plays, each Mac listens to its own person's microphone \
                for laughs (Apple's on-device sound classifier) and counts how long you chat. The recap after the film \
                marks the moments you both laughed and how much you chatted, together. One person's laughs alone are \
                never shown, nobody is compared, and no sound is kept.
                """)
                .font(.caption).foregroundStyle(.secondary)
            if !laughsOnDevice {
                Label("This Mac's sound classifier doesn't know laughter, so Sofa moments are off here", systemImage: "info.circle").font(.caption)
            } else if !settings.statsEnabled {
                Label("Needs \"Keep stats about our evenings\" (that is where the recap is kept)", systemImage: "info.circle").font(.caption)
            }

            Toggle("Film helpers 🎬", isOn: $insights.filmHelpers)
            Text("""
                W: the last 20 seconds of dialogue. P: a spoiler-free catch-up of the film up to where you are, never \
                past it. From the film's subtitles, or else its own sound recognised on this Mac, only when you ask. \
                Nothing about either of you is used; nothing is kept.
                """)
                .font(.caption).foregroundStyle(.secondary)

            Button("Delete Sofa Diary and Notes…") { confirmDelete = true }
                .disabled(!stats.hasInsights)
                .confirmationDialog("Delete the sofa diary and every note?", isPresented: $confirmDelete) {
                    Button("Delete", role: .destructive) { stats.deleteAllInsights() }
                } message: {
                    Text("Every film recap, kept quote and conversation note on this Mac is forgotten. Your evenings, films and connection reports stay. Your partner's Mac keeps its own copy.")
                }
            Text("Kept on this Mac only: the recaps (film, date, the times you both laughed, pause and chat time, quotes you kept) and the notes. Never any sound or picture.")
                .font(.caption2).foregroundStyle(.secondary)
        } header: { Text("AI on this Mac") }
    }
}

// MARK: In the call

/// "😂 Sofa moments on": always on screen while it runs, for both; a click stops it for both.
struct MomentsIndicator: View {
    @ObservedObject var moments: SofaMomentsController
    let partnerName: String

    var body: some View {
        if moments.active {
            HStack(spacing: 8) {
                Text(moments.listening ? "😂 Sofa moments on" : "😂 Sofa moments on (paused)").font(.callout.weight(.semibold))
                Button("Stop") { moments.on = false }
                    .buttonStyle(.plain).font(.callout).foregroundStyle(Theme.accent)
                    .help("Stops Sofa moments for both of you, for this call")
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(.black.opacity(0.55)))
            .overlay(Capsule().stroke(Theme.accent.opacity(0.5)))
            .help("Each Mac listens to its own person for laughs while the film plays, on-device. No sound is kept.")
        } else if let by = moments.stoppedBy {
            HStack(spacing: 8) {
                Text(by == .me ? "Sofa moments stopped" : "\(partnerName) stopped Sofa moments").font(.callout)
                if by == .me {
                    Button("Resume") { moments.on = true }.buttonStyle(.plain).font(.callout).foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(.black.opacity(0.45)))
        }
    }
}

/// What the film helpers show (one card at a time; local to this Mac).
final class FilmHelperModel: ObservableObject {
    static let shared = FilmHelperModel()
    enum Kind: String { case lastWords, previously }
    struct Card: Identifiable, Equatable {
        let id = UUID()
        var kind: Kind
        var at: Double
        var working = true
        var answer: FilmHelpers.Answer?
    }
    @Published var card: Card?
    private var task: Task<Void, Never>?

    func ask(_ kind: Kind, party: Party) {
        guard InsightsSettings.shared.filmHelpers, party.playback.isLoaded, let file = party.localFilmFile else { return }
        let at = party.playback.currentTime
        let film = party.filmName.flatMap { FilmTitle.clean($0) ?? $0 }
        task?.cancel()
        card = Card(kind: kind, at: at)
        let id = card?.id
        task = Task { @MainActor in
            let answer = kind == .lastWords ? await FilmHelpers.lastWords(file: file, position: at)
                                            : await FilmHelpers.catchUp(file: file, film: film, resumePoint: at)
            guard !Task.isCancelled, self.card?.id == id else { return }
            self.card?.working = false
            self.card?.answer = answer
        }
    }

    func dismiss() {
        task?.cancel()
        card = nil
    }

    /// Screenshots: a card with made-up film lines.
    func showDemo(_ kind: Kind) {
        let lines = kind == .lastWords
            ? [FilmLine(start: 2523, end: 2526, text: "You kept the lighthouse key all these years?"),
               FilmLine(start: 2527, end: 2530, text: "Every winter. Just in case you came back.")]
            : [FilmLine(start: 600, end: 603, text: "The ferry stops running after October.")]
        let recap = kind == .previously
            ? "Mara came back to the island for her grandmother's house and found the old lighthouse locked. Tom, the ferryman, has been keeping something for her, and the last boat of the season leaves on Friday."
            : nil
        card = Card(kind: kind, at: kind == .lastWords ? 2530 : 2712, working: false,
                    answer: FilmHelpers.Answer(lines: lines, source: .subtitles, recap: recap))
    }
}

/// The film helpers in a call: two small buttons while the controls show, and the answer card.
struct FilmHelpersOverlay: View {
    @ObservedObject var party: Party
    @ObservedObject var playback: PlaybackController
    @ObservedObject var helper = FilmHelperModel.shared
    @ObservedObject var insights = InsightsSettings.shared
    let chromeVisible: Bool

    var body: some View {
        let film = party.sharedFilm != nil && playback.isLoaded && insights.filmHelpers
        ZStack {
            if film, chromeVisible, helper.card == nil, party.nextCard == nil {
                // Bottom right, just above the controls: out of the bubble's default corner and the chat's.
                HStack(spacing: 8) {
                    if CatchUpOffer.shouldOffer(position: playback.currentTime, duration: playback.duration) {
                        chip("Previously…", symbol: "backward.end", key: "P") { helper.ask(.previously, party: party) }
                    }
                    chip("What did they say?", symbol: "captions.bubble", key: "W") { helper.ask(.lastWords, party: party) }
                }
                .padding(.trailing, 22).padding(.bottom, 100)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.opacity)
            }
            if film, let card = helper.card {
                HelperCard(card: card) { helper.dismiss() }
                    .padding(.bottom, 120)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: helper.card?.id)
        .animation(.easeInOut(duration: 0.25), value: chromeVisible)
        .onAppear {
            // Screenshots: "what:12" asks the real helper 12 s in; "demo-previously" shows made-up lines.
            guard let what = InsightsLaunch.shared.showHelper else { return }
            let parts = what.split(separator: ":")
            let kind: FilmHelperModel.Kind = parts[0].hasSuffix("previously") ? .previously : .lastWords
            if parts[0].hasPrefix("demo") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { helper.showDemo(kind) }
            } else {
                let after = parts.count > 1 ? Double(parts[1]) ?? 10 : 10
                DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak party = self.party] in if let party { helper.ask(kind, party: party) } }
            }
        }
        .onChange(of: party.sharedFilm?.film) { _, _ in helper.dismiss() }
    }

    private func chip(_ title: String, symbol: String, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                Text(key).font(.caption2.monospaced()).padding(.horizontal, 4).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.35)))
            }
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(.black.opacity(0.55)))
            .overlay(Capsule().stroke(.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .help(title == "Previously…" ? "A spoiler-free catch-up of the film up to here, written on this Mac" : "The last 20 seconds of dialogue, from the film, on this Mac")
    }
}

struct HelperCard: View {
    let card: FilmHelperModel.Card
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(card.kind == .lastWords ? "What did they just say?" : "Previously…")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text("up to \(Timecode.text(card.at))").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22) }
                    .buttonStyle(CircleButtonStyle()).help("Close").keyboardShortcut(.cancelAction)
            }
            if card.working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(card.kind == .lastWords ? "Listening back on this Mac…" : "Reading the film up to here, on this Mac…").font(.callout)
                }
            } else if let a = card.answer {
                if let recap = a.recap {
                    Text(recap).font(.callout).fixedSize(horizontal: false, vertical: true)
                } else if !a.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(a.lines.suffix(card.kind == .lastWords ? 8 : 5).enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(Timecode.text(line.start)).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                                    .frame(width: 52, alignment: .trailing)
                                Text(line.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                if let problem = a.problem, a.lines.isEmpty {
                    Text(problem).font(.callout).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                Text(footnote(a)).font(.caption2).foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(16)
        .frame(width: 460, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.11, green: 0.10, blue: 0.12).opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.45), radius: 20, y: 8)
    }

    private func footnote(_ a: FilmHelpers.Answer) -> String {
        let from = a.source == .subtitles ? "From the film's subtitles" : "From the film's sound, recognised on this Mac"
        if card.kind == .previously, a.recap != nil { return "\(from). \(CatchUpPrompts.label)" }
        return "\(from). Only on your screen; nothing is kept."
    }
}

// MARK: After the call

/// The recap of each film in the report (and the sofa diary), plus quotes to keep.
struct FilmRecapSection: View {
    let record: SessionRecord
    @EnvironmentObject var stats: StatsModel

    var body: some View {
        let quotes = QuoteCandidates.from(record.conversation)
        ForEach(Array(record.recaps.enumerated()), id: \.offset) { _, recap in
            VStack(alignment: .leading, spacing: 8) {
                if record.recaps.count > 1 {
                    // With one film its name is already on the card just above.
                    Text("🎬 \(FilmTitle.clean(recap.film) ?? recap.film)").font(.callout.weight(.semibold)).lineLimit(1)
                }
                if recap.momentsOn, recap.duration > 0 { LaughTimeline(recap: recap) }
                ForEach(recap.lines, id: \.self) { line in
                    Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if !quotes.isEmpty {
                    Text("KEEP A QUOTE").font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText).padding(.top, 2)
                    ForEach(quotes, id: \.text) { q in
                        let kept = recap.keptQuotes.contains { $0.text == q.text }
                        Button { stats.toggleQuote(q, film: recap.film, in: record.id) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: kept ? "star.fill" : "star").foregroundStyle(kept ? Theme.accent : Theme.secondaryText)
                                Text("“\(q.text)”").font(.caption).foregroundStyle(.white).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .buttonStyle(.plain)
                        .help(kept ? "Kept in your sofa diary (on this Mac). Click to let it go." : "Keep it in your sofa diary, on this Mac")
                    }
                }
            }
        }
    }
}

/// The film as a line, with a mark where you both laughed.
struct LaughTimeline: View {
    let recap: FilmRecap
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(height: 4)
                    let watched = recap.duration > 0 ? min(1, recap.playingSeconds / recap.duration) : 0
                    Capsule().fill(Theme.accent.opacity(0.35)).frame(width: max(4, geo.size.width * watched), height: 4)
                    ForEach(Array(recap.laughFractions.enumerated()), id: \.offset) { i, f in
                        Text("😂").font(.system(size: 13))
                            .position(x: max(7, min(geo.size.width - 7, geo.size.width * f)), y: 2)
                            .help("You both laughed at \(Timecode.text(recap.sharedLaughs[i]))")
                    }
                }
            }
            .frame(height: 16)
            HStack {
                Text("0:00")
                Spacer()
                Text(Timecode.text(recap.duration))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(Theme.secondaryText)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recap.sharedLaughs.isEmpty ? "No shared laughs" : "You both laughed at \(Timecode.list(recap.sharedLaughs))")
    }
}

/// The connection, in two or three plain sentences.
struct ConnectionStoryView: View {
    let record: SessionRecord
    var body: some View {
        let sentences = record.connectionStory
        if !sentences.isEmpty {
            Text(sentences.joined(separator: " "))
                .font(.caption).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("The connection: " + sentences.joined(separator: " "))
        }
    }
}

/// Our sofa ▸ Sofa diary: one entry per film recap, newest first; each can be deleted.
struct SofaDiaryCard: View {
    let sessions: [SessionRecord]
    @EnvironmentObject var stats: StatsModel
    @State private var showAll = false
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM yyyy")
        return f
    }()

    var body: some View {
        let entries = sessions.filter { !$0.recaps.isEmpty }.reversed()
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Sofa diary", symbol: "book.closed")
                ForEach(Array(entries.prefix(showAll ? 200 : 4)), id: \.id) { record in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(Self.dayFormat.string(from: record.start)).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                            Spacer()
                            Button("Delete") { stats.deleteRecaps(of: record.id) }
                                .buttonStyle(.link).font(.caption).foregroundStyle(Theme.accent)
                                .help("Forgets this diary entry on this Mac; the evening itself stays")
                        }
                        ForEach(Array(record.recaps.enumerated()), id: \.offset) { _, recap in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(FilmTitle.clean(recap.film) ?? recap.film).font(.callout.weight(.semibold))
                                if recap.momentsOn, recap.duration > 0, !recap.sharedLaughs.isEmpty { LaughTimeline(recap: recap) }
                                Text(recap.lines.joined(separator: " · ")).font(.caption).fixedSize(horizontal: false, vertical: true)
                                ForEach(recap.keptQuotes, id: \.text) { q in
                                    Text("★ “\(q.text)”").font(.caption.italic()).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
                }
                if entries.count > 4 {
                    Button(showAll ? "Show fewer" : "Show all \(entries.count)") { showAll.toggle() }
                        .buttonStyle(.link).font(.caption).foregroundStyle(Theme.accent)
                }
                Text("Kept on this Mac only. No sound or picture, just times and the quotes you chose.").font(.caption2).foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(CardBackground())
        }
    }
}
