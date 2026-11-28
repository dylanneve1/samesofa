import AppKit
import SameSofaCore
import SameSofaKit
import SameSofaVideo
import SwiftUI

/// The camera effects panel (the wand button, E): your picture as your
/// partner sees it, a background, a look, and the system's own effects.
struct EffectsPanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var party: Party
    @State private var system = SystemCameraEffects.State()
    @State private var stats = VideoEffectsEngine.Stats()

    private var effects: Binding<VideoEffectsSettings> { $settings.videoEffects }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Your camera").font(.headline)
                Spacer()
                Text("Only what you send changes").font(.caption).foregroundStyle(.secondary)
            }
            preview
            section("Background")
            backgrounds
            if settings.videoEffects.background == .blur {
                HStack(spacing: 10) {
                    Image(systemName: "drop").foregroundStyle(.secondary).accessibilityHidden(true)
                    Slider(value: effects.blurStrength, in: 0...1).tint(Theme.accent).controlSize(.small)
                        .accessibilityLabel("Blur strength")
                        .accessibilityValue("\(Int(settings.videoEffects.blurStrength * 100)) percent")
                    Image(systemName: "drop.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            if settings.videoEffects.background == .custom {
                Button { model.chooseCustomBackground() } label: {
                    Label(settings.videoEffects.customImagePath == nil ? "Choose a picture…" : "Choose another picture…", systemImage: "photo")
                }
                .controlSize(.small)
            }
            section("Look")
            Picker("Look", selection: effects.look) {
                ForEach(VideoEffectsSettings.Look.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Divider().overlay(Color.white.opacity(0.12))
            systemRow
            if stats.active {
                Text(String(format: "%.1f ms per frame on this Mac", stats.averageMs) + (stats.level > 0 ? " · \(stats.levelName) to keep up" : ""))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 360)
        .task {
            // The panel shows live state: what macOS applies and what the effects cost.
            while !Task.isCancelled {
                system = SystemCameraEffects.state(device: party.cameraDevice)
                let enabled = SystemCameraEffects.state()
                system.reactions = enabled.reactions
                system.reactionGestures = enabled.reactionGestures
                if party.cameraDevice == nil { system = enabled }
                stats = model.effects.stats
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).tracking(0.6)
    }

    @ViewBuilder private var preview: some View {
        ZStack {
            if party.cameraOn, party.localVideoTrack != nil {
                RTCVideoSurface(track: party.localVideoTrack, cornerRadius: 12, mirrored: true)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.13))
                    .overlay(Label("Your camera is off", systemImage: "video.slash").foregroundStyle(.secondary))
            }
        }
        .frame(width: 324, height: 243)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.12)))
        .accessibilityLabel("Your camera, as your partner sees it")
    }

    private var backgrounds: some View {
        let columns = Array(repeating: GridItem(.fixed(72), spacing: 12), count: 4)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            tile("None", selected: settings.videoEffects.background == .none) {
                Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(.white.opacity(0.7))
            } action: { settings.videoEffects.background = .none }
            tile("Blur", selected: settings.videoEffects.background == .blur) {
                Image(systemName: "person.and.background.dotted").font(.system(size: 20)).foregroundStyle(.white.opacity(0.85))
            } action: { settings.videoEffects.background = .blur }
            ForEach(BackgroundPreset.all) { preset in
                tile(preset.name, selected: settings.videoEffects.background == .preset && settings.videoEffects.presetID == preset.id) {
                    if let image = EffectThumbnails.preset(preset.id) { Image(nsImage: image).resizable() }
                } action: {
                    settings.videoEffects.presetID = preset.id
                    settings.videoEffects.background = .preset
                }
            }
            tile("Your own", selected: settings.videoEffects.background == .custom) {
                if let path = settings.videoEffects.customImagePath, let image = EffectThumbnails.custom(path) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo.badge.plus").font(.system(size: 20)).foregroundStyle(.white.opacity(0.7))
                }
            } action: {
                if settings.videoEffects.customImagePath == nil { model.chooseCustomBackground() } else { settings.videoEffects.background = .custom }
            }
        }
    }

    private func tile<Content: View>(_ name: String, selected: Bool, @ViewBuilder content: () -> Content, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(white: 0.16))
                    content()
                }
                .frame(width: 72, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selected ? Theme.accent : .white.opacity(0.12), lineWidth: selected ? 2 : 1))
                Text(name).font(.caption2).foregroundStyle(selected ? .white : .secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Background: \(name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var systemRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("macOS video effects").font(.callout.weight(.medium))
                    Text(system.summary.isEmpty ? "None on (Portrait, Studio Light, Background…)" : "On: \(system.summary)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Video Effects…") { SystemCameraEffects.showPanel() }
                    .controlSize(.small)
                    .help("The system's own effects (also in Control Center). They work on the Neural Engine and apply to SameSofa's camera too.")
            }
            if system.changesBackground, settings.videoEffects.needsSegmentation {
                Label("macOS already changes your background. Using both does the work twice; pick one.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Small pictures for the background tiles, made once.
enum EffectThumbnails {
    private static var cache: [String: NSImage] = [:]

    static func preset(_ id: String) -> NSImage? {
        if let image = cache[id] { return image }
        guard let cg = BackgroundPreset.named(id).image(width: 144, height: 108) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: 72, height: 54))
        cache[id] = image
        return image
    }

    static func custom(_ path: String) -> NSImage? {
        if let image = cache[path] { return image }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        cache[path] = image
        return image
    }
}

// MARK: Reactions

/// The heart button (R): a few emoji that float up on both screens, and the
/// system's camera reactions (drawn into your video by macOS) when this camera can do them.
struct ReactionsPanel: View {
    @ObservedObject var party: Party
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Party.reactionEmoji, id: \.self) { emoji in
                    Button { party.sendReaction(emoji) } label: {
                        Text(emoji).font(.system(size: 28)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(CircleButtonStyle())
                    .help(emoji == "❤️" ? "Send a heart (H)" : "Send \(emoji)")
                    .accessibilityLabel("Send \(emoji)")
                }
            }
            if let device = party.cameraDevice, device.canPerformReactionEffects {
                Divider().overlay(Color.white.opacity(0.12))
                Text("IN YOUR VIDEO").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).tracking(0.6)
                HStack(spacing: 6) {
                    ForEach(CameraReaction.allCases.filter { device.availableReactionTypes.contains($0.systemType) }) { reaction in
                        Button {
                            party.performCameraReaction(reaction)
                            done()
                        } label: {
                            Image(systemName: reaction.symbol).font(.system(size: 17)).frame(width: 38, height: 38)
                        }
                        .buttonStyle(CircleButtonStyle())
                        .help("\(reaction.name), drawn into your video by macOS")
                        .accessibilityLabel(reaction.name)
                    }
                }
                Text("macOS can also start these from hand gestures (Video Effects ▸ Reactions).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }
}

/// Reactions floating up over everything, on both screens. Not in the way:
/// no clicks land on them, they are small and gone in three seconds. With
/// Reduce Motion they fade in and out where they are.
struct ReactionsOverlay: View {
    @ObservedObject var party: Party

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(party.reactions) { reaction in
                    FloatingReaction(reaction: reaction, container: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FloatingReaction: View {
    let reaction: Party.Reaction
    let container: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var risen = false
    @State private var gone = false

    /// A stable small sideways drift per reaction.
    private var drift: CGFloat { CGFloat(abs(reaction.id.hashValue % 90)) - 45 }

    var body: some View {
        // Yours rise on the right, your partner's on the left.
        let x = container.width * (reaction.fromPartner ? 0.3 : 0.7) + drift
        let startY = container.height - 150
        Text(reaction.emoji)
            .font(.system(size: reduceMotion ? 64 : 52))
            .shadow(color: .black.opacity(0.35), radius: 6)
            .scaleEffect(risen || reduceMotion ? 1 : 0.4)
            .opacity(gone ? 0 : 1)
            .position(x: x + (risen && !reduceMotion ? drift * 0.6 : 0),
                      y: reduceMotion ? container.height * 0.45 : (risen ? startY - min(340, container.height * 0.5) : startY))
            .onAppear {
                withAnimation(reduceMotion ? .easeIn(duration: 0.2) : .easeOut(duration: Party.reactionLifetime - 0.2)) { risen = true }
                withAnimation(.easeIn(duration: 0.7).delay(Party.reactionLifetime - 1)) { gone = true }
            }
    }
}

/// The wand (camera effects) and heart (reactions) buttons, with their panels.
struct CallExtrasButtons: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var party: Party
    var size: CGFloat = 38
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Button { model.effectsPanelShown.toggle() } label: {
            Image(systemName: settings.videoEffects.isActive ? "wand.and.stars.inverse" : "wand.and.stars")
                .font(.system(size: size * 0.42)).frame(width: size, height: size)
        }
        .buttonStyle(CircleButtonStyle())
        .help("Camera effects: background and look (E)")
        .accessibilityLabel("Camera effects")
        .popover(isPresented: $model.effectsPanelShown, arrowEdge: .top) {
            EffectsPanel(party: party).environmentObject(model).environmentObject(settings)
        }
        Button { model.reactionsPanelShown.toggle() } label: {
            Image(systemName: "heart").font(.system(size: size * 0.42)).frame(width: size, height: size)
        }
        .buttonStyle(CircleButtonStyle())
        .help("Reactions (R; H sends a heart)")
        .accessibilityLabel("Reactions")
        .disabled(party.phase != .together)
        .popover(isPresented: $model.reactionsPanelShown, arrowEdge: .top) {
            ReactionsPanel(party: party) { model.reactionsPanelShown = false }
        }
    }
}
