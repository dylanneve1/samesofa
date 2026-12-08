import AppKit
import SameSofaCore
import SameSofaKit
import SwiftUI

// "Our sofa": the evenings you spent together, the report after each call,
// and "Stats for nerds" over a call. All of it stays on this Mac.

/// The stats store, for SwiftUI.
final class StatsModel: ObservableObject {
    @Published private(set) var sessions: [SessionRecord] = []
    /// The call that just ended: its report card is shown until dismissed.
    @Published var lastReport: SessionRecord?
    @Published private(set) var readOnly = false
    let store: SofaStatsStore

    init(store: SofaStatsStore) {
        self.store = store
        refresh()
    }

    /// The real file for a person; a given file or memory for scripted runs.
    static func make() -> StatsModel {
        let options = LaunchOptions.shared
        let url = options.isScripted ? options.statsFile : SofaStatsStore.defaultURL
        let model = StatsModel(store: SofaStatsStore(url: url))
        if options.statsDemo, model.sessions.isEmpty {
            for s in StatsModel.demoSessions() { model.store.add(s) }
            model.refresh()
            if LaunchOptions.shared.show == "report" { model.lastReport = model.sessions.last }
        }
        return model
    }

    func refresh() {
        sessions = store.sessions
        readOnly = store.readOnly
    }

    func add(_ record: SessionRecord) {
        store.add(record)
        refresh()
        lastReport = record
    }

    func clear() {
        store.clear()
        lastReport = nil
        refresh()
    }

    /// Calls whose notes are being summed up right now.
    @Published private(set) var summarizing: Set<UUID> = []

    /// Sums up a call's notes on this Mac (Apple Intelligence if there is one), then keeps them with the call.
    /// `sparkles`: Sofa sparkles is on, so the evening also gets one sweet line from the on-device model.
    func summarize(_ record: SessionRecord, sparkles: Bool = false) {
        guard let notes = record.conversation else { return }
        summarizing.insert(record.id)
        let partner = record.partnerName ?? "Partner"
        Task { @MainActor in
            var done = await NotesSummarizer.summarize(notes, partnerName: partner)
            if sparkles, SofaSparkles.isAvailable {
                done.evening = await SofaSparkles.eveningLine(done, partnerName: partner)
            }
            self.summarizing.remove(record.id)
            // Deleted meanwhile (or all stats cleared): stays deleted.
            guard var current = self.store.sessions.first(where: { $0.id == record.id }), current.conversation != nil else { return }
            current.conversation = done
            self.store.update(current)
            self.refresh()
            if self.lastReport?.id == record.id { self.lastReport = current }
        }
    }

    func deleteNotes(of id: UUID) {
        store.deleteNotes(of: id)
        refresh()
        if lastReport?.id == id { lastReport?.conversation = nil }
    }

    func deleteAllNotes() {
        store.deleteAllNotes()
        refresh()
        lastReport?.conversation = nil
    }

    var hasNotes: Bool { sessions.contains { $0.conversation != nil } }

    var partnerName: String? { sessions.last(where: { $0.partnerName != nil })?.partnerName }

    /// Made-up evenings for screenshots (`--stats-demo`): about four months, two or three a week.
    static func demoSessions(now: Date = Date()) -> [SessionRecord] {
        var rng = SplitMix(seed: 7)
        let films = ["Evening Light", "The Long Way Home", "Paper Moons", "Harbour Lights", "A Quiet Year", "Small Hours",
                     "The Lighthouse Keeper", "Northern Lights", "Summer at the Lake", "Kites"]
        let cal = Calendar.current
        var sessions: [SessionRecord] = []
        var filmIndex = 0
        for daysBack in stride(from: 120, through: 0, by: -1) {
            let chance = daysBack < 30 ? 0.5 : 0.33
            guard rng.next() < chance, let day = cal.date(byAdding: .day, value: -daysBack, to: now) else { continue }
            var start = cal.date(bySettingHour: 20 + Int(rng.next() * 2), minute: Int(rng.next() * 50), second: 0, of: day) ?? day
            if daysBack == 0 { start = now.addingTimeInterval(-2.3 * 3600) }
            var r = SessionRecord(start: start, end: start, partnerName: "Sam")
            var length = 1800 + rng.next() * 5400
            if rng.next() < 0.7 {
                let duration = 5400 + rng.next() * 2400
                let watched = min(duration, length * (0.6 + rng.next() * 0.35))
                let finished = rng.next() < 0.8
                r.films.append(FilmWatch(title: films[filmIndex % films.count], watchedSeconds: watched,
                                         furthest: finished ? duration : watched, duration: duration))
                if finished { filmIndex += 1 }
                length = max(length, watched + 600)
            }
            r.end = start.addingTimeInterval(length)
            r.reactionsSent = ["❤️": Int(rng.next() * 6), "😂": Int(rng.next() * 4)]
            r.reactionsReceived = ["❤️": Int(rng.next() * 7), "🍿": Int(rng.next() * 2)]
            for _ in 0..<Int(length / 5) {
                r.quality.add(rttMs: 28 + rng.next() * 30, lossPercent: rng.next() < 0.95 ? 0 : rng.next() * 2, jitterMs: 2 + rng.next() * 4, path: .internet)
            }
            if rng.next() < 0.3 {
                let pool = [["holiday plans", "Lisbon", "trams"], ["work", "the new flat", "paint colours"], ["Christmas", "presents", "family"],
                            ["the garden", "tomatoes"], ["birthday", "dinner"], ["music", "concert tickets"]]
                let month = Calendar.current.component(.month, from: start)
                let topics = pool[(month + Int(rng.next() * 2)) % pool.count]
                r.conversation = ConversationNotes(transcript: [TranscriptLine(speaker: .me, text: "We talked about \(topics.joined(separator: " and ")).", at: start)],
                                                   summary: "You talked about \(topics.joined(separator: ", ")).", topics: topics,
                                                   summarizer: NotesSummarizer.name)
            }
            if let film = r.films.first, film.watchedSeconds > 1800, rng.next() < 0.35 {
                let laughs = (0..<Int(rng.next() * 4)).map { _ in (rng.next() * film.furthest).rounded() }.sorted()
                r.recaps = [FilmRecap(film: film.title, duration: film.duration, sharedLaughs: laughs, playingSeconds: film.watchedSeconds,
                                      pausedSeconds: (rng.next() * 900).rounded(), talkSeconds: film.watchedSeconds * (0.05 + rng.next() * 0.2), momentsOn: true)]
            }
            if rng.next() < 0.08 { r.reconnects = 1 }
            if rng.next() < 0.06 { r.notes = [.bluetoothMicSwitched] }
            sessions.append(r)
        }
        // The last one: the report card in the screenshots.
        if var last = sessions.popLast() {
            last.films = [FilmWatch(title: "Evening Light", watchedSeconds: 5820, furthest: 6240, duration: 6240)]
            last.reactionsSent = ["❤️": 4, "😂": 2]
            last.reactionsReceived = ["❤️": 6]
            last.reconnects = 0
            last.notes = [.echoWorkingHard]
            let t = last.start
            last.conversation = ConversationNotes(
                transcript: [TranscriptLine(speaker: .me, text: "Shall we finish Evening Light tonight?", at: t),
                             TranscriptLine(speaker: .partner, text: "Yes! I will get the big blanket.", at: t.addingTimeInterval(5)),
                             TranscriptLine(speaker: .me, text: "That bit with the lighthouse was so lovely.", at: t.addingTimeInterval(3600)),
                             TranscriptLine(speaker: .partner, text: "Next Saturday we should watch Kites. I will book the cinema for Sunday too.", at: t.addingTimeInterval(7000))],
                summary: "You finished Evening Light together and both loved the lighthouse scene. You planned Kites for next Saturday and a cinema trip on Sunday.",
                topics: ["Evening Light", "the lighthouse scene", "weekend plans", "Kites"],
                todos: ["Sam: book the cinema for Sunday", "Me: bring the popcorn on Saturday"],
                moments: ["That bit with the lighthouse was so lovely."],
                films: ["Evening Light"], summarizer: NotesSummarizer.name)
            last.end = last.start.addingTimeInterval(2.2 * 3600)
            // 1.7: the sofa diary entry and the connection in words (made-up, like everything here).
            last.recaps = [FilmRecap(film: "Evening Light", duration: 6240, sharedLaughs: [1210, 2530, 4415], playingSeconds: 5820,
                                     pausedSeconds: 540, talkSeconds: 812, momentsOn: true,
                                     keptQuotes: [KeptQuote(text: "That bit with the lighthouse was so lovely.", speaker: .me)])]
            last.reconnects = 1
            last.drops = [DropRecord(at: last.start.addingTimeInterval(3100), seconds: 4)]
            sessions.append(last)
        }
        return sessions
    }

    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }
}

private let dayFormat: DateFormatter = {
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate("EEE d MMM")
    return f
}()

private let shortDateFormat: DateFormatter = {
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate("d MMM yyyy")
    return f
}()

extension SessionVerdict.Tone {
    var color: Color {
        switch self {
        case .good: return Color(red: 0.55, green: 0.85, blue: 0.6)
        case .note: return Theme.accent
        case .trouble: return Color(red: 1, green: 0.45, blue: 0.42)
        }
    }
}

extension QualityGrade {
    var color: Color {
        switch self {
        case .excellent, .good: return Color(red: 0.55, green: 0.85, blue: 0.6)
        case .fair: return Theme.accent
        case .poor: return Color(red: 1, green: 0.45, blue: 0.42)
        case .unknown: return .white.opacity(0.4)
        }
    }
}

// MARK: The window

/// Window ▸ Our Sofa (⇧⌘Y) and the button on the first screen.
struct OurSofaView: View {
    @EnvironmentObject var stats: StatsModel
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var pairing: PairingController
    @State private var confirmClear = false
    @State private var confirmNotes = false
    @State private var showAll = false

    private var name: String { pairing.partner?.name ?? stats.partnerName ?? "your partner" }

    var body: some View {
        let summary = SofaSummary(sessions: stats.sessions)
        ScrollViewReader { scroller in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(summary)
                if !settings.statsEnabled {
                    banner("Stats are switched off, so new evenings aren't added. Turn them on in Settings ▸ Our sofa.", symbol: "pause.circle")
                }
                if stats.readOnly {
                    banner("These stats were written by a newer SameSofa. They are shown, but this copy won't change them.", symbol: "exclamationmark.circle")
                }
                if summary.sessions.isEmpty {
                    emptyState
                } else {
                    ThisWeekCard(summary: summary, name: name)
                    tiles(summary)
                    HeatmapCard(summary: summary)
                    HStack(alignment: .top, spacing: 18) {
                        FilmsCard(films: summary.films)
                        LittleThingsCard(summary: summary)
                            .frame(width: 230)
                    }
                    if stats.hasNotes { TopicsCard(sessions: summary.sessions).id("talk") }
                    SofaDiaryCard(sessions: summary.sessions).id("diary")
                    recent(summary).id("recent")
                }
                footer.id("footer")
            }
            .padding(28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            // Screenshots: the lower half.
            if LaunchOptions.shared.show == "sofa-diary" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { scroller.scrollTo("diary", anchor: .top) }
            }
            if LaunchOptions.shared.show == "sofa-bottom" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { scroller.scrollTo(stats.hasNotes ? "talk" : "recent", anchor: .top) }
            }
        }
        }
        .background(Theme.background)
        .frame(minWidth: 640, minHeight: 520)
        .confirmationDialog("Clear all stats?", isPresented: $confirmClear) {
            Button("Clear Stats", role: .destructive) { stats.clear() }
        } message: {
            Text("Every evening, film and reaction count on this Mac is forgotten. Your partner's Mac keeps its own.")
        }
    }

    private func header(_ summary: SofaSummary) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "sofa.fill").font(.system(size: 34)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("You & \(name)").font(.system(size: 30, weight: .bold, design: .rounded))
                if let first = summary.sessions.first {
                    Text("\(summary.sessions.count) evening\(summary.sessions.count == 1 ? "" : "s") on the sofa since \(shortDateFormat.string(from: first.start))")
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    Text("Our sofa").foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "popcorn").font(.system(size: 40)).foregroundStyle(Theme.accent.opacity(0.8))
            Text("Your evenings together will show up here").font(.title3.weight(.semibold))
            Text("Time on the sofa, the films you watched and how far you got, hearts sent, and a little report after every call.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 50)
        .background(card)
    }

    private func tiles(_ summary: SofaSummary) -> some View {
        HStack(spacing: 14) {
            StatTile(symbol: "sofa", title: "Together", value: DurationText.short(summary.totalTogether),
                     detail: "in \(summary.sessions.count) call\(summary.sessions.count == 1 ? "" : "s")")
            StatTile(symbol: "film", title: "Watching", value: DurationText.short(summary.totalWatching),
                     detail: "\(summary.films.count) film\(summary.films.count == 1 ? "" : "s")")
            StatTile(symbol: "moon.stars", title: "Longest evening", value: DurationText.short(summary.longest?.duration ?? 0),
                     detail: summary.longest.map { dayFormat.string(from: $0.start) } ?? "")
            StatTile(symbol: "flame", title: "Streak", value: "\(summary.weekStreak) week\(summary.weekStreak == 1 ? "" : "s")",
                     detail: summary.weekStreak > 0 ? "in a row with a call" : "a call this week starts one")
        }
    }

    private func recent(_ summary: SofaSummary) -> some View {
        let all = Array(summary.sessions.reversed())
        let shown = showAll ? all : Array(all.prefix(6))
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Recent evenings", symbol: "clock")
            VStack(spacing: 0) {
                ForEach(shown) { s in
                    SessionRow(record: s, open: LaunchOptions.shared.show == "sofa-bottom" && s.id == shown.first?.id)
                    if s.id != shown.last?.id { Divider().overlay(Color.white.opacity(0.06)) }
                }
            }
            if all.count > 6 {
                Button(showAll ? "Show fewer" : "Show all \(all.count)") { withAnimation { showAll.toggle() } }
                    .buttonStyle(.link).foregroundStyle(Theme.accent)
            }
        }
        .padding(18)
        .background(card)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
            Text("Kept on this Mac only. Nothing about your evenings is sent anywhere, not even to \(name).")
                .font(.callout).foregroundStyle(Theme.secondaryText)
            Spacer()
            if stats.hasNotes {
                Button("Delete All Notes…") { confirmNotes = true }
            }
            Button("Clear Stats…") { confirmClear = true }
                .disabled(stats.sessions.isEmpty && !stats.readOnly)
        }
        .padding(.top, 4)
        .confirmationDialog("Delete all conversation notes?", isPresented: $confirmNotes) {
            Button("Delete All Notes", role: .destructive) { stats.deleteAllNotes() }
        } message: {
            Text("Every transcript and summary on this Mac is forgotten. Times, films and reactions stay.")
        }
    }

    private func banner(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent.opacity(0.14)))
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.cardBorder))
    }
}

struct SectionTitle: View {
    let text: String
    let symbol: String
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold)).textCase(.uppercase).tracking(0.6)
            .foregroundStyle(Theme.secondaryText)
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(18)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.cardBorder))
    }
}

struct StatTile: View {
    let symbol: String
    let title: String
    let value: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardBackground())
        .accessibilityElement(children: .combine)
    }
}

/// The warm card at the top: this week, in a sentence or two.
struct ThisWeekCard: View {
    let summary: SofaSummary
    let name: String

    var body: some View {
        let w = summary.thisWeek, last = summary.lastWeek
        VStack(alignment: .leading, spacing: 10) {
            Text("THIS WEEK").font(.system(size: 12, weight: .bold)).tracking(1).foregroundStyle(.black.opacity(0.55))
            if w.calls == 0 {
                Text("No evening on the sofa yet this week").font(.system(size: 24, weight: .bold, design: .rounded))
                Text(last.calls > 0 ? "Last week: \(last.calls) evening\(last.calls == 1 ? "" : "s"), \(DurationText.short(last.together)) together."
                     : "Call \(name) and put a film on.")
                    .foregroundStyle(.black.opacity(0.65))
            } else {
                Text("\(w.calls) evening\(w.calls == 1 ? "" : "s") · \(DurationText.short(w.together)) together")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                HStack(spacing: 18) {
                    chip("film", w.films == 0 ? "No film yet" : "\(w.films) film\(w.films == 1 ? "" : "s"), \(DurationText.short(w.watching))")
                    chip("heart.fill", "\(w.hearts) heart\(w.hearts == 1 ? "" : "s")")
                    if summary.weekStreak > 1 { chip("flame.fill", "\(summary.weekStreak)-week streak") }
                }
                if last.calls > 0 {
                    let diff = w.together - last.together
                    Text(abs(diff) < 600 ? "About the same as last week." : diff > 0 ? "\(DurationText.short(diff)) more than last week."
                         : "Last week: \(DurationText.short(last.together)).")
                        .font(.callout).foregroundStyle(.black.opacity(0.6))
                }
            }
        }
        .foregroundStyle(.black.opacity(0.85))
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accent, Color(red: 1, green: 0.78, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .accessibilityElement(children: .combine)
    }

    private func chip(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 14, weight: .semibold))
    }
}

/// Twenty weeks of evenings, a square a day, warmer for longer.
struct HeatmapCard: View {
    let summary: SofaSummary
    static let weeks = 32

    var body: some View {
        let columns = summary.heatmap(weeks: Self.weeks)
        let longest = max(3600, summary.dayTotals.values.max() ?? 0)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: "Evenings", symbol: "calendar")
                Spacer()
                HStack(spacing: 4) {
                    Text("less").font(.caption2).foregroundStyle(Theme.secondaryText)
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { v in cell(v) }
                    Text("more").font(.caption2).foregroundStyle(Theme.secondaryText)
                }
                .accessibilityHidden(true)
            }
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .trailing, spacing: 4) {
                    ForEach(0..<7, id: \.self) { d in
                        Text(d % 2 == 0 ? weekdayLetter(d) : "").font(.system(size: 9)).foregroundStyle(Theme.secondaryText)
                            .frame(width: 14, height: 15)
                    }
                }
                ForEach(Array(columns.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { d in
                            if let day = week[d] {
                                cell(day.seconds > 0 ? 0.15 + 0.85 * min(1, day.seconds / longest) : 0)
                                    .help(day.seconds > 0 ? "\(dayFormat.string(from: day.day)): \(DurationText.short(day.seconds)) together" : dayFormat.string(from: day.day))
                            } else {
                                Color.clear.frame(width: 15, height: 15)
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Calendar of the last \(Self.weeks) weeks: \(summary.dayTotals.count) days with a call")
        }
        .modifier(CardBackground())
    }

    private func cell(_ v: Double) -> some View {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            .fill(v <= 0 ? Color.white.opacity(0.07) : Theme.accent.opacity(0.25 + 0.75 * v))
            .frame(width: 15, height: 15)
    }

    private func weekdayLetter(_ index: Int) -> String {
        let cal = Calendar.current
        let symbols = cal.veryShortWeekdaySymbols
        return symbols[(cal.firstWeekday - 1 + index) % 7]
    }
}

struct FilmsCard: View {
    let films: [SofaSummary.FilmEntry]
    @State private var showAll = false

    var body: some View {
        let shown = showAll ? films : Array(films.prefix(6))
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Films watched together", symbol: "film.stack")
            if films.isEmpty {
                Text("No films yet: just the two of you so far.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(shown) { f in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(f.title).font(.body.weight(.semibold)).lineLimit(1)
                        if f.times > 1 { Text("×\(f.times)").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
                        Spacer()
                        Text(dayFormat.string(from: f.lastWatched)).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    HStack(spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.1))
                                Capsule().fill(Theme.accent).frame(width: geo.size.width * max(0.02, f.bestFraction))
                            }
                        }
                        .frame(height: 5)
                        Text(f.bestFraction >= 0.97 ? "finished" : f.bestFraction > 0 ? "\(Int(f.bestFraction * 100))%" : DurationText.short(f.watchedSeconds))
                            .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText).frame(width: 56, alignment: .trailing)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if films.count > 6 {
                Button(showAll ? "Show fewer" : "Show all \(films.count)") { withAnimation { showAll.toggle() } }
                    .buttonStyle(.link).foregroundStyle(Theme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardBackground())
    }
}

struct LittleThingsCard: View {
    let summary: SofaSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Little things", symbol: "sparkles")
            if let fav = summary.favouriteReaction {
                HStack(spacing: 12) {
                    Text(fav.emoji).font(.system(size: 38))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Favourite reaction").font(.caption).foregroundStyle(Theme.secondaryText)
                        Text("\(fav.count) times").font(.title3.weight(.semibold))
                    }
                }
                .accessibilityElement(children: .combine)
            } else {
                Text("No reactions yet (R in a call)").foregroundStyle(Theme.secondaryText)
            }
            Divider().overlay(Color.white.opacity(0.08))
            HStack(spacing: 18) {
                hearts("Sent", summary.heartsSent)
                hearts("Received", summary.heartsReceived)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardBackground())
    }

    private func hearts(_ title: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("\(count)", systemImage: "heart.fill").font(.title3.weight(.semibold)).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.5))
            Text("hearts \(title.lowercased())").font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One evening in the list; a click shows how the connection did.
struct SessionRow: View {
    let record: SessionRecord
    @State var open = false

    var body: some View {
        let v = record.verdict
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dayFormat.string(from: record.start)).font(.body.weight(.semibold))
                        Text(filmsLine).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    if record.conversation != nil { Text("📝").font(.caption).help("This call has conversation notes") }
                    Text(DurationText.short(record.duration)).font(.callout.monospacedDigit())
                    Label(v.headline, systemImage: v.symbol).font(.caption).foregroundStyle(v.tone.color)
                        .lineLimit(1).frame(width: 250, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Theme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    SessionDetails(record: record)
                    ConnectionStoryView(record: record)
                    if let notes = record.conversation { NotesDetails(record: record, notes: notes) }
                }
                .padding(.bottom, 6).transition(.opacity)
            }
        }
        .padding(.vertical, 9)
    }

    private var filmsLine: String {
        if record.films.isEmpty { return "Just the two of you" }
        return record.films.map { f in f.fraction > 0 ? "\(f.title) (\(f.fraction >= 0.97 ? "finished" : "\(Int(f.fraction * 100))%"))" : f.title }
            .joined(separator: ", ")
    }
}

/// The figures behind a verdict.
struct SessionDetails: View {
    let record: SessionRecord
    var body: some View {
        let q = record.quality
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
            GridRow {
                detail("Connection", q.samples > 0 ? q.grade.word : "Not measured", color: q.grade.color)
                detail("Path", q.path?.words ?? "Unknown")
            }
            GridRow {
                detail("Round trip", q.samples > 0 ? String(format: "%.0f ms average, %.0f ms worst", q.averageRttMs, q.worstRttMs) : "–")
                detail("Lost packets", q.samples > 0 ? String(format: "%.1f%% average, %.1f%% worst", q.averageLoss, q.worstLoss) : "–")
            }
            GridRow {
                detail("Reconnects", record.reconnects == 0 ? "None" : "\(record.reconnects)")
                detail("Reactions", reactionsLine)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
    }

    private var reactionsLine: String {
        let sent = record.reactionsSent.values.reduce(0, +), got = record.reactionsReceived.values.reduce(0, +)
        return "\(sent) sent, \(got) received"
    }

    private func detail(_ title: String, _ value: String, color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            Text(value).font(.caption.monospacedDigit()).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: The report after a call

/// "That was 2 h 12 min together": shown when a call ends, until dismissed. Kept under "Recent evenings".
struct SessionReportCard: View {
    let record: SessionRecord
    var summarizing = false
    let dismiss: () -> Void
    let openSofa: () -> Void

    var body: some View {
        let v = record.verdict
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("That was \(DurationText.short(record.duration)) together").font(.system(size: 19, weight: .bold, design: .rounded))
                    if let name = record.partnerName {
                        Text("with \(name)").font(.callout).foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24) }
                    .buttonStyle(CircleButtonStyle())
                    .help("Dismiss")
                    .accessibilityLabel("Dismiss the report")
                    .keyboardShortcut(.cancelAction)
            }
            if record.films.isEmpty {
                Label("No film: just the two of you", systemImage: "sofa").font(.callout)
            }
            ForEach(Array(record.films.enumerated()), id: \.offset) { _, f in
                HStack(spacing: 8) {
                    Image(systemName: "film").foregroundStyle(Theme.accent).accessibilityHidden(true)
                    Text(f.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text(f.fraction >= 0.97 ? "finished" : f.fraction > 0 ? "\(Int(f.fraction * 100))% watched" : DurationText.short(f.watchedSeconds))
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                }
            }
            HStack(spacing: 16) {
                figure("Connection", record.quality.samples > 0 ? record.quality.grade.word : "–", record.quality.grade.color)
                figure("Round trip", record.quality.samples > 0 ? String(format: "%.0f ms", record.quality.averageRttMs) : "–")
                figure("Worst", record.quality.samples > 0 ? String(format: "%.0f ms", record.quality.worstRttMs) : "–")
                figure("Reconnects", "\(record.reconnects)")
            }
            Label(v.headline, systemImage: v.symbol)
                .font(.callout.weight(.semibold)).foregroundStyle(v.tone.color)
                .fixedSize(horizontal: false, vertical: true)
            ConnectionStoryView(record: record)
            if !record.recaps.isEmpty {
                Divider().overlay(Color.white.opacity(0.08))
                FilmRecapSection(record: record)
            }
            if let notes = record.conversation {
                Divider().overlay(Color.white.opacity(0.08))
                if summarizing {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("📝 Summing up your notes on this Mac…").font(.caption) }
                } else if let summary = notes.summary {
                    if let evening = notes.evening {
                        Text("✨ " + evening).font(.callout.italic()).foregroundStyle(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .help("A line about your evening by the on-device model (Sofa sparkles)")
                    }
                    Text("📝 " + summary).font(.callout).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                    if !notes.todos.isEmpty {
                        Text(notes.todos.prefix(3).map { "☐ \($0)" }.joined(separator: "\n")).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                } else {
                    Text("📝 \(notes.transcript.count) lines of notes kept. \(notes.summaryUnavailable ?? "")").font(.caption)
                        .foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Our sofa…", action: openSofa).buttonStyle(.link).foregroundStyle(Theme.accent)
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(red: 0.11, green: 0.10, blue: 0.12)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.accent.opacity(0.35)))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Report on the call that just ended")
    }

    private func figure(_ title: String, _ value: String, _ color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            Text(value).font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small button on the first screen and in the menu.
struct OurSofaMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Our Sofa") { openWindow(id: "sofa") }
            .keyboardShortcut("y", modifiers: [.command, .shift])
    }
}

// MARK: Stats for nerds

/// The live figures over a call (I, or the ⓘ panel). Read once a second, only while shown.
struct NerdStatsOverlay: View {
    @ObservedObject var monitor: CallMonitor
    @ObservedObject var party: Party
    let close: () -> Void

    var body: some View {
        let r = monitor.readout
        let f = r.figures
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Stats for nerds").font(.system(size: 13, weight: .bold))
                Circle().fill(f.grade.color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(f.grade.word).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).help("Hide (I)").accessibilityLabel("Hide stats for nerds")
            }
            group("Connection") {
                line("path", f.path.map { $0.words + (f.transport.map { " · \($0)" } ?? "") } ?? "–")
                line("round trip", ms(f.rttMs))
                line("jitter", ms(f.jitterMs))
                line("packet loss", f.lossPercent.map { String(format: "%.2f %%", $0) } ?? "–")
                line("can send", f.availableOutgoing.map(CallFigures.rateText) ?? "–")
            }
            group("Video") {
                line("sending", picture(f.videoOut))
                line("receiving", picture(f.videoIn))
                line("bitrate", "↑ \(CallFigures.rateText(f.videoOut?.bitrate ?? 0))  ↓ \(CallFigures.rateText(f.videoIn?.bitrate ?? 0))")
            }
            group("Voice") {
                line("codec", f.audioCodec ?? "–")
                line("bitrate", "↑ \(CallFigures.rateText(f.audioOut))  ↓ \(CallFigures.rateText(f.audioIn))")
            }
            group("Film") {
                if r.transferFraction < 1 {
                    line(r.sending ? "sending" : "receiving", String(format: "%.0f %% · %@/s", r.transferFraction * 100, bytes(r.transferRate)))
                    line("time left", r.transferETA.map { timeString($0) } ?? "–")
                } else {
                    line("transfer", party.sharedFilm == nil ? "no film" : "complete")
                }
                line("vs. timeline", signedMs(r.timelineOffsetMs))
                if party.role == .guest { line("vs. partner", signedMs(r.partnerOffsetMs)) }
                if party.role == .guest { line("clock round trip", ms(r.clockRoundTripMs)) }
            }
            group("Echo canceller") {
                line("Apple voice proc", r.voiceProcessingOn ? "on" : "off")
                line("echo removed", r.echoReductionDb.map { String(format: "%.1f dB (ERLE)", $0) } ?? "–")
                line("delay", r.echoDelayMs.map { "\($0) ms" } ?? "–")
                line("output / mic", "\(r.output ?? "–") / \(r.microphone ?? "–")")
            }
            group("This Mac") {
                line("SameSofa CPU", r.cpuPercent.map { String(format: "%.0f %%", $0) } ?? "–")
                line("camera effects", r.effectsMs.map { String(format: "%.1f ms per frame", $0) } ?? "off")
                if let level = r.effectsLevel { line("effects level", level) }
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(14)
        .frame(width: 356, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.12)))
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stats for nerds")
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(Theme.accent)
            content()
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).foregroundStyle(.white.opacity(0.55)).lineLimit(1).frame(width: 118, alignment: .leading)
            Text(value).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }

    private func picture(_ v: VideoFigures?) -> String {
        guard let v, v.width > 0 else { return "–" }
        return "\(v.width)×\(v.height) · \(String(format: "%.0f fps", v.fps))" + (v.codec.map { " · \($0)" } ?? "")
    }

    private func ms(_ v: Double?) -> String { v.map { String(format: "%.0f ms", $0) } ?? "–" }
    private func signedMs(_ v: Double?) -> String { v.map { String(format: "%+.0f ms", $0) } ?? "–" }
    private func bytes(_ v: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(v), countStyle: .file) }
}

/// Both volume sliders behind one button, for narrow windows.
struct CompactVolumeButton: View {
    @ObservedObject var party: Party
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "speaker.wave.2.fill").font(.system(size: 16)).frame(width: 38, height: 38)
        }
        .buttonStyle(CircleButtonStyle())
        .help("Film and voice volume")
        .accessibilityLabel("Volume")
        .popover(isPresented: $open, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                VolumeControl(icon: "film", value: $party.filmVolume, help: "Film volume")
                VolumeControl(icon: "person.wave.2", value: $party.voiceVolume, help: "Your partner's voice")
            }
            .padding(16)
        }
    }
}

// MARK: Conversation notes

/// "📝 Notes on", visible to both while notes run; a click stops them for both.
struct NotesIndicator: View {
    @ObservedObject var notes: ConversationNotesController
    let partnerName: String

    var body: some View {
        if notes.active {
            HStack(spacing: 8) {
                Text("📝 Notes on").font(.callout.weight(.semibold))
                Button("Stop") { notes.on = false }
                    .buttonStyle(.plain).font(.callout).foregroundStyle(Theme.accent)
                    .help("Stops conversation notes for both of you, for this call")
                    .accessibilityHint("Stops conversation notes for both of you")
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(.black.opacity(0.55)))
            .overlay(Capsule().stroke(Theme.accent.opacity(0.5)))
            .help("Each Mac writes down what its own person says, on-device. Nothing is recorded as sound, nothing goes to a server.")
        } else if let by = notes.stoppedBy {
            HStack(spacing: 8) {
                Text(by == .me ? "Notes stopped" : "\(partnerName) stopped the notes").font(.callout)
                if by == .me {
                    Button("Resume") { notes.on = true }.buttonStyle(.plain).font(.callout).foregroundStyle(Theme.accent)
                        .help("Notes start again only if \(partnerName) still has them on")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(.black.opacity(0.45)))
        }
    }
}

/// A call's notes: summary, topics, to-dos, moments, the transcript; and deleting them.
struct NotesDetails: View {
    let record: SessionRecord
    let notes: ConversationNotes
    @EnvironmentObject var stats: StatsModel
    @State private var showTranscript = false

    var body: some View {
        let partner = record.partnerName ?? "Partner"
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("📝 Conversation notes").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                Spacer()
                Button("Delete these notes") { stats.deleteNotes(of: record.id) }
                    .buttonStyle(.link).font(.caption).foregroundStyle(Theme.accent)
                    .help("Forgets this call's transcript and summary on this Mac; the rest of the evening stays")
            }
            if stats.summarizing.contains(record.id) {
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Summing up on this Mac…").font(.caption) }
            } else if let summary = notes.summary {
                if let evening = notes.evening {
                    Text("✨ " + evening).font(.callout.italic()).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
                }
                Text(summary).font(.callout).fixedSize(horizontal: false, vertical: true)
            } else if let reason = notes.summaryUnavailable {
                Text(reason).font(.caption).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if !notes.topics.isEmpty { list("Topics", [notes.topics.joined(separator: " · ")]) }
            if !notes.todos.isEmpty { list("To do", notes.todos.map { "☐ \($0)" }) }
            if !notes.moments.isEmpty { list("Moments", notes.moments.map { "“\($0.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”")))”" }) }
            if !notes.films.isEmpty { list("Film", [notes.films.joined(separator: ", ")]) }
            if !notes.transcript.isEmpty {
                DisclosureGroup(isExpanded: $showTranscript) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(notes.transcript.enumerated()), id: \.offset) { _, line in
                            (Text(line.speaker == .me ? "Me: " : "\(partner): ").bold() + Text(line.text))
                                .font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Transcript (\(notes.transcript.count) line\(notes.transcript.count == 1 ? "" : "s"))").font(.caption)
                }
            }
            if let by = notes.summarizer { Text("Summed up by \(by). No audio was kept.").font(.caption2).foregroundStyle(Theme.secondaryText) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent.opacity(0.07)))
    }

    private func list(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Text(item).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// What you talk about, month by month: from the notes only, worked out on this Mac.
struct TopicsCard: View {
    let sessions: [SessionRecord]
    private static let monthFormat: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return f
    }()

    var body: some View {
        let months = TopicAnalysis.byMonth(sessions).suffix(6)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "What you talk about", symbol: "text.bubble")
            ForEach(Array(months.reversed().enumerated()), id: \.offset) { _, month in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(Self.monthFormat.string(from: month.month)).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                        .frame(width: 110, alignment: .leading)
                    FlowChips(words: month.topics)
                }
            }
            Text("From your conversation notes, on this Mac.").font(.caption2).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardBackground())
    }
}

struct FlowChips: View {
    let words: [String]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(words, id: \.self) { w in
                Text(w).font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accent.opacity(0.16)))
            }
        }
    }
}
