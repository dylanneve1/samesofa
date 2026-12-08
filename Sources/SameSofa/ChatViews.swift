import AppKit
import Combine
import SameSofaCore
import SameSofaKit
import SwiftUI
import UniformTypeIdentifiers

// The chat (1.6): a small panel over the call (T, or the bubble button), with
// bubbles, times, "typing…", GIFs (a file, a pasted GIF or a GIF's web address;
// the bytes go over the call itself) and, with Sofa sparkles on, a ✨ menu.

/// A spark or trivia card in the chat, shown only on this Mac until sent.
struct SparkleCard: Equatable {
    enum Kind { case spark, trivia }
    let kind: Kind
    let text: String
}

/// The chat button (with how many messages are unread) for the call's button rows.
struct ChatButton: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var chat: ChatSession
    var size: CGFloat = 38

    var body: some View {
        Button { withAnimation(.spring(duration: 0.3)) { model.chatShown.toggle() } } label: {
            Image(systemName: model.chatShown ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                .font(.system(size: size * 0.4)).frame(width: size, height: size)
                .overlay(alignment: .topTrailing) {
                    if chat.log.unread > 0 {
                        Text(chat.log.unread > 9 ? "9+" : "\(chat.log.unread)")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                            .background(Capsule().fill(Color.pink))
                            .offset(x: 4, y: -4)
                            .transition(.scale)
                            .accessibilityLabel("\(chat.log.unread) unread")
                    }
                }
        }
        .buttonStyle(CircleButtonStyle())
        .help("Chat (T)")
        .accessibilityLabel("Chat")
        .animation(.spring(duration: 0.25), value: chat.log.unread)
    }
}

/// The chat panel over the call.
struct ChatPanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var party: Party
    @ObservedObject var chat: ChatSession
    let partnerName: String
    @State private var text = ""
    @State private var dropTargeted = false
    @State private var sparkling = false
    @State private var variety = Int.random(in: 0..<1000)
    @FocusState private var focused: Bool

    private var problem: String? { chat.sendProblem(partnerName: partnerName) }
    private var sparkles: Bool { settings.sofaSparkles && SofaSparkles.isAvailable }
    private var film: String? { party.filmName.flatMap(FilmTitle.clean) }

    var body: some View {
        VStack(spacing: 0) {
            header
            SeasonalDivider()
            messages
            if let notice = chat.notice {
                Text(notice).font(.caption).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(4))
                        if chat.notice == notice { chat.notice = nil }
                    }
            }
            Divider().overlay(Color.white.opacity(0.08))
            input
        }
        .frame(width: 310)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.10, green: 0.09, blue: 0.11).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(dropTargeted ? Theme.accent : Color.white.opacity(0.1), lineWidth: dropTargeted ? 2 : 1))
        .snowCap(cornerRadius: 18, height: 6)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 8)
        .onDrop(of: [.gif, .fileURL, .url], isTargeted: $dropTargeted) { providers in
            GifIntake.take(providers, chat: chat)
        }
        .onAppear {
            chat.isOpen = true
            focused = true
        }
        .onDisappear {
            chat.isOpen = false
            chat.typingStopped()
        }
        .onExitCommand { withAnimation { model.chatShown = false } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chat with \(partnerName)")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("💬").accessibilityHidden(true)
            Text(partnerName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer()
            if sparkles { sparkleMenu }
            Button { withAnimation { model.chatShown = false } } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22)
            }
            .buttonStyle(.plain).foregroundStyle(Theme.secondaryText)
            .help("Close the chat (T or esc)")
            .accessibilityLabel("Close the chat")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private var sparkleMenu: some View {
        Menu {
            Button("Conversation spark") { spark() }
            Button(film.map { "Trivia about \($0)" } ?? "Film trivia (needs a film)") { trivia() }
                .disabled(film == nil)
        } label: {
            if sparkling { ProgressView().controlSize(.mini) } else { Text("✨") }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(sparkling)
        .help("Sofa sparkles: a spark or film trivia, by Apple Intelligence on this Mac")
        .accessibilityLabel("Sofa sparkles")
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    if chat.log.entries.isEmpty {
                        Text(problem ?? "Say hi to \(partnerName) 💕\nDrop a GIF here, or paste a GIF's link.")
                            .font(.caption).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
                            .padding(.top, 30)
                    }
                    ForEach(chat.log.entries) { entry in
                        if entry.isAI, let card = model.sparkleCards[entry.id] {
                            SparkleCardView(card: card, partnerName: partnerName, canSend: problem == nil,
                                            send: { sendCard(entry.id, card) },
                                            again: { card.kind == .spark ? spark(replacing: entry.id) : trivia(replacing: entry.id) },
                                            dismiss: { dropCard(entry.id) })
                                .id(entry.id)
                        } else if !entry.isAI {
                            ChatBubble(entry: entry).id(entry.id)
                        }
                    }
                    if chat.partnerTyping {
                        TypingDots(name: partnerName).id("typing").frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .frame(height: 270)
            .onChange(of: chat.log.entries.last?.id) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) } }
            }
            .onChange(of: chat.partnerTyping) { _, typing in
                if typing { withAnimation { proxy.scrollTo("typing", anchor: .bottom) } }
            }
            .onAppear { if let id = chat.log.entries.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
        }
    }

    private var input: some View {
        HStack(spacing: 6) {
            Menu {
                Button("Choose a GIF…") { GifIntake.choose(chat: chat) }
                Button("Paste GIF") { GifIntake.paste(chat: chat) }
            } label: {
                Text("GIF").font(.system(size: 10, weight: .heavy))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Send a GIF (up to 2 MB): choose a file, paste one, drop one here, or paste a GIF's link")
            .accessibilityLabel("Send a GIF")
            TextField(problem ?? (Theme.festive ? "Say something merry…" : "Say something sweet…"), text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit(send)
                .onChange(of: text) { _, value in chat.typingChanged(value) }
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 20))
                    .overlay(alignment: .top) { if Theme.festive { SnowOnButton() } }
            }
            .buttonStyle(.plain)
            .foregroundStyle(text.trimmingCharacters(in: .whitespaces).isEmpty ? Theme.secondaryText : Theme.accent)
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            .help("Send (return)")
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .disabled(problem != nil)
    }

    private func send() {
        guard problem == nil else { return }
        chat.send(typed: text)
        text = ""
        focused = true
    }

    // MARK: Sparkles

    private func spark(replacing old: String? = nil) {
        sparkling = true
        variety += 1
        let film = self.film, n = variety
        Task { @MainActor in
            let text = await SofaSparkles.spark(film: film, variety: n)
            sparkling = false
            if let old { dropCard(old) }
            let id = chat.addLocal(text)
            model.sparkleCards[id] = SparkleCard(kind: .spark, text: text)
        }
    }

    private func trivia(replacing old: String? = nil) {
        guard let film else { return }
        sparkling = true
        Task { @MainActor in
            let facts = await SofaSparkles.trivia(film: film)
            sparkling = false
            if let old { dropCard(old) }
            guard let facts else {
                chat.notice = "No trivia for \(film) this time"
                return
            }
            let text = facts.map { "• \($0)" }.joined(separator: "\n")
            let id = chat.addLocal(text)
            model.sparkleCards[id] = SparkleCard(kind: .trivia, text: text)
        }
    }

    private func sendCard(_ id: String, _ card: SparkleCard) {
        switch card.kind {
        case .spark: chat.sendMessage(ChatMessage(text: "✨ " + card.text))
        case .trivia: chat.sendMessage(ChatMessage(text: "🎬 Film trivia (AI-generated, may be wrong):\n" + card.text))
        }
        dropCard(id)
    }

    private func dropCard(_ id: String) {
        chat.removeLocal(id)
        model.sparkleCards[id] = nil
    }
}

/// One message.
struct ChatBubble: View {
    let entry: ChatEntry
    private var mine: Bool { !entry.fromPartner }

    var body: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
            content
            Text(ChatTime.label(entry.message.sentAt))
                .font(.system(size: 9)).foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .transition(.asymmetric(insertion: .scale(scale: 0.8, anchor: mine ? .bottomTrailing : .bottomLeading).combined(with: .opacity),
                                removal: .opacity))
    }

    @ViewBuilder private var content: some View {
        if let gif = entry.message.gif {
            gifView(gif)
        } else if let link = entry.message.link, let url = URL(string: link) {
            Link(destination: url) {
                Label(url.host ?? link, systemImage: "link").font(.system(size: 13)).lineLimit(2)
            }
            .help(link)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(bubbleShape.fill(fill))
        } else if let text = entry.message.text {
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(mine ? Color.black.opacity(0.85) : .white)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(bubbleShape.fill(fill))
                .frame(maxWidth: 230, alignment: mine ? .trailing : .leading)
        }
    }

    private var fill: Color { mine ? Theme.accent : Color.white.opacity(0.12) }
    private var bubbleShape: some Shape { RoundedRectangle(cornerRadius: 15, style: .continuous) }

    @ViewBuilder private func gifView(_ info: ChatGifInfo) -> some View {
        let width: CGFloat = 180
        let height = min(220, max(60, width / CGFloat(info.aspect ?? 1.3)))
        VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
            switch entry.gif {
            case .ready(let data):
                AnimatedGif(data: data).frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel(mine ? "A GIF you sent" : "A GIF")
            case .loading(let f):
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08))
                    VStack(spacing: 4) {
                        ProgressView(value: f).frame(width: 90)
                        Text(mine ? "Sending GIF…" : "GIF on its way…").font(.caption2).foregroundStyle(Theme.secondaryText)
                    }
                }
                .frame(width: width, height: height)
            case .missing(let why):
                Label(why, systemImage: "photo").font(.caption).foregroundStyle(Theme.secondaryText)
                    .padding(8).background(bubbleShape.fill(Color.white.opacity(0.08)))
            default:
                Label("GIF", systemImage: "photo").font(.caption).foregroundStyle(Theme.secondaryText)
                    .padding(8).background(bubbleShape.fill(Color.white.opacity(0.08)))
            }
            if let source = info.source {
                Text("via \(source)").font(.system(size: 9)).foregroundStyle(Theme.secondaryText).padding(.horizontal, 4)
            }
        }
    }
}

/// A spark or trivia card: only on this Mac until sent.
struct SparkleCardView: View {
    let card: SparkleCard
    let partnerName: String
    let canSend: Bool
    let send: () -> Void
    let again: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(card.kind == .spark ? "✨ A spark, just for you" : "🎬 Film trivia").font(.caption.weight(.semibold))
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.secondaryText).accessibilityLabel("Dismiss")
            }
            Text(card.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Text(card.kind == .trivia ? SparkPrompts.triviaLabel : "By Apple Intelligence on this Mac. Only you see this until you send it.")
                .font(.system(size: 9)).foregroundStyle(card.kind == .trivia ? Theme.accent : Theme.secondaryText)
            HStack {
                Button(card.kind == .spark ? "Ask \(partnerName)" : "Share", action: send).disabled(!canSend)
                Button(card.kind == .spark ? "Another" : "Try again", action: again)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .contain)
    }
}

/// "Nyika is typing" with three bouncing dots.
struct TypingDots: View {
    let name: String
    @State private var phase = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(0..<3) { i in
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 5, height: 5)
                        .offset(y: reduceMotion ? 0 : -3 * sin(phase + Double(i) * 0.9))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            Text("\(name) is typing…").font(.system(size: 10)).foregroundStyle(Theme.secondaryText)
        }
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                phase += 0.35
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) is typing")
    }
}

/// A peek at a message that arrived while the chat is closed; a click opens the chat.
struct ChatPeek: View {
    let entry: ChatEntry
    let partnerName: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text("💬")
                VStack(alignment: .leading, spacing: 1) {
                    Text(partnerName).font(.caption.weight(.semibold))
                    Text(preview).font(.caption).lineLimit(2).foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: 260, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.12, green: 0.10, blue: 0.13).opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .help("Open the chat (T)")
        .accessibilityLabel("\(partnerName): \(preview). Open the chat")
    }

    private var preview: String {
        if entry.message.gif != nil { return "sent a GIF" }
        if let link = entry.message.link { return link }
        return entry.message.text ?? ""
    }
}

/// An animated GIF (NSImageView plays it; SwiftUI's Image would show the first frame only).
struct AnimatedGif: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.image = NSImage(data: data)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {}
}

/// GIFs coming in from a drop, the pasteboard or a file panel.
enum GifIntake {
    /// Reads a GIF file (refusing anything bigger than the limit before reading it).
    static func read(_ url: URL, chat: ChatSession) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= ChatLimits.gifMaxBytes else { chat.notice = "That GIF is too big to send (up to 2 MB)"; return }
        guard let data = try? Data(contentsOf: url) else { chat.notice = "Couldn't read that file"; return }
        chat.sendGif(data)
    }

    static func take(_ providers: [NSItemProvider], chat: ChatSession) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.gif.identifier) { data, _ in
                DispatchQueue.main.async {
                    if let data { chat.sendGif(data) } else { chat.notice = "Couldn't read that GIF" }
                }
            }
            return true
        }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    guard let url else { return }
                    if url.isFileURL { read(url, chat: chat) } else { chat.send(typed: url.absoluteString) }
                }
            }
            return true
        }
        return false
    }

    static func choose(chat: ChatSession) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a GIF to send (up to 2 MB)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        read(url, chat: chat)
    }

    static func paste(chat: ChatSession) {
        let pb = NSPasteboard.general
        if let data = pb.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)) { chat.sendGif(data); return }
        if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL], let url = urls.first {
            if url.isFileURL { read(url, chat: chat) } else { chat.send(typed: url.absoluteString) }
            return
        }
        if let string = pb.string(forType: .string), case .link = ChatInput.parse(string) { chat.send(typed: string); return }
        chat.notice = "There's no GIF to paste"
    }
}
