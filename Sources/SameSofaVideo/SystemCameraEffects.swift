import AVFoundation
import Foundation

/// The camera effects macOS applies to any app's camera by itself (Control
/// Center ▸ Video Effects): Portrait, Studio Light, Background (macOS 15),
/// Center Stage and Reactions. SameSofa only reports them and opens the
/// system's panel; it does not turn them on or off (only the user can).
public enum SystemCameraEffects {
    public struct State: Equatable, Sendable {
        public var portrait = false
        public var studioLight = false
        public var background = false
        public var centerStage = false
        public var reactions = false
        public var reactionGestures = false

        public init() {}

        /// Short words for what is on ("Portrait, Studio Light"), empty when nothing is.
        public var summary: String {
            var on: [String] = []
            if portrait { on.append("Portrait") }
            if studioLight { on.append("Studio Light") }
            if background { on.append("Background") }
            if centerStage { on.append("Center Stage") }
            return on.joined(separator: ", ")
        }

        /// A system effect that changes the background is on (doubling up with SameSofa's own is wasted work).
        public var changesBackground: Bool { portrait || background }
    }

    /// What is switched on for SameSofa (Control Center keeps it per app); with
    /// `device`, what that camera actually applies right now (an effect can be
    /// on but not apply, when the camera's format can't do it).
    public static func state(device: AVCaptureDevice? = nil) -> State {
        var s = State()
        if let device {
            s.portrait = device.isPortraitEffectActive
            s.studioLight = device.isStudioLightActive
            s.centerStage = device.isCenterStageActive
            if #available(macOS 15.0, *) { s.background = device.isBackgroundReplacementActive }
        } else {
            s.portrait = AVCaptureDevice.isPortraitEffectEnabled
            s.studioLight = AVCaptureDevice.isStudioLightEnabled
            s.centerStage = AVCaptureDevice.isCenterStageEnabled
            if #available(macOS 15.0, *) { s.background = AVCaptureDevice.isBackgroundReplacementEnabled }
        }
        s.reactions = AVCaptureDevice.reactionEffectsEnabled
        s.reactionGestures = AVCaptureDevice.reactionEffectGesturesEnabled
        return s
    }

    /// Opens the system's Video Effects panel (the same as Control Center ▸ Video Effects).
    public static func showPanel() {
        AVCaptureDevice.showSystemUserInterface(.videoEffects)
    }

    /// How well a camera format suits the system effects: formats that
    /// support Portrait / Studio Light / Background come first, so they can
    /// be turned on for SameSofa's call. Higher is better.
    public static func effectsScore(_ format: AVCaptureDevice.Format) -> Int {
        var score = 0
        if format.isPortraitEffectSupported { score += 1 }
        if format.isStudioLightSupported { score += 1 }
        if #available(macOS 15.0, *), format.isBackgroundReplacementSupported { score += 1 }
        if format.reactionEffectsSupported { score += 1 }
        return score
    }
}

/// The system's camera reactions (hearts, balloons, fireworks... drawn into
/// the camera picture by macOS 14 and later). They are part of the frames
/// the camera delivers, so they go to the partner like the rest of the picture.
public enum CameraReaction: String, CaseIterable, Identifiable, Sendable {
    case heart, thumbsUp, thumbsDown, balloons, confetti, fireworks, rain, lasers

    public var id: String { rawValue }

    public var systemType: AVCaptureReactionType {
        switch self {
        case .heart: return .heart
        case .thumbsUp: return .thumbsUp
        case .thumbsDown: return .thumbsDown
        case .balloons: return .balloons
        case .confetti: return .confetti
        case .fireworks: return .fireworks
        case .rain: return .rain
        case .lasers: return .lasers
        }
    }

    public var name: String {
        switch self {
        case .heart: return "Hearts"
        case .thumbsUp: return "Thumbs up"
        case .thumbsDown: return "Thumbs down"
        case .balloons: return "Balloons"
        case .confetti: return "Confetti"
        case .fireworks: return "Fireworks"
        case .rain: return "Rain"
        case .lasers: return "Lasers"
        }
    }

    public var symbol: String { systemType.systemImageName }
}
