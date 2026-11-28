import AppKit
import Combine
import SameSofaCore
import SameSofaKit
import SwiftUI

// Two Macs that remember each other (1.4): the glue between PairingController
// and the app, the partner's presence on the first screen, the countdown, the
// question in a call, and the Settings section.

/// Connects the pairing to the app: when a call can start, how to open and
/// join a room, the server address, the camera and microphone choice.
final class PairingGlue {
    let controller: PairingController
    private weak var model: AppModel?
    /// The next party was started by the pairing: it starts with the last camera and microphone choice.
    private var startedByPairing = false
    private var cancellables: Set<AnyCancellable> = []
    private var partyWatch: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        controller = PairingController(store: Self.makeStore(), defaultName: Self.defaultName())
        if let seconds = Self.argument("--countdown").flatMap(Double.init) { controller.countdownSeconds = seconds }
    }

    /// The Keychain for a person; a folder (`--pair-store <folder>`) or memory for synthetic copies.
    private static func makeStore() -> PairingStore {
        if let folder = argument("--pair-store") { return FolderPairingStore(folder: URL(fileURLWithPath: folder)) }
        return LaunchOptions.shared.synthetic ? MemoryPairingStore() : KeychainPairingStore()
    }

    private static func defaultName() -> String {
        if LaunchOptions.shared.synthetic { return LaunchOptions.shared.label }
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? (Host.current().localizedName ?? "") : first
    }

    private static func argument(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    func start() {
        guard let model else { return }
        let c = controller
        c.isIdle = { [weak model] in
            guard let model else { return false }
            return model.screen == .welcome && model.party == nil && !model.inspecting
        }
        c.openRoom = { [weak self] in
            self?.startedByPairing = true
            self?.model?.startRoom()
        }
        c.joinRoom = { [weak self] code in
            self?.startedByPairing = true
            self?.model?.join(code: code)
        }
        c.abandonRoom = { [weak model] in
            guard let model, let party = model.party, party.role == .host, case .waitingForPartner = party.phase else { return }
            model.leaveParty()
        }
        model.$screen.removeDuplicates().sink { _ in DispatchQueue.main.async { c.idleChanged() } }.store(in: &cancellables)
        model.$inspecting.removeDuplicates().sink { _ in DispatchQueue.main.async { c.idleChanged() } }.store(in: &cancellables)
        model.$party.sink { [weak self] party in
            guard let self else { return }
            c.attach(party: party)
            self.partyWatch = nil
            if let party, self.startedByPairing {
                self.startedByPairing = false
                // No surprise camera: as the person last left it.
                party.cameraOn = c.lastCameraOn
                party.micOn = c.lastMicOn
            }
            if let party, party.role == .host {
                self.partyWatch = party.$phase.sink { phase in
                    if case .waitingForPartner(let code) = phase { DispatchQueue.main.async { c.roomOpened(code: code) } }
                }
            }
            DispatchQueue.main.async { c.idleChanged() }
        }.store(in: &cancellables)
        // The server address may be being typed: wait for it to settle.
        model.settings.$serverURL.debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { [weak model] _ in
            guard let model else { return }
            c.setServer(model.settings.isConfigured ? URL(string: model.settings.serverURL) : nil)
        }.store(in: &cancellables)
        c.setServer(model.settings.isConfigured ? URL(string: model.settings.serverURL) : nil)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in c.stop() }
    }
}

// MARK: First screen

/// "● Sam is online  [Call Sam]" under the wordmark, for a paired Mac.
struct PartnerPresenceView: View {
    @EnvironmentObject var pairing: PairingController

    var body: some View {
        if let partner = pairing.partner {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 10, height: 10)
                        .shadow(color: pairing.partnerOnline ? .green.opacity(0.7) : .clear, radius: 5)
                        .accessibilityHidden(true)
                    Text(statusText(partner.name)).font(.title3)
                    if pairing.canCall {
                        Button("Call \(partner.name)") { pairing.call() }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                            .foregroundStyle(.black)
                            .accessibilityHint("Starts a call; \(partner.name) sees a countdown and can cancel")
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .accessibilityElement(children: .combine)
                if let notice = pairing.notice {
                    Text(notice).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }

    private var dotColor: Color {
        guard pairing.partnerOnline else { return .white.opacity(0.25) }
        return pairing.partnerIdle ? .green : .orange
    }

    private func statusText(_ name: String) -> String {
        switch pairing.presence {
        case .off: return "\(name) · no server set"
        case .refused: return "The server didn't accept this Mac's pairing"
        case .connecting where !pairing.partnerOnline: return "Looking for \(name)…"
        case .connecting, .online:
            guard pairing.partnerOnline else { return "\(name) is offline" }
            return pairing.partnerIdle ? "\(name) is online" : "\(name) is online, busy"
        }
    }
}

/// The countdown before a call starts by itself, on both Macs, with Cancel.
struct AutoJoinCountdownView: View {
    @EnvironmentObject var pairing: PairingController

    var body: some View {
        if let countdown = pairing.countdown, let partner = pairing.partner {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let left = max(0, Int(ceil(countdown.deadline.timeIntervalSince(context.date))))
                VStack(spacing: 16) {
                    Image(systemName: "sofa.fill").font(.system(size: 30)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                    Text(title(partner.name, countdown))
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text(left > 0 ? "in \(left)…" : "Connecting…")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    HStack(spacing: 18) {
                        Label(pairing.lastCameraOn ? "Camera on" : "Camera off",
                              systemImage: pairing.lastCameraOn ? "video.fill" : "video.slash.fill")
                        Label(pairing.lastMicOn ? "Microphone on" : "Microphone off",
                              systemImage: pairing.lastMicOn ? "mic.fill" : "mic.slash.fill")
                    }
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    Button { pairing.cancel() } label: { Text("Cancel").frame(width: 120, height: 36) }
                        .buttonStyle(SoftButtonStyle())
                        .keyboardShortcut(.cancelAction)
                        .accessibilityHint("Nothing starts; \(partner.name) is told")
                }
                .padding(30)
                .frame(width: 420)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(white: 0.12)))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.cardBorder))
                .shadow(color: .black.opacity(0.5), radius: 30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.45).ignoresSafeArea())
            .transition(.opacity)
        }
    }

    private func title(_ name: String, _ countdown: PairingController.Countdown) -> String {
        countdown.manual ? "Starting a call with \(name)" : "\(name) is here too. Joining each other"
    }
}

// MARK: In a call

/// In a room with someone whose SameSofa can pair: "Remember each other", and the partner's question.
struct PairingPromptView: View {
    @EnvironmentObject var pairing: PairingController
    @State private var dismissed = false
    @State private var justPaired = false

    var body: some View {
        Group {
            if let offer = pairing.offerFromPartner {
                VStack(spacing: 12) {
                    Text("\(Pairing.cleanName(offer.name)) would like your Macs to remember each other")
                        .font(.headline)
                    Text("Then each of you sees when the other has SameSofa open, and you can start a call just by opening it. Nothing about you is kept on the server.")
                        .font(.callout).foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button { pairing.declinePairing() } label: { Text("Not now").frame(width: 110, height: 32) }
                            .buttonStyle(SoftButtonStyle())
                        Button { pairing.acceptPairing() } label: { Text("Remember").frame(width: 110, height: 32) }
                            .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
                    }
                }
                .padding(20)
                .frame(width: 440)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.13)))
                .shadow(color: .black.opacity(0.4), radius: 20)
            } else if pairing.offerSent {
                chip { ProgressView().controlSize(.small); Text("Waiting for your partner to say yes…") }
            } else if justPaired {
                chip { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green); Text("You remember each other now") }
            } else if pairing.canOfferPairing, !dismissed {
                HStack(spacing: 6) {
                    Button { pairing.offerPairing() } label: {
                        Label("Remember each other", systemImage: "heart.circle")
                            .padding(.horizontal, 14).padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    .help("Your partner is asked. Then you see when the other one has SameSofa open, and can start a call just by opening it.")
                    Button { dismissed = true } label: { Image(systemName: "xmark").font(.caption) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.trailing, 10)
                        .accessibilityLabel("Hide")
                }
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .overlay(Capsule().stroke(Theme.cardBorder))
            }
        }
        .onChange(of: pairing.partner) { old, new in
            guard new != nil, new != old else { return }
            justPaired = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { justPaired = false }
        }
        .animation(.easeInOut(duration: 0.25), value: pairing.offerFromPartner)
        .animation(.easeInOut(duration: 0.25), value: pairing.canOfferPairing)
    }

    private func chip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.55)))
    }
}

/// Everything pairing puts on top of the window.
struct PairingOverlay: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            if model.screen == .party {
                PairingPromptView()
                    .padding(.top, 64)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            AutoJoinCountdownView()
        }
        .environmentObject(model.pairing.controller)
    }
}

// MARK: Settings

struct PairingSettingsSection: View {
    @EnvironmentObject var pairing: PairingController
    @State private var confirmUnpair = false

    var body: some View {
        Section {
            if let partner = pairing.partner {
                LabeledContent("Remembered") {
                    HStack(spacing: 8) {
                        Circle().fill(pairing.partnerOnline ? Color.green : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                        Text(partner.name)
                    }
                }
                Toggle("Join automatically when \(partner.name) opens SameSofa", isOn: $pairing.autoJoin)
                Text("When you both have SameSofa open, a call starts after a five-second countdown that either of you can cancel. Your camera and microphone start as you last left them.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Your name on \(partner.name)'s Mac", text: $pairing.ownName)
                    .textFieldStyle(.roundedBorder)
                    .help("Takes effect the next time you pair")
                Button("Unpair…", role: .destructive) { confirmUnpair = true }
                    .confirmationDialog("Forget \(partner.name)?", isPresented: $confirmUnpair) {
                        Button("Unpair", role: .destructive) { pairing.unpair() }
                    } message: {
                        Text("Both Macs forget each other. To pair again, start a room together and choose Remember each other.")
                    }
            } else {
                TextField("Your name", text: $pairing.ownName)
                    .textFieldStyle(.roundedBorder)
                    .help("What your partner's Mac calls you once you remember each other")
                Text("In a call, choose Remember each other: from then on each of you sees when the other has SameSofa open, and a call can start just by opening it. The server only ever sees two random keys and a hash of them; your names stay on your Macs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text("Partner") }
    }
}
