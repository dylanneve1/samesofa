import AppKit
import SameSofaCore
import SwiftUI

/// Invisible grips on the corners and edges of a video tile: pulling one
/// resizes the tile (its shape is kept by whoever owns the size). The corners
/// show small marks while the pointer is over the tile, and every grip shows
/// the matching resize pointer.
struct ResizeGrips: View {
    var grips: [TileGeometry.Grip] = TileGeometry.Grip.all
    /// Show the corner marks.
    let visible: Bool
    var cornerRadius: CGFloat = 18
    /// The grip being pulled and how far, since the pull began.
    let onChange: (TileGeometry.Grip, CGSize) -> Void
    let onEnd: () -> Void

    var body: some View {
        ZStack {
            ForEach(grips, id: \.self) { grip in
                handle(grip)
            }
        }
    }

    @ViewBuilder private func handle(_ grip: TileGeometry.Grip) -> some View {
        let corner: CGFloat = 22, edge: CGFloat = 10
        Group {
            if grip.isCorner {
                CornerMark(grip: grip, radius: cornerRadius)
                    .stroke(.white.opacity(visible ? 0.85 : 0), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: corner, height: corner)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .contentShape(Rectangle())
            } else {
                Color.clear
                    .frame(width: grip.sx == 0 ? nil : edge, height: grip.sy == 0 ? nil : edge)
                    .frame(maxWidth: grip.sx == 0 ? .infinity : nil, maxHeight: grip.sy == 0 ? .infinity : nil)
                    .padding(grip.sx == 0 ? .horizontal : .vertical, corner)
                    .contentShape(Rectangle())
            }
        }
        .onHover { inside in
            if inside { Self.cursor(for: grip).set() } else { NSCursor.arrow.set() }
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { onChange(grip, $0.translation) }
                .onEnded { _ in onEnd() }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(grip))
        .accessibilityHidden(true)
    }

    static func alignment(_ g: TileGeometry.Grip) -> Alignment {
        switch (g.sx, g.sy) {
        case (-1, -1): return .topLeading
        case (0, -1): return .top
        case (1, -1): return .topTrailing
        case (1, 0): return .trailing
        case (1, 1): return .bottomTrailing
        case (0, 1): return .bottom
        case (-1, 1): return .bottomLeading
        default: return .leading
        }
    }

    static func cursor(for g: TileGeometry.Grip) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch (g.sx, g.sy) {
            case (-1, -1): position = .topLeft
            case (0, -1): position = .top
            case (1, -1): position = .topRight
            case (1, 0): position = .right
            case (1, 1): position = .bottomRight
            case (0, 1): position = .bottom
            case (-1, 1): position = .bottomLeft
            default: position = .left
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }
        if g.sx == 0 { return .resizeUpDown }
        if g.sy == 0 { return .resizeLeftRight }
        return .crosshair
    }
}

/// An "L" following the tile's rounded corner, as a hint that it can be pulled.
private struct CornerMark: Shape {
    let grip: TileGeometry.Grip
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let inset: CGFloat = 5
        let r = max(4, min(radius - inset, rect.width - inset))
        let length = rect.width - inset
        // Drawn for the top-left corner, then mirrored into place.
        p.move(to: CGPoint(x: inset, y: inset + length))
        p.addLine(to: CGPoint(x: inset, y: inset + r))
        p.addQuadCurve(to: CGPoint(x: inset + r, y: inset), control: CGPoint(x: inset, y: inset))
        p.addLine(to: CGPoint(x: inset + length, y: inset))
        let flip = CGAffineTransform(translationX: grip.sx > 0 ? rect.width : 0, y: grip.sy > 0 ? rect.height : 0)
            .scaledBy(x: grip.sx > 0 ? -1 : 1, y: grip.sy > 0 ? -1 : 1)
        return p.applying(flip)
    }
}
