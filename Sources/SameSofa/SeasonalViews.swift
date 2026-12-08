import AppKit
import CoreAudio
import Observation
import QuartzCore
import SameSofaCore
import SameSofaKit
import SwiftUI

/// The seasonal theme (1.7): this person's setting and whether it is on today.
///
/// Observable, so every view that reads `Theme.accent` or `Theme.festive`
/// follows a change of setting (or of date, at midnight) by itself. Kept on
/// this Mac only: nothing about it is ever sent to the partner.
@Observable final class Seasonal {
    static let shared = Seasonal()
    static let defaultsKey = "seasonalTheme"
    static let soundsKey = "festiveSounds"
    static let welcomeKey = "festiveWelcomeDay"

    var setting: SeasonalThemeSetting {
        didSet {
            if persists { UserDefaults.standard.set(setting.rawValue, forKey: Self.defaultsKey) }
            refresh()
        }
    }
    /// Settings ▸ Appearance ▸ Festive sounds (1.7.1). On unless turned off.
    var soundsOn: Bool {
        didSet { if persists { UserDefaults.standard.set(soundsOn, forKey: Self.soundsKey) } }
    }
    /// The winter look is on now.
    private(set) var isOn = false
    /// The first screen's line for today.
    private(set) var greeting = ""
    /// "12 sleeps till Christmas" from 1 to 24 December, else nil.
    private(set) var countdown: String?
    /// It is 25 December here.
    private(set) var isChristmasDay = false

    /// Scripted runs (`--seasonal`) never change the person's own setting.
    @ObservationIgnored private let persists: Bool
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        if let forced = LaunchOptions.shared.seasonal {
            setting = forced
            soundsOn = LaunchOptions.shared.festiveSounds ?? true
            persists = false
        } else {
            setting = SeasonalThemeSetting(stored: UserDefaults.standard.string(forKey: Self.defaultsKey))
            soundsOn = UserDefaults.standard.object(forKey: Self.soundsKey) as? Bool ?? true
            persists = true
        }
        refresh()
        // Midnight (1 December, 7 January), or the clock or time zone changed.
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    /// Today (scripted screenshots may set another day; never in a release build).
    static var now: Date {
        #if DEBUG
        if let day = LaunchOptions.shared.today { return day }
        #endif
        return Date()
    }

    func refresh() {
        let now = Self.now
        let on = SeasonalTheme.isActive(setting, on: now)
        if on != isOn {
            isOn = on
            FestiveDockIcon.update(festive: on)
        }
        let line = SeasonalTheme.greeting(for: now)
        if line != greeting { greeting = line }
        let left = SeasonalTheme.countdown(for: now)
        if left != countdown { countdown = left }
        let christmas = SeasonalTheme.isChristmasDay(now)
        if christmas != isChristmasDay { isChristmasDay = christmas }
    }
}

extension Theme {
    /// The usual accent: warm lamp-light orange.
    static let lampAccent = Color(red: 1.0, green: 0.62, blue: 0.42)
    /// The winter accent: warm candle gold. Lighter than the orange, so text in
    /// it (and dark text on it) has more contrast, not less.
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.45)
    /// A deep evergreen glow at the bottom of the screens without a film.
    static let evergreen = Color(red: 0.01, green: 0.06, blue: 0.04)
    /// Decoration only (fairy lights, the tree), never text.
    static let cranberry = Color(red: 0.92, green: 0.26, blue: 0.27)
    static let pine = Color(red: 0.32, green: 0.78, blue: 0.48)
    static let candle = Color(red: 1.0, green: 0.93, blue: 0.80)
    static let frost = Color(red: 0.55, green: 0.75, blue: 1.0)

    /// The seasonal theme is on.
    static var festive: Bool { Seasonal.shared.isOn }
}

// MARK: Background

/// Which screen the winter scene is behind: it decides what is drawn, and where.
enum WinterSceneKind {
    /// The first screen and the join screen: content about 750 points wide in the middle.
    case lobby
    /// One of you waiting for the other: the cosiest one.
    case waiting
    /// The two of you without a film: the picture fills the middle, so only snow, drifts and a glow.
    case call
    /// About: no snow, no scene.
    case plain
}

/// The background of the screens without a film: the usual near-black, and in
/// winter a night scene. Nothing in it takes clicks.
struct SeasonalBackdrop: View {
    var kind: WinterSceneKind = .lobby

    var body: some View {
        ZStack {
            Theme.background
            if Theme.festive {
                if kind == .plain {
                    RadialGradient(colors: [Theme.evergreen, Theme.background], center: UnitPoint(x: 0.5, y: 1.15),
                                   startRadius: 0, endRadius: 760)
                } else {
                    WinterScene(kind: kind)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A winter night: a deep blue sky with a few stars, a warm glow low on the
/// left as if from a fire, snow falling at two depths, soft drifts along the
/// bottom and (with room for it) a little tree with lights on the right. All of
/// it drawn once, except the snow and the lights, which Core Animation moves
/// outside the app; both stop while the window can't be seen.
struct WinterScene: View {
    let kind: WinterSceneKind
    private var seasonal: Seasonal { Seasonal.shared }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let tree = TreePlacement(kind: kind, in: size, christmas: seasonal.isChristmasDay)
            ZStack(alignment: .topLeading) {
                Sky(kind: kind)
                Stars().frame(width: size.width, height: size.height * 0.5)
                Snowfall()
                Drifts(layer: .back, kind: kind)
                if let tree {
                    TreeView(placement: tree)
                }
                if kind == .waiting, let lantern = LanternPlacement.frame(in: size) {
                    LanternView().frame(width: lantern.width, height: lantern.height)
                        .offset(x: lantern.minX, y: lantern.minY)
                }
                Drifts(layer: .front, kind: kind)
                if kind == .waiting {
                    // Lights along the top here too, clear of the Leave button.
                    FairyLights(leading: 150)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
    }
}

/// The night sky and the warm glow.
private struct Sky: View {
    let kind: WinterSceneKind

    var body: some View {
        ZStack {
            // No lighter than the usual background anywhere text sits (it only turns bluer).
            LinearGradient(colors: [Color(red: 0.035, green: 0.05, blue: 0.11), Color(red: 0.045, green: 0.05, blue: 0.08),
                                    Theme.background], startPoint: .top, endPoint: .bottom)
            // A fire's glow, low on the left; warmer and bigger on the waiting screen.
            RadialGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.22).opacity(kind == .waiting ? 0.30 : 0.20),
                                    Color(red: 1.0, green: 0.45, blue: 0.15).opacity(0.06), .clear],
                           center: UnitPoint(x: -0.02, y: 1.04), startRadius: 0, endRadius: kind == .waiting ? 520 : 440)
            // And a breath of evergreen from below, as before.
            RadialGradient(colors: [Theme.evergreen.opacity(0.9), .clear], center: UnitPoint(x: 0.6, y: 1.2),
                           startRadius: 0, endRadius: 700)
        }
    }
}

/// Small stars in the upper half: most still, a few twinkling slowly.
private struct Stars: View {
    var body: some View {
        ZStack {
            Canvas { ctx, size in
                var rng = SeededRandom(seed: 41)
                let count = Int(size.width * size.height / 9000)
                for _ in 0..<count {
                    let p = CGPoint(x: rng.next() * size.width, y: rng.next() * size.height)
                    let r = 0.4 + rng.next() * 0.7
                    // Thinner towards the horizon.
                    let a = (0.12 + rng.next() * 0.3) * (1 - Double(p.y / size.height) * 0.7)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(a)))
                }
            }
            TwinkleLights { size in
                var rng = SeededRandom(seed: 77)
                let n = max(4, Int(size.width / 110))
                return TwinkleLayout(bulbs: (0..<n).map { _ in
                    TwinkleBulb(at: CGPoint(x: rng.next() * size.width, y: 20 + rng.next() * (size.height - 40)),
                                colour: .star, size: 0.5 + rng.next() * 0.5)
                })
            }
        }
    }
}

// MARK: Drifts

private struct Drifts: View {
    enum Layer { case back, front }
    let layer: Layer
    let kind: WinterSceneKind

    var body: some View {
        Canvas { ctx, size in
            let scale = min(1.0, max(0.7, size.height / 720))
            let top = { (x: CGFloat) in DriftProfile.height(x: x, width: size.width, layer: layer == .back ? 0 : 1, scale: scale) }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            let step: CGFloat = 6
            var x: CGFloat = 0
            while x <= size.width + step {
                path.addLine(to: CGPoint(x: x, y: size.height - top(x)))
                x += step
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            let peak = layer == .back ? 64 * scale : 44 * scale
            let y0 = size.height - peak
            if layer == .back {
                // Further away: darker, bluer.
                ctx.fill(path, with: .linearGradient(Gradient(colors: [Color(red: 0.26, green: 0.31, blue: 0.42), Color(red: 0.10, green: 0.12, blue: 0.17)]),
                                                     startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: size.height)))
            } else {
                ctx.fill(path, with: .linearGradient(Gradient(colors: [Color(red: 0.62, green: 0.69, blue: 0.82), Color(red: 0.27, green: 0.31, blue: 0.41)]),
                                                     startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: size.height)))
                // The fire's light on the snow at the left.
                ctx.drawLayer { warm in
                    warm.clip(to: path)
                    let r = kind == .waiting ? 420.0 : 340.0
                    warm.fill(Path(ellipseIn: CGRect(x: -r, y: size.height - r * 0.55, width: r * 2, height: r * 1.1)),
                              with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.62, blue: 0.3).opacity(0.42), .clear]),
                                                    center: CGPoint(x: 0, y: size.height), startRadius: 0, endRadius: r))
                }
                // A soft highlight along the crest.
                var crest = Path()
                x = 0
                crest.move(to: CGPoint(x: 0, y: size.height - top(0)))
                while x <= size.width + step {
                    crest.addLine(to: CGPoint(x: x, y: size.height - top(x)))
                    x += step
                }
                ctx.stroke(crest, with: .color(.white.opacity(0.28)), lineWidth: 1.2)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The height of the snow at x, in points: low in the middle (under the text), higher towards the sides.
enum DriftProfile {
    static func height(x: CGFloat, width: CGFloat, layer: Int, scale: CGFloat) -> CGFloat {
        let u = Double(x / max(1, width))
        let edge = pow(abs(u - 0.5) * 2, 1.6)
        let lumps: Double
        if layer == 0 {
            lumps = 0.55 + 0.25 * sin(u * 17.3 + 0.8) + 0.2 * sin(u * 6.1 + 2.2)
            return CGFloat(14 + 46 * (0.3 + 0.7 * edge) * lumps) * scale
        }
        lumps = 0.6 + 0.22 * sin(u * 23.7 + 2.0) + 0.18 * sin(u * 9.3 + 0.4)
        return CGFloat(8 + 34 * (0.25 + 0.75 * edge) * lumps) * scale
    }
}

// MARK: Lantern

/// A lantern standing in the snow on the left of the waiting screen, its candle
/// flickering slowly: where the warm glow comes from.
enum LanternPlacement {
    /// Left of the waiting card, standing in the front drift; nil when there is no room.
    static func frame(in size: CGSize) -> CGRect? {
        let margin = (size.width - 660) / 2
        guard margin > 110 else { return nil }
        let scale = min(1.0, max(0.7, size.height / 720))
        let h = 78 * scale, w = h * 0.56
        let cx = min(margin / 2, 150)
        let ground = size.height - DriftProfile.height(x: cx, width: size.width, layer: 1, scale: scale) * 0.7
        return CGRect(x: cx - w / 2, y: ground - h, width: w, height: h)
    }
}

struct LanternView: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let w = size.width, h = size.height
                let frameColour = Color(red: 0.10, green: 0.09, blue: 0.09)
                // Handle.
                var ring = Path()
                ring.addArc(center: CGPoint(x: w / 2, y: h * 0.1), radius: w * 0.16, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                ctx.stroke(ring, with: .color(frameColour), lineWidth: 2.2)
                // Roof.
                var roof = Path()
                roof.move(to: CGPoint(x: w * 0.5, y: h * 0.08))
                roof.addLine(to: CGPoint(x: w * 0.92, y: h * 0.26))
                roof.addLine(to: CGPoint(x: w * 0.08, y: h * 0.26))
                roof.closeSubpath()
                ctx.fill(roof, with: .color(frameColour))
                // Snow on the roof.
                ctx.fill(Path(roundedRect: CGRect(x: w * 0.1, y: h * 0.2, width: w * 0.8, height: h * 0.05), cornerRadius: 3), with: .color(Color(red: 0.88, green: 0.92, blue: 1.0)))
                // Glass, glowing.
                let glass = CGRect(x: w * 0.16, y: h * 0.28, width: w * 0.68, height: h * 0.55)
                ctx.fill(Path(roundedRect: glass, cornerRadius: 3),
                         with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.86, blue: 0.55), Color(red: 1, green: 0.55, blue: 0.2).opacity(0.85), Color(red: 0.45, green: 0.18, blue: 0.06)]),
                                               center: CGPoint(x: glass.midX, y: glass.midY + glass.height * 0.15), startRadius: 0, endRadius: glass.height * 0.7))
                // Candle.
                ctx.fill(Path(roundedRect: CGRect(x: w * 0.42, y: glass.maxY - glass.height * 0.38, width: w * 0.16, height: glass.height * 0.38), cornerRadius: 1.5),
                         with: .color(Color(red: 1, green: 0.95, blue: 0.86)))
                // Frame bars.
                ctx.stroke(Path(roundedRect: glass, cornerRadius: 3), with: .color(frameColour), lineWidth: 2.4)
                ctx.fill(Path(CGRect(x: glass.midX - 1, y: glass.minY, width: 2, height: glass.height)), with: .color(frameColour.opacity(0.7)))
                // Base.
                ctx.fill(Path(roundedRect: CGRect(x: w * 0.1, y: h * 0.83, width: w * 0.8, height: h * 0.1), cornerRadius: 2), with: .color(frameColour))
            }
            // The flame: one light drifting slowly in brightness.
            TwinkleLights { size in
                TwinkleLayout(bulbs: [TwinkleBulb(at: CGPoint(x: size.width / 2, y: size.height * 0.52), colour: .gold, size: 1.6, shape: .dot)])
            }
        }
        .background {
            // Its light on the snow and the air around it.
            Circle().fill(RadialGradient(colors: [Color(red: 1, green: 0.62, blue: 0.3).opacity(0.28), .clear], center: .center, startRadius: 0, endRadius: 120))
                .frame(width: 240, height: 240)
                .offset(y: 10)
        }
        .allowsHitTesting(false)
    }
}

// MARK: Tree

/// Where the tree stands, or nil when the window is too narrow for it beside the content.
struct TreePlacement: Equatable {
    var frame: CGRect
    /// Presents under it (the waiting screen, and Christmas Day).
    var presents: Bool
    var christmas: Bool

    init?(kind: WinterSceneKind, in size: CGSize, christmas: Bool) {
        let content: CGFloat
        switch kind {
        case .lobby: content = 760
        case .waiting: content = 660
        case .call, .plain: return nil
        }
        let margin = (size.width - content) / 2
        var height = min(270, size.height * 0.4)
        var width = height * 0.66
        if margin < width + 36 {
            width = margin - 36
            height = width / 0.66
        }
        guard height >= 150 else { return nil }
        let scale = min(1.0, max(0.7, size.height / 720))
        let cx = size.width - min(margin / 2 + 4, width / 2 + 70)
        let ground = size.height - DriftProfile.height(x: cx, width: size.width, layer: 0, scale: scale) * 0.55
        frame = CGRect(x: cx - width / 2, y: ground - height, width: width, height: height)
        presents = kind == .waiting || christmas
        self.christmas = christmas
    }
}

/// The tree's shape and its lights, in its own frame (top-left origin).
enum TreeGeometry {
    /// Four tiers from the top; each a soft triangle with a scalloped hem.
    static func tiers(in s: CGSize) -> [Path] {
        let trunkTop = s.height * 0.9
        let tops: [CGFloat] = [0.06, 0.24, 0.43, 0.62].map { $0 * s.height }
        let hems: [CGFloat] = [0.34, 0.55, 0.75, trunkTop / s.height].map { $0 * s.height }
        let halfWidths: [CGFloat] = [0.24, 0.34, 0.43, 0.5].map { $0 * s.width }
        return (0..<4).map { i in
            var p = Path()
            let cx = s.width / 2, top = tops[i], hem = hems[i], hw = halfWidths[i]
            p.move(to: CGPoint(x: cx, y: top))
            p.addQuadCurve(to: CGPoint(x: cx + hw, y: hem), control: CGPoint(x: cx + hw * 0.45, y: top + (hem - top) * 0.55))
            // Scalloped hem, right to left.
            let scallops = 3 + i
            for k in 0..<scallops {
                let x0 = cx + hw - 2 * hw * CGFloat(k) / CGFloat(scallops)
                let x1 = cx + hw - 2 * hw * CGFloat(k + 1) / CGFloat(scallops)
                p.addQuadCurve(to: CGPoint(x: x1, y: hem - (k == scallops - 1 ? 0 : 2)),
                               control: CGPoint(x: (x0 + x1) / 2, y: hem + hw * 0.12))
            }
            p.addQuadCurve(to: CGPoint(x: cx, y: top), control: CGPoint(x: cx - hw * 0.45, y: top + (hem - top) * 0.55))
            return p
        }
    }

    /// Snow resting on each tier's upper slopes: a thin crescent near the hem.
    static func snow(in s: CGSize) -> [Path] {
        let hems: [CGFloat] = [0.34, 0.55, 0.75, 0.9].map { $0 * s.height }
        let halfWidths: [CGFloat] = [0.24, 0.34, 0.43, 0.5].map { $0 * s.width }
        return (0..<4).map { i in
            let cx = s.width / 2, hem = hems[i], hw = halfWidths[i]
            var p = Path()
            p.move(to: CGPoint(x: cx - hw * 0.92, y: hem - 2))
            p.addQuadCurve(to: CGPoint(x: cx + hw * 0.92, y: hem - 2), control: CGPoint(x: cx, y: hem - hw * 0.28))
            p.addQuadCurve(to: CGPoint(x: cx - hw * 0.92, y: hem - 2), control: CGPoint(x: cx, y: hem - hw * 0.16))
            p.closeSubpath()
            return p
        }
    }

    /// The lights: strings draped diagonally across the tiers.
    static func bulbs(in s: CGSize) -> [TwinkleBulb] {
        var out: [TwinkleBulb] = []
        let colours: [TwinkleBulb.Colour] = [.cranberry, .gold, .frost, .candle, .pine]
        var n = 0
        // Five drapes, each a gentle curve from the left edge down to the right edge.
        for (i, (y0, y1)) in [(0.2, 0.3), (0.36, 0.48), (0.52, 0.64), (0.68, 0.8), (0.8, 0.88)].enumerated() {
            let ya = CGFloat(y0) * s.height, yb = CGFloat(y1) * s.height
            // The tree's half-width at a given height (roughly the cone).
            func half(_ y: CGFloat) -> CGFloat { max(6, (y / s.height - 0.04) * s.width * 0.56) }
            let count = 3 + i
            for k in 0..<count {
                let t = (CGFloat(k) + 0.5) / CGFloat(count)
                let y = ya + (yb - ya) * t + sin(t * .pi) * s.height * 0.025
                let x = s.width / 2 - half(y) * 0.82 + 2 * half(y) * 0.82 * t
                out.append(TwinkleBulb(at: CGPoint(x: x, y: y), colour: colours[n % colours.count], size: 0.55, shape: .dot))
                n += 1
            }
        }
        return out
    }
}

private struct TreeView: View {
    let placement: TreePlacement

    var body: some View {
        let s = placement.frame.size
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                // Trunk.
                ctx.fill(Path(roundedRect: CGRect(x: size.width / 2 - size.width * 0.06, y: size.height * 0.86, width: size.width * 0.12,
                                                  height: size.height * 0.12), cornerRadius: 2),
                         with: .color(Color(red: 0.20, green: 0.12, blue: 0.08)))
                let tiers = TreeGeometry.tiers(in: size)
                for (i, tier) in tiers.enumerated() {
                    ctx.fill(tier, with: .linearGradient(Gradient(colors: [Color(red: 0.10, green: 0.33, blue: 0.22), Color(red: 0.04, green: 0.17, blue: 0.11)]),
                                                         startPoint: CGPoint(x: size.width * 0.3, y: 0), endPoint: CGPoint(x: size.width * 0.75, y: size.height * (0.3 + 0.2 * CGFloat(i)))))
                    ctx.stroke(tier, with: .color(.black.opacity(0.25)), lineWidth: 0.8)
                }
                for snow in TreeGeometry.snow(in: size) {
                    ctx.fill(snow, with: .color(Color(red: 0.86, green: 0.91, blue: 1.0).opacity(0.85)))
                }
                // The light strings' wire, faint.
                var wire = Path()
                let bulbs = TreeGeometry.bulbs(in: size)
                for (i, b) in bulbs.enumerated() {
                    if i == 0 || bulbs[i - 1].at.y > b.at.y + size.height * 0.08 || b.at.x < bulbs[i - 1].at.x { wire.move(to: b.at) } else { wire.addLine(to: b.at) }
                }
                ctx.stroke(wire, with: .color(Color(red: 0.05, green: 0.12, blue: 0.08).opacity(0.8)), lineWidth: 0.8)
                if placement.presents { Self.presents(in: &ctx, size: size) }
            }
            TwinkleLights { size in TwinkleLayout(bulbs: TreeGeometry.bulbs(in: size)) }
        }
        .frame(width: s.width, height: s.height)
        // Glow of the lights on the snow around it (outside its frame, so it takes no room).
        .background(alignment: .bottom) {
            Ellipse().fill(RadialGradient(colors: [Theme.gold.opacity(0.14), .clear], center: .center, startRadius: 0, endRadius: s.width * 0.95))
                .frame(width: s.width * 1.9, height: s.height * 0.42)
                .offset(y: s.height * 0.12)
        }
        // The star on top.
        .overlay(alignment: .top) {
            TreeStar(bright: placement.christmas)
                .frame(width: s.width * 0.42, height: s.width * 0.42)
                .offset(y: -s.width * 0.19)
        }
        .offset(x: placement.frame.minX, y: placement.frame.minY)
    }

    /// Three small wrapped presents at the foot of the tree.
    static func presents(in ctx: inout GraphicsContext, size: CGSize) {
        let base = size.height * 0.985
        let boxes: [(x: CGFloat, w: CGFloat, h: CGFloat, paper: Color, ribbon: Color)] = [
            (0.12, 0.26, 0.15, Theme.cranberry.opacity(0.9), Theme.gold),
            (0.62, 0.22, 0.12, Color(red: 0.85, green: 0.68, blue: 0.32), Theme.cranberry),
            (0.4, 0.18, 0.09, Color(red: 0.2, green: 0.5, blue: 0.4), Theme.candle),
        ]
        for b in boxes {
            let r = CGRect(x: size.width * b.x, y: base - size.height * b.h, width: size.width * b.w, height: size.height * b.h)
            ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(b.paper))
            ctx.fill(Path(CGRect(x: r.midX - 1.5, y: r.minY, width: 3, height: r.height)), with: .color(b.ribbon))
            ctx.fill(Path(CGRect(x: r.minX, y: r.minY + r.height * 0.38, width: r.width, height: 2.5)), with: .color(b.ribbon.opacity(0.9)))
            // A little bow.
            ctx.fill(Path(ellipseIn: CGRect(x: r.midX - 7, y: r.minY - 4, width: 7, height: 5)), with: .color(b.ribbon))
            ctx.fill(Path(ellipseIn: CGRect(x: r.midX, y: r.minY - 4, width: 7, height: 5)), with: .color(b.ribbon))
            // Snow on its lid.
            ctx.fill(Path(roundedRect: CGRect(x: r.minX + 1, y: r.minY - 1, width: r.width - 2, height: 2.5), cornerRadius: 1.2),
                     with: .color(.white.opacity(0.75)))
        }
    }
}

/// A five-pointed star with a warm glow (brighter, with rays, on Christmas Day).
struct TreeStar: View {
    var bright = false

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            // Small enough that its glow fits inside the view (else the blur shows a square edge).
            let r = min(size.width, size.height) * (bright ? 0.17 : 0.2)
            ctx.drawLayer { glow in
                glow.addFilter(.blur(radius: r * 0.8))
                glow.fill(Path(ellipseIn: CGRect(x: c.x - r * 1.4, y: c.y - r * 1.4, width: r * 2.8, height: r * 2.8)),
                          with: .color(Theme.gold.opacity(bright ? 0.9 : 0.55)))
            }
            if bright {
                for k in 0..<8 {
                    let a = Double(k) * .pi / 4
                    var ray = Path()
                    ray.move(to: c)
                    ray.addLine(to: CGPoint(x: c.x + cos(a) * r * (k % 2 == 0 ? 2.6 : 1.8), y: c.y + sin(a) * r * (k % 2 == 0 ? 2.6 : 1.8)))
                    ctx.stroke(ray, with: .color(Theme.candle.opacity(0.5)), lineWidth: 1)
                }
            }
            ctx.fill(StarShape.path(center: c, outer: r, inner: r * 0.45), with: .color(Theme.gold))
            ctx.fill(StarShape.path(center: CGPoint(x: c.x - r * 0.08, y: c.y - r * 0.1), outer: r * 0.5, inner: r * 0.22),
                     with: .color(Theme.candle.opacity(0.8)))
        }
        .allowsHitTesting(false)
    }
}

enum StarShape {
    static func path(center c: CGPoint, outer: CGFloat, inner: CGFloat, points: Int = 5) -> Path {
        var p = Path()
        for k in 0..<(points * 2) {
            let a = -Double.pi / 2 + Double(k) * .pi / Double(points)
            let r = k % 2 == 0 ? outer : inner
            let pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

// MARK: Snow

/// Gentle snowfall behind everything. Never on a screen with the film.
///
/// Core Animation's particle emitter draws and moves the flakes outside the app
/// (in the window server), so it costs the app next to nothing; it is paused
/// while the window can't be seen. With Reduce Motion: still flakes, drawn once.
struct Snowfall: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion { StillSnow() } else { SnowEmitter() }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SnowEmitter: NSViewRepresentable {
    func makeNSView(context: Context) -> SnowEmitterView { SnowEmitterView() }
    func updateNSView(_ view: SnowEmitterView, context: Context) {}
}

/// A view whose Core Animation clock stops while its window can't be seen.
class SeasonalLayerView: NSView {
    private var occlusion: NSObjectProtocol?
    private var paused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = nil
        guard let window else { setPaused(true); return }
        occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                                                           queue: .main) { [weak self] _ in self?.followWindow() }
        followWindow()
    }

    deinit { if let occlusion { NotificationCenter.default.removeObserver(occlusion) } }

    private func followWindow() {
        // Screenshots and measurements on a Mac whose screen is locked: keep it running.
        if LaunchOptions.shared.keepSnowing { setPaused(window == nil); return }
        setPaused(!(window?.occlusionState.contains(.visible) ?? false))
    }

    /// Stops the layer tree's clock (Technical Q&A 1673), so nothing moves or is drawn while hidden.
    private func setPaused(_ pause: Bool) {
        guard pause != paused, let host = layer else { return }
        paused = pause
        if pause {
            let t = host.convertTime(CACurrentMediaTime(), from: nil)
            host.speed = 0
            host.timeOffset = t
        } else {
            let t = host.timeOffset
            host.speed = 1
            host.timeOffset = 0
            host.beginTime = 0
            host.beginTime = host.convertTime(CACurrentMediaTime(), from: nil) - t
        }
    }
}

final class SnowEmitterView: SeasonalLayerView {
    /// Flakes falling in from above the top edge.
    private let emitter = CAEmitterLayer()
    /// The screen doesn't start empty: flakes already on their way down when it
    /// appears, each falling once (a plain Core Animation animation) and then gone.
    private var seeded = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        emitter.emitterShape = .line
        emitter.renderMode = .unordered
        emitter.seed = UInt32.random(in: 0...UInt32.max)
        emitter.emitterCells = Depth.allCases.map(Self.cell)
        layer?.addSublayer(emitter)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        emitter.frame = bounds
        // Just above the top edge (the layer's y goes up), falling down.
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.maxY + 30)
        emitter.emitterSize = CGSize(width: bounds.width * 1.1, height: 1)
        // About as dense on any window size.
        emitter.birthRate = Float(max(0.3, bounds.width / 1180))
        CATransaction.commit()
        seedOnce()
    }

    /// Three depths: many small, slow, faint flakes far away; some nearer; and a
    /// few large, soft, slow ones close in front.
    enum Depth: CaseIterable {
        case far, mid, near
        var rate: Float { switch self { case .far: return 3.5; case .mid: return 1.3; case .near: return 0.16 } }
        var speed: Double { switch self { case .far: return 15; case .mid: return 26; case .near: return 34 } }
        var scale: Double { switch self { case .far: return 0.2; case .mid: return 0.4; case .near: return 1.15 } }
        var alpha: Double { switch self { case .far: return 0.38; case .mid: return 0.6; case .near: return 0.22 } }
        var image: CGImage? { self == .near ? SnowEmitterView.softFlake : SnowEmitterView.flake }
    }

    /// As many flakes as the falling snow keeps on screen, spread over it.
    private func seedOnce() {
        guard !seeded, window != nil, bounds.width > 50, bounds.height > 50, let host = layer else { return }
        seeded = true
        let density = Double(max(0.3, bounds.width / 1180))
        var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for depth in Depth.allCases {
            // What a cell keeps on screen: birth rate × time to cross the window.
            let count = Int((Double(depth.rate) * density * Double(bounds.height) / depth.speed).rounded())
            for _ in 0..<count {
                let size = 24 * depth.scale * (0.75 + rng.next() * 0.5)
                let start = CGPoint(x: rng.next() * Double(bounds.width), y: rng.next() * Double(bounds.height))
                let v = depth.speed * (0.75 + rng.next() * 0.5)
                let duration = (Double(start.y) + 30) / v
                let dot = CALayer()
                dot.contents = depth.image
                dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                dot.position = CGPoint(x: start.x, y: -30)
                dot.opacity = Float(depth.alpha * (0.85 + rng.next() * 0.3))
                host.insertSublayer(dot, below: emitter)
                let fall = CABasicAnimation(keyPath: "position")
                fall.fromValue = start
                // The same light breeze as the falling snow (xAcceleration).
                fall.toValue = CGPoint(x: start.x + 0.5 * Self.breeze * duration * duration, y: -30)
                fall.duration = duration
                fall.beginTime = host.convertTime(CACurrentMediaTime(), from: nil)
                fall.fillMode = .backwards
                fall.delegate = SeedFlakeRemover(dot)
                dot.add(fall, forKey: "fall")
            }
        }
        CATransaction.commit()
    }

    private static let breeze = 0.15

    private static func cell(_ depth: Depth) -> CAEmitterCell {
        let c = CAEmitterCell()
        c.contents = depth.image
        c.birthRate = depth.rate
        c.lifetime = 90
        c.velocity = CGFloat(depth.speed)
        c.velocityRange = CGFloat(depth.speed * 0.3)
        c.emissionLongitude = -.pi / 2
        c.emissionRange = .pi / 14
        c.xAcceleration = CGFloat(breeze)
        c.scale = CGFloat(depth.scale)
        c.scaleRange = CGFloat(depth.scale * 0.3)
        c.alphaRange = 0.15
        if depth == .near {
            // The big ones turn slowly as they come down.
            c.spin = 0
            c.spinRange = 0.4
        }
        c.color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: depth.alpha)
        return c
    }

    /// A soft round flake, drawn in code.
    static let flake: CGImage? = radial(size: 24, stops: [1, 0.6, 0], locations: [0, 0.4, 1])
    /// A large out-of-focus flake for the nearest snow: very soft edges.
    static let softFlake: CGImage? = radial(size: 48, stops: [0.85, 0.55, 0.18, 0], locations: [0, 0.35, 0.7, 1])

    static func radial(size: Int, stops: [CGFloat], locations: [CGFloat]) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space,
                                        colors: stops.map { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: $0) } as CFArray,
                                        locations: locations) else { return nil }
        let c = CGPoint(x: Double(size) / 2, y: Double(size) / 2)
        ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: Double(size) / 2, options: [])
        return ctx.makeImage()
    }
}

/// Takes a seed flake away once it has fallen out of sight.
private final class SeedFlakeRemover: NSObject, CAAnimationDelegate {
    private weak var flake: CALayer?
    init(_ flake: CALayer) { self.flake = flake }
    func animationDidStop(_ anim: CAAnimation, finished: Bool) { flake?.removeFromSuperlayer() }
}

/// Reduce Motion: the same snow, standing still.
struct StillSnow: View {
    var body: some View {
        Canvas { ctx, size in
            var rng = SeededRandom(seed: 7)
            let count = Int(size.width * size.height / 7000)
            for _ in 0..<count {
                let r = 0.8 + rng.next() * 2.0
                let rect = CGRect(x: rng.next() * size.width, y: rng.next() * size.height, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.15 + rng.next() * 0.3)))
            }
            // A few big soft ones in front.
            ctx.drawLayer { near in
                near.addFilter(.blur(radius: 4))
                for _ in 0..<max(2, Int(size.width / 300)) {
                    let r = 6 + rng.next() * 6
                    near.fill(Path(ellipseIn: CGRect(x: rng.next() * size.width, y: rng.next() * size.height, width: r * 2, height: r * 2)),
                              with: .color(.white.opacity(0.18)))
                }
            }
        }
    }
}

/// Small deterministic numbers in 0..<1 (the same picture every time).
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}

// MARK: Twinkling lights

/// One light: where (top-left origin, in the view), its colour and size.
struct TwinkleBulb: Equatable {
    enum Colour: Int, CaseIterable { case cranberry, gold, pine, candle, frost, star }
    enum Shape { case bulb, dot }
    var at: CGPoint
    var colour: Colour
    var size: CGFloat = 1
    var shape: Shape = .bulb
}

struct TwinkleLayout: Equatable {
    var wire: CGPath?
    var bulbs: [TwinkleBulb]

    init(wire: CGPath? = nil, bulbs: [TwinkleBulb]) {
        self.wire = wire
        self.bulbs = bulbs
    }
}

/// Lights that each drift slowly in brightness on their own cycle (1.8 to 4.4
/// s, never blinking, never chasing), with a faint coloured glow. Core
/// Animation runs it outside the app; it stops while the window can't be seen,
/// and with Reduce Motion the lights stand still at different brightnesses.
struct TwinkleLights: NSViewRepresentable {
    let layout: (CGSize) -> TwinkleLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> TwinkleLightsView { TwinkleLightsView() }
    func updateNSView(_ view: TwinkleLightsView, context: Context) {
        view.make = layout
        view.still = reduceMotion
    }
}

final class TwinkleLightsView: SeasonalLayerView {
    var make: ((CGSize) -> TwinkleLayout)? { didSet { if oldValue == nil { needsLayout = true } } }
    var still = false { didSet { if still != oldValue { built = nil; needsLayout = true } } }
    private var built: (size: CGSize, layout: TwinkleLayout)?

    override func layout() {
        super.layout()
        guard let make, bounds.width > 4, bounds.height > 4 else { return }
        let next = make(bounds.size)
        if let built, built.size == bounds.size, built.layout == next { return }
        built = (bounds.size, next)
        rebuild(next)
    }

    private func rebuild(_ spec: TwinkleLayout) {
        guard let host = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.sublayers?.forEach { $0.removeFromSuperlayer() }
        let h = bounds.height
        var rng = SeededRandom(seed: UInt64(spec.bulbs.count) &* 31 &+ UInt64(bounds.width))
        if let wire = spec.wire {
            let line = CAShapeLayer()
            var flip = CGAffineTransform(translationX: 0, y: h).scaledBy(x: 1, y: -1)
            line.path = wire.copy(using: &flip)
            line.strokeColor = CGColor(srgbRed: 0.16, green: 0.26, blue: 0.19, alpha: 1)
            line.fillColor = nil
            line.lineWidth = 1.2
            host.addSublayer(line)
        }
        let now = host.convertTime(CACurrentMediaTime(), from: nil)
        for bulb in spec.bulbs {
            let images = BulbImages.shared.images(bulb.colour, shape: bulb.shape)
            let center = CGPoint(x: bulb.at.x, y: h - bulb.at.y)
            let s = bulb.size
            // The dim bulb, always there.
            if let base = images.base {
                let l = CALayer()
                l.contents = base
                l.bounds = CGRect(x: 0, y: 0, width: images.baseSize.width * s, height: images.baseSize.height * s)
                l.position = center
                host.addSublayer(l)
            }
            // The light itself and its glow, brightening and dimming together.
            let lit = CALayer()
            lit.bounds = CGRect(x: 0, y: 0, width: 40 * s, height: 40 * s)
            lit.position = center
            let glow = CALayer()
            glow.contents = images.glow
            let spread: CGFloat = bulb.colour == .star ? 12 : (bulb.shape == .bulb ? -10 : -4)
            glow.frame = lit.bounds.insetBy(dx: spread * s, dy: spread * s)
            lit.addSublayer(glow)
            if let shine = images.lit {
                let l = CALayer()
                l.contents = shine
                l.bounds = CGRect(x: 0, y: 0, width: images.baseSize.width * s, height: images.baseSize.height * s)
                l.position = CGPoint(x: lit.bounds.midX, y: lit.bounds.midY)
                lit.addSublayer(l)
            }
            host.addSublayer(lit)
            let low = Float(bulb.colour == .star ? 0.15 : 0.35 + rng.next() * 0.15)
            if still {
                lit.opacity = Float(Double(low) + (1 - Double(low)) * rng.next())
            } else {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = low
                a.toValue = 1.0
                a.duration = 1.8 + rng.next() * 2.6
                a.autoreverses = true
                a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.beginTime = now - rng.next() * a.duration * 2
                lit.opacity = low
                lit.add(a, forKey: "twinkle")
            }
        }
        CATransaction.commit()
    }
}

/// The pictures of one light, drawn once in code and shared.
final class BulbImages {
    static let shared = BulbImages()
    struct Set { var base: CGImage?; var lit: CGImage?; var glow: CGImage?; var baseSize: CGSize }
    private var cache: [String: Set] = [:]

    static func rgb(_ c: TwinkleBulb.Colour) -> (CGFloat, CGFloat, CGFloat) {
        switch c {
        case .cranberry: return (0.95, 0.27, 0.27)
        case .gold: return (1.0, 0.80, 0.40)
        case .pine: return (0.36, 0.85, 0.52)
        case .candle: return (1.0, 0.93, 0.78)
        case .frost: return (0.55, 0.78, 1.0)
        case .star: return (0.95, 0.97, 1.0)
        }
    }

    func images(_ colour: TwinkleBulb.Colour, shape: TwinkleBulb.Shape) -> Set {
        let key = "\(colour.rawValue)-\(shape)"
        if let set = cache[key] { return set }
        let (r, g, b) = Self.rgb(colour)
        let set: Set
        if colour == .star {
            set = Set(base: nil, lit: Self.draw(8, 8) { ctx in
                ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: 2.6, y: 2.6, width: 2.8, height: 2.8))
            }, glow: Self.glow(r, g, b, alpha: 0.22), baseSize: CGSize(width: 8, height: 8))
        } else if shape == .dot {
            set = Set(base: Self.draw(8, 8) { ctx in
                ctx.setFillColor(CGColor(srgbRed: r * 0.45, green: g * 0.45, blue: b * 0.45, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: 1.5, y: 1.5, width: 5, height: 5))
            }, lit: Self.draw(8, 8) { ctx in
                ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: 1.5, y: 1.5, width: 5, height: 5))
                ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.7))
                ctx.fillEllipse(in: CGRect(x: 2.8, y: 3.8, width: 1.6, height: 1.6))
            }, glow: Self.glow(r, g, b, alpha: 0.75), baseSize: CGSize(width: 8, height: 8))
        } else {
            // A small hanging bulb: a grey cap on top, the glass below (y goes up here).
            func bulb(_ k: CGFloat, highlight: Bool) -> CGImage? {
                Self.draw(10, 16) { ctx in
                    ctx.setFillColor(CGColor(srgbRed: 0.33, green: 0.35, blue: 0.34, alpha: 1))
                    ctx.fill(CGRect(x: 3.4, y: 11.5, width: 3.2, height: 3))
                    ctx.setFillColor(CGColor(srgbRed: r * k, green: g * k, blue: b * k, alpha: 1))
                    ctx.fillEllipse(in: CGRect(x: 2, y: 2.5, width: 6, height: 9.5))
                    if highlight {
                        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.6))
                        ctx.fillEllipse(in: CGRect(x: 3.4, y: 7, width: 1.7, height: 2.6))
                    }
                }
            }
            set = Set(base: bulb(0.42, highlight: false), lit: bulb(1, highlight: true), glow: Self.glow(r, g, b, alpha: 0.6),
                      baseSize: CGSize(width: 10, height: 16))
        }
        cache[key] = set
        return set
    }

    private static func draw(_ w: Int, _ h: Int, scale: Int = 3, _ body: (CGContext) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w * scale, height: h * scale, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        body(ctx)
        return ctx.makeImage()
    }

    private static func glow(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha: CGFloat) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space,
                                        colors: [CGColor(srgbRed: r, green: g, blue: b, alpha: alpha),
                                                 CGColor(srgbRed: r, green: g, blue: b, alpha: alpha * 0.3),
                                                 CGColor(srgbRed: r, green: g, blue: b, alpha: 0)] as CFArray,
                                        locations: [0, 0.35, 1]) else { return nil }
        ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
        return ctx.makeImage()
    }
}

// MARK: Fairy lights

/// A string of little lights hanging in swags along the top of the first
/// screens: each light drifts slowly in brightness on its own.
struct FairyLights: View {
    /// Where the string starts (clear of the window's buttons).
    var leading: CGFloat = 96
    var trailing: CGFloat = 26

    var body: some View {
        TwinkleLights { size in FairyString.layout(width: size.width, leading: leading, trailing: trailing) }
            .frame(height: 56)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

enum FairyString {
    static let colours: [TwinkleBulb.Colour] = [.cranberry, .gold, .pine, .candle, .frost]

    /// Swags of slightly different depths hung from hooks at the top; bulbs hang straight down from the wire.
    static func layout(width: CGFloat, leading: CGFloat, trailing: CGFloat) -> TwinkleLayout {
        let x0 = leading, x1 = width - trailing, top: CGFloat = 2
        guard x1 - x0 > 120 else { return TwinkleLayout(bulbs: []) }
        let swags = max(2, Int(((x1 - x0) / 210).rounded()))
        let w = (x1 - x0) / CGFloat(swags)
        let wire = CGMutablePath()
        var bulbs: [TwinkleBulb] = []
        let perSwag = 6
        for i in 0..<swags {
            // A catenary-like sag (deeper for wider swags), varying a little from swag to swag.
            let sag = min(26, w * 0.1) * CGFloat(0.85 + 0.3 * abs(sin(Double(i) * 1.7 + 0.4)))
            let a = CGPoint(x: x0 + w * CGFloat(i), y: top)
            let b = CGPoint(x: a.x + w, y: top)
            func point(_ t: CGFloat) -> CGPoint {
                // cosh-shaped: flatter at the bottom than a parabola.
                let u = (t - 0.5) * 2
                let k: CGFloat = 1.6
                let y = top + sag * (1 - (cosh(k * u) - 1) / (cosh(k) - 1))
                return CGPoint(x: a.x + (b.x - a.x) * t, y: y)
            }
            wire.move(to: a)
            for s in 1...24 { wire.addLine(to: point(CGFloat(s) / 24)) }
            for k in 0..<perSwag {
                let t = (CGFloat(k) + 0.5) / CGFloat(perSwag)
                let p = point(t)
                bulbs.append(TwinkleBulb(at: CGPoint(x: p.x, y: p.y + 7), colour: colours[(i * perSwag + k) % colours.count]))
            }
        }
        return TwinkleLayout(wire: wire, bulbs: bulbs)
    }
}

// MARK: Snow on the edges

/// A little snow resting inside the top edge of a frame that sits over the
/// film (the video bubble, the chat): flat at the top (the frame's own rounded
/// corners clip it) and softly lumpy below.
struct SnowCapShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        let n = max(4, Int(r.width / 26))
        let step = r.width / CGFloat(n)
        func depth(_ i: Int) -> CGFloat {
            let v = 0.5 + 0.3 * sin(Double(i) * 2.17 + 0.6) + 0.2 * sin(Double(i) * 0.83 + 1.9)
            return r.minY + r.height * CGFloat(0.42 + 0.58 * max(0, min(1, v)))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: depth(n)))
        for i in stride(from: n - 1, through: 0, by: -1) {
            let x = r.minX + step * CGFloat(i)
            let control = CGPoint(x: x + step / 2, y: max(depth(i), depth(i + 1)) + r.height * 0.18)
            p.addQuadCurve(to: CGPoint(x: x, y: depth(i)), control: control)
        }
        p.closeSubpath()
        return p
    }
}

/// The snow itself (in a ZStack whose shape clips it).
struct SnowCapLayer: View {
    var height: CGFloat = 8

    var body: some View {
        if Theme.festive {
            SnowCapShape()
                .fill(LinearGradient(colors: [.white, Color(red: 0.90, green: 0.94, blue: 1.0)], startPoint: .top, endPoint: .bottom))
                .frame(height: height)
                .shadow(color: .black.opacity(0.22), radius: 1.2, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Snow that has settled on top of a card: a soft mound sitting on its top
/// edge, tapering where the corners round off, with a few lumps hanging over
/// the edge. Drawn above the card, so nothing inside it is covered.
struct SnowDriftShape: Shape {
    /// How far in from each end the snow starts (about half the corner radius).
    var inset: CGFloat
    /// Below the baseline: how far the overhanging lumps reach.
    var overhang: CGFloat
    var seed: Double = 0

    func path(in r: CGRect) -> Path {
        var p = Path()
        let base = r.maxY - overhang
        let x0 = r.minX + inset, x1 = r.maxX - inset
        let w = x1 - x0
        guard w > 10 else { return p }
        let n = max(6, Int(w / 18))
        func top(_ u: CGFloat) -> CGFloat {
            let env = pow(sin(.pi * Double(u)), 0.42)
            let lumps = 0.72 + 0.17 * sin(Double(u) * 19.0 + seed) + 0.11 * sin(Double(u) * 7.3 + seed * 2.1 + 1.1)
            return base - (base - r.minY) * CGFloat(env * lumps)
        }
        p.move(to: CGPoint(x: x0 - 2, y: base + 1))
        var prev = CGPoint(x: x0, y: top(0))
        p.addLine(to: prev)
        for i in 1...n {
            let u = CGFloat(i) / CGFloat(n)
            let pt = CGPoint(x: x0 + w * u, y: top(u))
            p.addQuadCurve(to: pt, control: CGPoint(x: (prev.x + pt.x) / 2, y: min(prev.y, pt.y) - 2.2))
            prev = pt
        }
        p.addLine(to: CGPoint(x: x1 + 2, y: base + 1))
        // The underside: along the edge, with a few rounded lumps hanging over it.
        let drips = max(3, Int(w / 46))
        for k in stride(from: drips, through: 1, by: -1) {
            let u0 = CGFloat(k) / CGFloat(drips + 1)
            let cx = x0 + w * u0 + CGFloat(sin(Double(k) * 3.1 + seed)) * 8
            let dw = CGFloat(10 + 6 * abs(sin(Double(k) * 1.9 + seed)))
            let dh = overhang * CGFloat(0.55 + 0.45 * abs(sin(Double(k) * 2.7 + seed)))
            p.addLine(to: CGPoint(x: cx + dw / 2, y: base))
            p.addQuadCurve(to: CGPoint(x: cx - dw / 2, y: base), control: CGPoint(x: cx, y: base + dh * 2))
        }
        p.addLine(to: CGPoint(x: x0 - 2, y: base + 1))
        p.closeSubpath()
        return p
    }
}

struct SnowDrift: View {
    var cornerRadius: CGFloat
    var depth: CGFloat
    var seed: Double = 0

    var body: some View {
        SnowDriftShape(inset: cornerRadius * 0.45, overhang: max(3, depth * 0.3), seed: seed)
            .fill(LinearGradient(colors: [.white, Color(red: 0.88, green: 0.92, blue: 1.0), Color(red: 0.78, green: 0.84, blue: 0.95)],
                                 startPoint: .top, endPoint: .bottom))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Snow along the top edge, inside the given rounded shape (only while the
    /// seasonal theme is on). For frames over the film: it stays inside them.
    func snowCap(cornerRadius: CGFloat, height: CGFloat = 8) -> some View {
        overlay {
            SnowCapLayer(height: height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    /// Snow settled on top of a card (only while the seasonal theme is on),
    /// above its edge; optionally with a string of little lights along it.
    func snowOnTop(cornerRadius: CGFloat, depth: CGFloat = 14, seed: Double = 0, lights: Bool = false) -> some View {
        overlay(alignment: .top) {
            if Theme.festive {
                let overhang = max(3, depth * 0.3)
                ZStack(alignment: .top) {
                    SnowDrift(cornerRadius: cornerRadius, depth: depth, seed: seed)
                    if lights {
                        // Nestled along the snow, above the edge: nothing hangs into the card or the picture.
                        TwinkleLights { size in
                            EdgeLights.layout(width: size.width, inset: cornerRadius * 0.9, y: depth * 0.5)
                        }
                    }
                }
                .frame(height: depth + overhang, alignment: .top)
                .offset(y: -(depth - 2))
                .transition(.opacity)
            }
        }
    }
}

/// Little lights along a snowy top edge, hanging just below it.
enum EdgeLights {
    static func layout(width: CGFloat, inset: CGFloat, y: CGFloat) -> TwinkleLayout {
        let x0 = inset, x1 = width - inset
        guard x1 - x0 > 60 else { return TwinkleLayout(bulbs: []) }
        let n = max(4, Int((x1 - x0) / 46))
        let wire = CGMutablePath()
        var bulbs: [TwinkleBulb] = []
        wire.move(to: CGPoint(x: x0, y: y))
        for k in 0..<n {
            let a = x0 + (x1 - x0) * CGFloat(k) / CGFloat(n)
            let b = x0 + (x1 - x0) * CGFloat(k + 1) / CGFloat(n)
            wire.addQuadCurve(to: CGPoint(x: b, y: y), control: CGPoint(x: (a + b) / 2, y: y + 5))
            bulbs.append(TwinkleBulb(at: CGPoint(x: (a + b) / 2, y: y + 6), colour: FairyString.colours[k % FairyString.colours.count], size: 0.62))
        }
        return TwinkleLayout(wire: wire, bulbs: bulbs)
    }
}

// MARK: Greeting

/// The small line under the name on the first screen: today's greeting and,
/// from 1 to 24 December, the sleeps left. On Christmas Day: a little more.
struct SeasonalGreeting: View {
    private var seasonal: Seasonal { Seasonal.shared }

    var body: some View {
        if Theme.festive {
            if seasonal.isChristmasDay {
                HStack(spacing: 10) {
                    TreeStar(bright: true).frame(width: 26, height: 26)
                    Text(seasonal.greeting)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.gold)
                    TreeStar(bright: true).frame(width: 26, height: 26)
                }
                .padding(.top, 4)
                .accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "snowflake").foregroundStyle(Theme.gold)
                    Text(seasonal.greeting).foregroundStyle(Theme.gold)
                    if let left = seasonal.countdown {
                        Text("·").foregroundStyle(Theme.candle.opacity(0.6))
                        Text(left).foregroundStyle(Theme.candle.opacity(0.85))
                    }
                }
                .font(.callout.weight(.medium))
                .padding(.top, 2)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: The sofa in the snow

/// The sofa on the first screen, with a little snow on its back in winter.
struct WordmarkSofa: View {
    var body: some View {
        Image(systemName: "sofa.fill")
            .font(.system(size: 44, weight: .regular))
            .foregroundStyle(Theme.accent)
            .overlay(alignment: .top) {
                if Theme.festive {
                    SnowDriftShape(inset: 2, overhang: 3, seed: 2.4)
                        .fill(LinearGradient(colors: [.white, Color(red: 0.86, green: 0.91, blue: 1.0)], startPoint: .top, endPoint: .bottom))
                        .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
                        .frame(width: 34, height: 11)
                        .offset(y: -5)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: Dock icon

/// While the theme is on, the Dock shows the app's icon with snow on top and a
/// few lights: set at run time with `applicationIconImage`, so the signed
/// bundle (and its icon file) never changes. Back to the usual icon when off.
enum FestiveDockIcon {
    private static var original: NSImage?

    static func update(festive: Bool) {
        let apply = {
            guard let app = NSApp else { return }
            if original == nil { original = app.applicationIconImage }
            if festive, let base = original {
                app.applicationIconImage = make(from: base)
            } else {
                app.applicationIconImage = nil
            }
        }
        // At once when we can (so About, opened later, shows it too), else as soon as the app runs.
        if Thread.isMainThread, NSApp != nil { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    /// The icon at 512 points: the usual one, snow on its top edge, five little lights under it.
    static func make(from base: NSImage) -> NSImage {
        let side: CGFloat = 512
        return NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            // macOS icon grid: the body is 824 of 1024, 100 in from each edge.
            let body = rect.insetBy(dx: side * 100 / 1024, dy: side * 100 / 1024)
            let depth: CGFloat = 40
            let drift = SnowDriftShape(inset: 34, overhang: 12, seed: 0.7)
                .path(in: CGRect(x: body.minX, y: body.minY - depth + 16, width: body.width, height: depth + 12))
            // Lights first, hanging below the snow.
            let colours: [TwinkleBulb.Colour] = [.cranberry, .gold, .pine, .candle, .frost]
            let y = body.minY + 30
            ctx.setStrokeColor(CGColor(srgbRed: 0.16, green: 0.26, blue: 0.19, alpha: 1))
            ctx.setLineWidth(3)
            ctx.move(to: CGPoint(x: body.minX + 50, y: y))
            for k in 0..<5 {
                let a = body.minX + 50 + (body.width - 100) * CGFloat(k) / 5
                let b = body.minX + 50 + (body.width - 100) * CGFloat(k + 1) / 5
                ctx.addQuadCurve(to: CGPoint(x: b, y: y), control: CGPoint(x: (a + b) / 2, y: y + 30))
            }
            ctx.strokePath()
            for k in 0..<5 {
                let x = body.minX + 50 + (body.width - 100) * (CGFloat(k) + 0.5) / 5
                let (r, g, b) = BulbImages.rgb(colours[k])
                let c = CGPoint(x: x, y: y + 26)
                ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 0.35))
                ctx.fillEllipse(in: CGRect(x: c.x - 18, y: c.y - 14, width: 36, height: 40))
                ctx.setFillColor(CGColor(srgbRed: 0.33, green: 0.35, blue: 0.34, alpha: 1))
                ctx.fill(CGRect(x: c.x - 5, y: c.y - 9, width: 10, height: 8))
                ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: c.x - 9, y: c.y - 2, width: 18, height: 26))
                ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.6))
                ctx.fillEllipse(in: CGRect(x: c.x - 4.5, y: c.y + 2, width: 5, height: 8))
            }
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 6, color: CGColor(gray: 0, alpha: 0.45))
            ctx.addPath(drift.cgPath)
            ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.98, blue: 1, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
            return true
        }
    }
}

// MARK: Sounds

/// The festive sounds (1.7.1): short and soft, made in code (FestiveSound in
/// Core), played with NSSound on the default output, apart from the call's
/// audio engine, the echo canceller and the film's sound. Each Mac plays its own
/// from the reaction it shows; nothing is sent. Never while the theme or the
/// switch is off, the system's "Play user interface sound effects" is off, or
/// the output is muted.
@MainActor enum FestiveSounds {
    private static var cache: [FestiveSound: NSSound] = [:]
    /// Louder than this they would compete with the film; NSSound doesn't duck or pause anything.
    static let volume: Float = 0.55

    static var allowed: Bool {
        FestiveSoundPolicy.shouldPlay(themeOn: Theme.festive, soundsSwitch: Seasonal.shared.soundsOn,
                                      systemUISounds: systemUISoundsOn, outputMuted: outputMuted)
    }

    static func play(_ sound: FestiveSound) {
        let ok = allowed
        #if DEBUG
        if LaunchOptions.shared.logSounds {
            let line = "[samesofa] festive sound \(sound.rawValue): " + (ok ? "plays" : "not played (theme \(Theme.festive), switch \(Seasonal.shared.soundsOn), "
                + "system UI sounds \(systemUISoundsOn), output muted \(outputMuted))")
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
        #endif
        guard ok else { return }
        let player: NSSound
        if let cached = cache[sound] {
            player = cached
            player.stop()
        } else {
            guard let made = NSSound(data: sound.wav()) else { return }
            made.volume = volume
            cache[sound] = made
            player = made
        }
        player.play()
    }

    static func reaction(_ emoji: String) {
        guard let sound = FestiveSoundPolicy.sound(forReaction: emoji) else { return }
        play(sound)
    }

    /// The system's Sound settings ▸ "Play user interface sound effects" (on when never set).
    static var systemUISoundsOn: Bool {
        let defaults = UserDefaults(suiteName: "com.apple.systemsound")
        return (defaults?.object(forKey: "com.apple.sound.uiaudio.enabled") as? NSNumber)?.boolValue ?? true
    }

    /// The default output device is muted.
    static var outputMuted: Bool {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        var muted: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput,
                                             mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr else { return false }
        return muted != 0
    }

    /// Once a day, the first time the lobby shows.
    static func welcomeIfDue() {
        guard Theme.festive, Seasonal.shared.soundsOn else { return }
        let last = UserDefaults.standard.string(forKey: Seasonal.welcomeKey)
        let now = Seasonal.now
        guard FestiveSoundPolicy.welcomeDue(lastPlayed: last, now: now) else { return }
        // Only a welcome actually heard counts; scripted runs never mark the person's own day as done.
        if allowed, LaunchOptions.shared.seasonal == nil { UserDefaults.standard.set(FestiveSoundPolicy.dayKey(now), forKey: Seasonal.welcomeKey) }
        play(.welcome)
    }
}

// MARK: Small touches

/// Between the chat's header and its messages: a hairline, with a little snowflake in winter.
struct SeasonalDivider: View {
    var body: some View {
        if Theme.festive {
            HStack(spacing: 8) {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                Image(systemName: "snowflake").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.gold.opacity(0.7))
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            }
            .frame(height: 9)
            .accessibilityHidden(true)
        } else {
            Divider().overlay(Color.white.opacity(0.08))
        }
    }
}

/// A pinch of snow on the chat's send button.
struct SnowOnButton: View {
    var body: some View {
        SnowDriftShape(inset: 1, overhang: 1.5, seed: 4.2)
            .fill(Color.white.opacity(0.92))
            .frame(width: 14, height: 5)
            .offset(y: -2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A quiet chime when the partner arrives while you wait (theme and sounds on).
struct FestiveJoinChime: ViewModifier {
    let phase: Party.Phase

    func body(content: Content) -> some View {
        content.onChange(of: phase) { old, new in
            if case .waitingForPartner = old, new == .connecting || new == .together {
                FestiveSounds.play(.partnerJoined)
            }
        }
    }
}
