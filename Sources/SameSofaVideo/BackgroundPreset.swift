import CoreGraphics
import Foundation

/// The built-in backgrounds. Drawn in code (gradients and soft out-of-focus
/// lights), so there are no image files and nothing anyone else owns.
public struct BackgroundPreset: Identifiable, Sendable {
    public let id: String
    public let name: String
    fileprivate let base: [UInt32]
    fileprivate let lights: [UInt32]
    fileprivate let lightCount: Int
    fileprivate let seed: UInt64
    /// Light spots blurred like a lens out of focus (else crisper, larger glows).
    fileprivate let bokeh: Bool

    public static let all: [BackgroundPreset] = [
        BackgroundPreset(id: "lamplight", name: "Lamplight", base: [0x2A1A12, 0x120B08], lights: [0xFFB26B, 0xFF8F4F, 0xFFD39A], lightCount: 26, seed: 7, bokeh: true),
        BackgroundPreset(id: "dusk", name: "Dusk", base: [0x2C2350, 0x8C4A6B, 0xF0955E], lights: [0xFFD2A1, 0xFFB38A], lightCount: 6, seed: 3, bokeh: false),
        BackgroundPreset(id: "sea", name: "Sea", base: [0x0E3A4F, 0x0A1E33], lights: [0x5CC8C9, 0x9FE3D6, 0x3E8FB0], lightCount: 18, seed: 11, bokeh: true),
        BackgroundPreset(id: "studio", name: "Studio", base: [0x5A5D63, 0x24262A], lights: [0xF3F1EC], lightCount: 1, seed: 1, bokeh: false),
        BackgroundPreset(id: "moss", name: "Moss", base: [0x1E3324, 0x0B140E], lights: [0xB8D88A, 0x7FB069, 0xE6E2A8], lightCount: 22, seed: 5, bokeh: true),
    ]

    public static func named(_ id: String) -> BackgroundPreset { all.first { $0.id == id } ?? all[0] }

    /// The picture, at `width` x `height` (4:3 by default).
    public func image(width: Int = 1280, height: Int = 960) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        // The base: a vertical gradient through the base colours (top first).
        let colors = base.map { color($0) } as CFArray
        let locations = (0..<base.count).map { CGFloat($0) / CGFloat(max(1, base.count - 1)) }
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: w * 0.2, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        var rng = SplitMix(seed: seed)
        if id == "studio" {
            // A soft key light behind the person and a gentle vignette.
            glow(ctx, at: CGPoint(x: w * 0.52, y: h * 0.62), radius: w * 0.55, color: lights[0], alpha: 0.55, space: space)
        } else if bokeh {
            for i in 0..<lightCount {
                let r = w * CGFloat(0.025 + rng.next() * 0.075)
                let p = CGPoint(x: CGFloat(rng.next()) * w, y: h * CGFloat(0.25 + rng.next() * 0.75))
                let c = lights[i % lights.count]
                // A disc with a soft rim, like a light out of focus.
                disc(ctx, at: p, radius: r, color: c, alpha: CGFloat(0.10 + rng.next() * 0.22), space: space)
            }
        } else {
            for i in 0..<lightCount {
                let p = CGPoint(x: CGFloat(rng.next()) * w, y: h * CGFloat(0.1 + rng.next() * 0.5))
                glow(ctx, at: p, radius: w * CGFloat(0.2 + rng.next() * 0.25), color: lights[i % lights.count], alpha: 0.28, space: space)
            }
        }
        // Darker towards the edges: the person stands out.
        if let vignette = CGGradient(colorsSpace: space, colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.45)] as CFArray, locations: [0.45, 1]) {
            ctx.drawRadialGradient(vignette, startCenter: CGPoint(x: w / 2, y: h * 0.55), startRadius: 0,
                                   endCenter: CGPoint(x: w / 2, y: h * 0.55), endRadius: max(w, h) * 0.75, options: [.drawsAfterEndLocation])
        }
        return ctx.makeImage()
    }

    private func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }

    private func glow(_ ctx: CGContext, at p: CGPoint, radius: CGFloat, color rgb: UInt32, alpha: CGFloat, space: CGColorSpace) {
        guard let g = CGGradient(colorsSpace: space, colors: [color(rgb, alpha: alpha), color(rgb, alpha: 0)] as CFArray, locations: [0, 1]) else { return }
        ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
    }

    private func disc(_ ctx: CGContext, at p: CGPoint, radius: CGFloat, color rgb: UInt32, alpha: CGFloat, space: CGColorSpace) {
        guard let g = CGGradient(colorsSpace: space, colors: [color(rgb, alpha: alpha), color(rgb, alpha: alpha * 0.85), color(rgb, alpha: 0)] as CFArray,
                                 locations: [0, 0.78, 1]) else { return }
        ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
    }
}

/// A small deterministic random sequence (the same picture every time).
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
