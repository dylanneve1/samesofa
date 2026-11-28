import Foundation

/// The maths of the little video tiles (the bubble over the film, your own
/// picture in the corner of the call): resizing from a corner or an edge with
/// the picture's shape kept, inside sensible limits.
public enum TileGeometry {
    /// A corner or an edge of a tile: `sx` -1 (left), 0, 1 (right); `sy` -1 (top), 0, 1 (bottom).
    public struct Grip: Hashable, Sendable {
        public let sx: Double
        public let sy: Double
        public init(sx: Double, sy: Double) { self.sx = sx; self.sy = sy }
        public static let topLeft = Grip(sx: -1, sy: -1), top = Grip(sx: 0, sy: -1), topRight = Grip(sx: 1, sy: -1)
        public static let right = Grip(sx: 1, sy: 0), bottomRight = Grip(sx: 1, sy: 1), bottom = Grip(sx: 0, sy: 1)
        public static let bottomLeft = Grip(sx: -1, sy: 1), left = Grip(sx: -1, sy: 0)
        public static let all: [Grip] = [.topLeft, .top, .topRight, .right, .bottomRight, .bottom, .bottomLeft, .left]
        public var isCorner: Bool { sx != 0 && sy != 0 }
        /// The grips that face away from a tile pinned to `corner` (the ones that make sense to pull).
        public static func facingAway(from corner: Grip) -> [Grip] {
            all.filter { ($0.sx == 0 || $0.sx == -corner.sx) && ($0.sy == 0 || $0.sy == -corner.sy) }
        }
    }

    /// Smallest and largest width for a tile of shape `aspect` (width / height) in a container:
    /// never under 160 points wide (a face stays a face), never over 60% of the container either way.
    public static func widthLimits(containerWidth: Double, containerHeight: Double, aspect: Double, smallest: Double = 160) -> ClosedRange<Double> {
        let largest = min(containerWidth * 0.6, containerHeight * 0.6 * aspect, 960)
        let lower = min(smallest, largest)
        return lower...max(lower, largest)
    }

    /// The width after pulling `grip` by (dx, dy) points, from `start`. Pulling
    /// outwards grows the tile; at a corner the larger of the two pulls wins;
    /// an edge only counts the pull across it. The height follows the shape.
    public static func resizedWidth(start: Double, aspect: Double, grip: Grip, dx: Double, dy: Double, limits: ClosedRange<Double>) -> Double {
        let byX = grip.sx * dx
        let byY = grip.sy * dy * aspect
        let grow: Double
        if grip.isCorner { grow = abs(byX) >= abs(byY) ? byX : byY } else if grip.sx != 0 { grow = byX } else { grow = byY }
        return min(limits.upperBound, max(limits.lowerBound, start + grow))
    }

    /// How far the tile's centre moves when its width goes from `from` to `to`
    /// by `grip`, so that the opposite corner (or edge) stays where it was.
    public static func centerShift(from: Double, to: Double, aspect: Double, grip: Grip) -> (dx: Double, dy: Double) {
        let dw = to - from
        let dh = dw / aspect
        return (grip.sx * dw / 2, grip.sy * dh / 2)
    }

    /// The corner of a container nearest to a point (for a tile that snaps to corners).
    public static func nearestCorner(x: Double, y: Double, containerWidth: Double, containerHeight: Double) -> Grip {
        Grip(sx: x < containerWidth / 2 ? -1 : 1, sy: y < containerHeight / 2 ? -1 : 1)
    }
}
