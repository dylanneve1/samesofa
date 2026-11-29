import CoreGraphics

/// What the film's control bar leaves out at a given window width. First the
/// two volume sliders fold into one button, then the ±10 s buttons go (← and →
/// remain), then the bubble's button (B remains). Play, the time, microphone,
/// camera, effects, reactions, ⓘ and full screen always stay: at the smallest
/// window (820 points) with subtitles, everything that stays still fits.
public struct ControlBarLayout: Equatable, Sendable {
    public var compactVolume: Bool
    public var skips: Bool
    public var bubbleToggle: Bool

    /// Points between the bar's items, and its padding on each side.
    public static let spacing: CGFloat = 14
    public static let padding: CGFloat = 26

    public init(compactVolume: Bool, skips: Bool, bubbleToggle: Bool) {
        self.compactVolume = compactVolume
        self.skips = skips
        self.bubbleToggle = bubbleToggle
    }

    /// Widths of the items this layout shows, in order of importance.
    public func widths(subtitles: Bool) -> [CGFloat] {
        // play, time (up to "1:52:10 / 2:01:33"), the spacer's minimum, mic, camera, effects, reactions, ⓘ, full screen
        var widths: [CGFloat] = [46, 132, 10, 38, 38, 38, 38, 38, 38]
        if skips { widths += [38, 38] }
        widths += compactVolume ? [38] : [110, 110, 1]
        if subtitles { widths.append(38) }
        if bubbleToggle { widths.append(38) }
        return widths
    }

    public func needed(subtitles: Bool) -> CGFloat {
        let w = widths(subtitles: subtitles)
        return w.reduce(0, +) + Self.spacing * CGFloat(w.count - 1) + 2 * Self.padding
    }

    public static let options = [
        ControlBarLayout(compactVolume: false, skips: true, bubbleToggle: true),
        ControlBarLayout(compactVolume: true, skips: true, bubbleToggle: true),
        ControlBarLayout(compactVolume: true, skips: false, bubbleToggle: true),
        ControlBarLayout(compactVolume: true, skips: false, bubbleToggle: false),
    ]

    /// The fullest layout that fits `width`.
    public init(width: CGFloat, subtitles: Bool) {
        self = Self.options.first { $0.needed(subtitles: subtitles) <= width } ?? Self.options[Self.options.count - 1]
    }
}
