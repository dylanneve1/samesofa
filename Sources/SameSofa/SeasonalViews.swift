import AppKit
import Observation
import QuartzCore
import SameSofaCore
import SwiftUI

/// The seasonal theme (1.7): this person's setting and whether it is on today.
///
/// Observable, so every view that reads `Theme.accent` or `Theme.festive`
/// follows a change of setting (or of date, at midnight) by itself. Kept on
/// this Mac only: nothing about it is ever sent to the partner.
@Observable final class Seasonal {
    static let shared = Seasonal()
    static let defaultsKey = "seasonalTheme"

    var setting: SeasonalThemeSetting {
        didSet {
            if persists { UserDefaults.standard.set(setting.rawValue, forKey: Self.defaultsKey) }
            refresh()
        }
    }
    /// The winter look is on now.
    private(set) var isOn = false
    /// The first screen's line for today.
    private(set) var greeting = ""

    /// Scripted runs (`--seasonal`) never change the person's own setting.
    @ObservationIgnored private let persists: Bool
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        if let forced = LaunchOptions.shared.seasonal {
            setting = forced
            persists = false
        } else {
            setting = SeasonalThemeSetting(stored: UserDefaults.standard.string(forKey: Self.defaultsKey))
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

    func refresh() {
        let now = Date()
        let on = SeasonalTheme.isActive(setting, on: now)
        if on != isOn { isOn = on }
        let line = SeasonalTheme.greeting(for: now)
        if line != greeting { greeting = line }
    }
}

extension Theme {
    /// The usual accent: warm lamp-light orange.
    static let lampAccent = Color(red: 1.0, green: 0.62, blue: 0.42)
    /// The winter accent: warm candle gold. Lighter than the orange, so text in
    /// it (and dark text on it) has more contrast, not less.
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.45)
    /// A deep evergreen glow at the bottom of the screens without a film. No
    /// lighter than the usual background, so text on it keeps its contrast.
    static let evergreen = Color(red: 0.01, green: 0.06, blue: 0.04)
    /// Decoration only (fairy lights), never text.
    static let cranberry = Color(red: 0.90, green: 0.24, blue: 0.25)
    static let pine = Color(red: 0.30, green: 0.72, blue: 0.45)
    static let candle = Color(red: 1.0, green: 0.93, blue: 0.80)

    /// The seasonal theme is on.
    static var festive: Bool { Seasonal.shared.isOn }
}

// MARK: Background

/// The background of the screens without a film: the usual near-black, and in
/// winter a faint evergreen glow from below and gentle snow.
struct SeasonalBackdrop: View {
    var snow = true

    var body: some View {
        ZStack {
            Theme.background
            if Theme.festive {
                RadialGradient(colors: [Theme.evergreen, Theme.background], center: UnitPoint(x: 0.5, y: 1.15),
                               startRadius: 0, endRadius: 760)
                if snow { Snowfall() }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

final class SnowEmitterView: NSView {
    /// Flakes falling in from above the top edge.
    private let emitter = CAEmitterLayer()
    /// The screen doesn't start empty: flakes already on their way down when it
    /// appears, each falling once (a plain Core Animation animation) and then gone.
    private var seeded = false
    private var occlusion: NSObjectProtocol?
    private var paused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        emitter.emitterShape = .line
        emitter.renderMode = .unordered
        emitter.seed = UInt32.random(in: 0...UInt32.max)
        emitter.emitterCells = [Self.cell(far: true), Self.cell(far: false)]
        layer?.addSublayer(emitter)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        emitter.frame = bounds
        // Just above the top edge (the layer's y goes up), falling down.
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.maxY + 14)
        emitter.emitterSize = CGSize(width: bounds.width * 1.1, height: 1)
        // About as dense on any window size.
        emitter.birthRate = Float(max(0.3, bounds.width / 1180))
        CATransaction.commit()
        seedOnce()
    }

    /// As many flakes as the falling snow keeps on screen, spread over it.
    private func seedOnce() {
        guard !seeded, window != nil, bounds.width > 50, bounds.height > 50, let host = layer, let flake = Self.flake else { return }
        seeded = true
        let density = Double(max(0.3, bounds.width / 1180))
        var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for far in [true, false] {
            let speed = far ? 15.0 : 26.0
            // What a cell keeps on screen: birth rate × time to cross the window.
            let count = Int(Double(far ? Self.farRate : Self.nearRate) * density * Double(bounds.height) / speed)
            for _ in 0..<count {
                let size = 24 * (far ? 0.2 : 0.38) * (0.75 + rng.next() * 0.5)
                let start = CGPoint(x: rng.next() * Double(bounds.width), y: rng.next() * Double(bounds.height))
                let v = speed * (0.75 + rng.next() * 0.5)
                let duration = (Double(start.y) + 20) / v
                let dot = CALayer()
                dot.contents = flake
                dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                dot.position = CGPoint(x: start.x, y: -20)
                dot.opacity = Float((far ? 0.38 : 0.6) * (0.85 + rng.next() * 0.3))
                host.insertSublayer(dot, below: emitter)
                let fall = CABasicAnimation(keyPath: "position")
                fall.fromValue = start
                // The same light breeze as the falling snow (xAcceleration).
                fall.toValue = CGPoint(x: start.x + 0.5 * Self.breeze * duration * duration, y: -20)
                fall.duration = duration
                fall.beginTime = host.convertTime(CACurrentMediaTime(), from: nil)
                fall.fillMode = .backwards
                fall.delegate = SeedFlakeRemover(dot)
                dot.add(fall, forKey: "fall")
            }
        }
        CATransaction.commit()
    }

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

    /// Stops the snow's clock (Technical Q&A 1673), so nothing moves or is drawn while hidden.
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

    /// Two depths: many small, slow, faint flakes far away, a few bigger ones near.
    private static let breeze = 0.15
    private static let farRate: Float = 3.5
    private static let nearRate: Float = 1.2

    private static func cell(far: Bool) -> CAEmitterCell {
        let c = CAEmitterCell()
        c.contents = flake
        c.birthRate = far ? farRate : nearRate
        c.lifetime = 90
        c.velocity = far ? 15 : 26
        c.velocityRange = far ? 5 : 8
        c.emissionLongitude = -.pi / 2
        c.emissionRange = .pi / 14
        c.xAcceleration = CGFloat(breeze)
        c.scale = far ? 0.2 : 0.38
        c.scaleRange = far ? 0.07 : 0.12
        c.alphaRange = 0.15
        c.color = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: far ? 0.38 : 0.6)
        return c
    }

    /// A soft round flake, drawn in code.
    static let flake: CGImage? = {
        let size = 24
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space,
                                        colors: [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                                                 CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.6),
                                                 CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                                        locations: [0, 0.4, 1]) else { return nil }
        let c = CGPoint(x: Double(size) / 2, y: Double(size) / 2)
        ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: Double(size) / 2, options: [])
        return ctx.makeImage()
    }()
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

// MARK: Fairy lights

/// A string of little lights hanging in swags along the top of the first
/// screens. Drawn once; they don't blink.
struct FairyLights: View {
    /// Where the string starts (clear of the window's buttons).
    var leading: CGFloat = 96
    var trailing: CGFloat = 26

    private static let colours: [Color] = [Theme.cranberry, Theme.gold, Theme.pine, Theme.candle]

    var body: some View {
        Canvas { ctx, size in
            let x0 = leading, x1 = size.width - trailing, top: CGFloat = 3
            guard x1 - x0 > 120 else { return }
            let swags = max(2, Int(((x1 - x0) / 200).rounded()))
            let w = (x1 - x0) / CGFloat(swags)
            let sag: CGFloat = 18
            var wire = Path()
            var bulbs: [(CGPoint, Color)] = []
            let perSwag = 5
            for i in 0..<swags {
                let a = CGPoint(x: x0 + w * CGFloat(i), y: top)
                let b = CGPoint(x: a.x + w, y: top)
                let control = CGPoint(x: a.x + w / 2, y: top + sag * 2)
                wire.move(to: a)
                wire.addQuadCurve(to: b, control: control)
                for k in 0..<perSwag {
                    let t = (CGFloat(k) + 0.5) / CGFloat(perSwag)
                    let u = 1 - t
                    let p = CGPoint(x: u * u * a.x + 2 * u * t * control.x + t * t * b.x,
                                    y: u * u * a.y + 2 * u * t * control.y + t * t * b.y)
                    bulbs.append((CGPoint(x: p.x, y: p.y + 5), Self.colours[(i * perSwag + k) % Self.colours.count]))
                }
            }
            ctx.stroke(wire, with: .color(Color(red: 0.20, green: 0.30, blue: 0.23)), lineWidth: 1.2)
            // A soft glow under all the bulbs, then the bulbs.
            ctx.drawLayer { glow in
                glow.addFilter(.blur(radius: 5))
                for (p, colour) in bulbs {
                    glow.fill(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 6, width: 14, height: 14)), with: .color(colour.opacity(0.55)))
                }
            }
            for (p, colour) in bulbs {
                ctx.fill(Path(CGRect(x: p.x - 1.5, y: p.y - 5.5, width: 3, height: 2.5)), with: .color(Color(white: 0.35)))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.8, y: p.y - 3.2, width: 5.6, height: 8)), with: .color(colour))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.4, y: p.y - 1.8, width: 1.6, height: 2.4)), with: .color(.white.opacity(0.55)))
            }
        }
        .frame(height: 52)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Snow on the edges

/// A little snow resting along the top edge of a card or picture: flat at the
/// top (the card's own rounded corners clip it) and softly lumpy below.
struct SnowCapShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        let n = max(4, Int(r.width / 26))
        let step = r.width / CGFloat(n)
        func depth(_ i: Int) -> CGFloat {
            // Fixed, gentle unevenness: deeper in a few places, never a straight band.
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

extension View {
    /// Snow along the top edge, inside the given rounded shape (only while the seasonal theme is on).
    func snowCap(cornerRadius: CGFloat, height: CGFloat = 8) -> some View {
        overlay {
            SnowCapLayer(height: height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

// MARK: Greeting

/// The small line under the name on the first screen.
struct SeasonalGreeting: View {
    var body: some View {
        if Theme.festive {
            Label(Seasonal.shared.greeting, systemImage: "snowflake")
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.gold)
                .padding(.top, 2)
        }
    }
}
