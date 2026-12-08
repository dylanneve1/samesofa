import SameSofaCore
import SameSofaKit
import SwiftUI

/// A festive reaction on its way across the screen (1.7.1): it floats in the
/// same lane as the others (yours on the right, your partner's on the left) and
/// is gone as soon, but does something of its own kind on the way: the
/// snowflake drifts and spins down, the present hops and pops sparkles, the
/// tree's lights come on, the snowman wobbles, the bell swings and rings, the
/// hot chocolate steams. The poses come from `ReactionMotion` (Core, tested).
/// With Reduce Motion it fades in and out where it is, like the others.
struct FestiveFloatingReaction: View {
    let reaction: Party.Reaction
    let kind: ReactionFlourish
    let container: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var stillShown = false

    /// The same small sideways drift per reaction as the others.
    private var drift: CGFloat { CGFloat(abs(reaction.id.hashValue % 90)) - 45 }

    var body: some View {
        let x = container.width * (reaction.fromPartner ? 0.3 : 0.7) + drift
        let startY = container.height - 150
        let travel = min(340, container.height * 0.5)
        if reduceMotion {
            Text(reaction.emoji)
                .font(.system(size: 64))
                .shadow(color: .black.opacity(0.35), radius: 6)
                .opacity(stillShown ? 1 : 0)
                .position(x: x, y: container.height * 0.45)
                .onAppear {
                    withAnimation(.easeIn(duration: 0.2)) { stillShown = true }
                    withAnimation(.easeIn(duration: 0.7).delay(Party.reactionLifetime - 1)) { stillShown = false }
                }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
                let t = frozenTime ?? timeline.date.timeIntervalSince(start)
                let p = ReactionMotion.pose(kind, at: t, drift: Double(drift))
                ZStack {
                    FestiveFlourish(kind: kind, t: t, effect: p.effect, rotation: p.rotation)
                    Text(reaction.emoji)
                        .font(.system(size: 52))
                        .shadow(color: .black.opacity(0.35), radius: 6)
                        .scaleEffect(x: p.scaleX, y: p.scaleY, anchor: UnitPoint(x: 0.5, y: p.anchorY))
                        .rotationEffect(.degrees(p.rotation), anchor: UnitPoint(x: 0.5, y: p.anchorY))
                    FestiveFlourishFront(kind: kind, t: t, effect: p.effect, pose: p)
                }
                .frame(width: 200, height: 200)
                .opacity(p.opacity)
                .position(x: x + p.dx, y: startY - travel * p.lift)
            }
        }
    }

    /// Screenshots: every festive reaction stands still at this moment (never in a release build).
    private var frozenTime: Double? {
        #if DEBUG
        return LaunchOptions.shared.freezeReactions
        #else
        return nil
        #endif
    }
}

/// What a festive reaction draws behind itself.
private struct FestiveFlourish: View {
    let kind: ReactionFlourish
    let t: Double
    let effect: Double
    let rotation: Double

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            switch kind {
            case .tree:
                // A warm glow behind the tree as its lights come on.
                ctx.drawLayer { glow in
                    glow.addFilter(.blur(radius: 16))
                    glow.fill(Path(ellipseIn: CGRect(x: c.x - 38, y: c.y - 40, width: 76, height: 80)),
                              with: .color(Theme.gold.opacity(0.45 * effect)))
                }
            case .snowflake:
                // A faint cold halo.
                ctx.drawLayer { glow in
                    glow.addFilter(.blur(radius: 14))
                    glow.fill(Path(ellipseIn: CGRect(x: c.x - 34, y: c.y - 34, width: 68, height: 68)),
                              with: .color(Theme.frost.opacity(0.35 * effect)))
                }
            case .bell:
                // Rings either side while it swings.
                guard effect > 0 else { return }
                for side in [-1.0, 1.0] {
                    for k in 0..<2 {
                        let phase = (t * 1.6 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                        let r = 30 + phase * 22
                        var arc = Path()
                        arc.addArc(center: CGPoint(x: c.x, y: c.y - 4), radius: r,
                                   startAngle: .degrees(side < 0 ? 150 : -30), endAngle: .degrees(side < 0 ? 210 : 30), clockwise: false)
                        ctx.stroke(arc, with: .color(Theme.gold.opacity(effect * (1 - phase) * 0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                }
            default:
                break
            }
        }
        .allowsHitTesting(false)
    }
}

/// What a festive reaction draws in front of itself.
private struct FestiveFlourishFront: View {
    let kind: ReactionFlourish
    let t: Double
    let effect: Double
    let pose: ReactionPose

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            switch kind {
            case .present:
                // Sparkles bursting out of the box after it lands.
                guard effect > 0 else { return }
                let colours: [Color] = [Theme.gold, Theme.cranberry, Theme.candle, Theme.pine, Theme.gold, Theme.frost, Theme.candle, Theme.cranberry]
                for k in 0..<8 {
                    let a = -Double.pi / 2 + (Double(k) - 3.5) * 0.36
                    let d = 22 + 62 * (1 - pow(1 - effect, 2))
                    let p = CGPoint(x: c.x + cos(a) * d, y: c.y - 10 + sin(a) * d + effect * effect * 18)
                    let r = 6 * (1 - effect * 0.6) * (k % 2 == 0 ? 1 : 0.75)
                    ctx.opacity = 1 - pow(effect, 2.2)
                    ctx.fill(StarShape.path(center: p, outer: r, inner: r * 0.4, points: 4), with: .color(colours[k]))
                }
            case .tree:
                // Its lights: small coloured dots that come on one after another, then twinkle.
                let lights: [(CGFloat, CGFloat, Color)] = [
                    (-2, -14, Theme.gold), (-9, -4, Theme.cranberry), (7, -6, Theme.frost), (-14, 7, Theme.candle),
                    (0, 3, Theme.cranberry), (12, 8, Theme.gold), (-6, 14, Theme.frost), (8, 16, Theme.candle), (-17, 18, Theme.gold),
                ]
                let s = pose.scaleX
                for (i, (dx, dy, colour)) in lights.enumerated() {
                    let on = effect * Double(lights.count) - Double(i)
                    guard on > 0 else { continue }
                    let twinkle = 0.65 + 0.35 * sin(t * 5 + Double(i) * 1.7)
                    let p = CGPoint(x: c.x + dx * s, y: c.y + dy * s)
                    ctx.drawLayer { glow in
                        glow.addFilter(.blur(radius: 3))
                        glow.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(colour.opacity(min(1, on) * twinkle * 0.8)))
                    }
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6)), with: .color(colour.opacity(min(1, on) * twinkle)))
                }
                // A sparkle on the top once they are all lit.
                if effect >= 1 {
                    let pulse = 0.6 + 0.4 * sin(t * 6)
                    let top = CGPoint(x: c.x, y: c.y - 25 * s)
                    ctx.fill(StarShape.path(center: top, outer: 7 * pulse, inner: 2, points: 4), with: .color(Theme.candle.opacity(pulse)))
                }
            case .snowflake:
                // A few tiny crystals trailing it.
                guard effect > 0 else { return }
                for k in 0..<5 {
                    let lag = Double(k) * 0.18
                    let a = (t - lag) * 2.3
                    let p = CGPoint(x: c.x - 22 * sin(a) * 0.5 + Double(k - 2) * 6, y: c.y - 18 - Double(k) * 9)
                    let r = 2.4 - Double(k) * 0.3
                    ctx.fill(StarShape.path(center: p, outer: r * 1.6, inner: r * 0.5, points: 4),
                             with: .color(.white.opacity(effect * (0.7 - Double(k) * 0.12))))
                }
            case .cocoa:
                // Three wisps of steam rising from the cup, looping.
                guard effect > 0 else { return }
                for k in 0..<3 {
                    let phase = (t * 0.55 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                    let baseX = c.x - 8 + Double(k) * 8
                    let y0 = c.y - 20 - phase * 30
                    var wisp = Path()
                    wisp.move(to: CGPoint(x: baseX, y: y0))
                    for j in 1...10 {
                        let u = Double(j) / 10
                        wisp.addLine(to: CGPoint(x: baseX + 4 * sin(u * 6 + t * 3 + Double(k)), y: y0 - u * 22))
                    }
                    ctx.stroke(wisp, with: .color(.white.opacity(effect * 0.55 * sin(.pi * phase))),
                               style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                }
            case .snowman:
                // A puff of snow at its feet as it lands and wobbles.
                let puff = max(0, 1 - t / 1.2)
                guard puff > 0 else { return }
                for k in 0..<6 {
                    let a = Double.pi + Double(k) * .pi / 5
                    let d = 18 + (1 - puff) * 22
                    let p = CGPoint(x: c.x + cos(a) * d, y: c.y + 26 + sin(a) * d * 0.25)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.white.opacity(puff * 0.7)))
                }
            case .bell:
                break
            }
        }
        .allowsHitTesting(false)
    }
}
