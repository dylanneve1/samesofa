import Foundation

/// What is done to your own camera picture before it is sent: a background
/// (blurred, replaced by a built-in picture or by one of your own) and a
/// look. Only what you send changes; your partner's picture is never touched.
public struct VideoEffectsSettings: Codable, Equatable, Sendable {
    public enum Background: String, Codable, Sendable, CaseIterable {
        case none, blur, preset, custom
    }

    public enum Look: String, Codable, Sendable, CaseIterable {
        case natural, warm, cool, mono, touchUp

        public var name: String {
            switch self {
            case .natural: return "Natural"
            case .warm: return "Warm"
            case .cool: return "Cool"
            case .mono: return "Black & white"
            case .touchUp: return "Touch-up"
            }
        }
    }

    public var background: Background = .none
    /// 0...1: from a light softening to a strong blur.
    public var blurStrength: Double = 0.6
    /// One of `BackgroundPreset.all`.
    public var presetID: String = BackgroundPreset.all[0].id
    /// A picture of your own, kept by the app (a copy, so moving the original does not matter).
    public var customImagePath: String?
    public var look: Look = .natural

    public init(background: Background = .none, blurStrength: Double = 0.6, presetID: String = BackgroundPreset.all[0].id,
                customImagePath: String? = nil, look: Look = .natural) {
        self.background = background
        self.blurStrength = blurStrength
        self.presetID = presetID
        self.customImagePath = customImagePath
        self.look = look
    }

    /// The background actually in use (a custom background without a picture is none).
    public var effectiveBackground: Background {
        if background == .custom, (customImagePath ?? "").isEmpty { return .none }
        return background
    }

    /// Anything to do at all. When false, frames go out exactly as the camera made them.
    public var isActive: Bool { effectiveBackground != .none || look != .natural }

    /// Person segmentation is needed (the background changes).
    public var needsSegmentation: Bool { effectiveBackground != .none }

    // Decoding tolerates missing keys, so settings saved by a later version still load.
    private enum CodingKeys: String, CodingKey { case background, blurStrength, presetID, customImagePath, look }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        background = (try? c.decode(Background.self, forKey: .background)) ?? .none
        blurStrength = min(1, max(0, (try? c.decode(Double.self, forKey: .blurStrength)) ?? 0.6))
        presetID = (try? c.decode(String.self, forKey: .presetID)) ?? BackgroundPreset.all[0].id
        customImagePath = try? c.decode(String.self, forKey: .customImagePath)
        look = (try? c.decode(Look.self, forKey: .look)) ?? .natural
    }

    public var encoded: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data?) -> VideoEffectsSettings {
        guard let data, let value = try? JSONDecoder().decode(VideoEffectsSettings.self, from: data) else { return VideoEffectsSettings() }
        return value
    }
}
