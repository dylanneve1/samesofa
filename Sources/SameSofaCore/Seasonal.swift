import Foundation

/// Settings ▸ Appearance ▸ Seasonal theme (1.7). Each person's own: it is
/// never sent to the partner, and the two Macs may well differ.
public enum SeasonalThemeSetting: String, CaseIterable, Sendable {
    /// On from 1 December to 6 January (the Mac's own calendar and time zone).
    case automatic
    case alwaysOn
    case off

    /// From what UserDefaults holds (anything unknown or missing: automatic).
    public init(stored: String?) {
        self = stored.flatMap(SeasonalThemeSetting.init(rawValue:)) ?? .automatic
    }
}

/// When the winter look is on, and what the first screen says.
public enum SeasonalTheme {
    /// 1 December to 6 January, both included, on `calendar`'s local date.
    public static func isSeason(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.month, .day], from: date)
        guard let month = c.month, let day = c.day else { return false }
        return month == 12 || (month == 1 && day <= 6)
    }

    public static func isActive(_ setting: SeasonalThemeSetting, on date: Date, calendar: Calendar = .current) -> Bool {
        switch setting {
        case .alwaysOn: return true
        case .off: return false
        case .automatic: return isSeason(date, calendar: calendar)
        }
    }

    /// A small line under the name on the first screen, for the day it is.
    public static func greeting(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        switch (c.month ?? 0, c.day ?? 0) {
        case (12, 1...23): return "Happy December, you two"
        case (12, 24): return "Happy Christmas Eve, you two"
        case (12, 25...26): return "Happy Christmas, you two"
        case (12, 31): return "Happy New Year's Eve, you two"
        case (1, 1...6): return "Happy New Year, you two"
        default: return "Cosy evenings, you two"
        }
    }
}

/// The reactions that can be sent and shown. The festive ones (1.7) are offered
/// only while this person's seasonal theme is on, but are always accepted from a
/// partner, whatever their theme. SameSofa 1.4 to 1.6 accept only `standard` and
/// ignore anything else that arrives, so a festive one sent to them is simply
/// not shown there (the wire message is the same `reaction(emoji:)`).
public enum Reactions {
    public static let standard = ["❤️", "😂", "😮", "😢", "👏", "🍿"]
    /// A tree, a snowman, a present, a snowflake.
    public static let festive = ["🎄", "⛄", "🎁", "❄️"]

    /// Can be sent, and is shown when it arrives.
    public static func isKnown(_ emoji: String) -> Bool {
        standard.contains(emoji) || festive.contains(emoji)
    }

    /// What the reactions row offers.
    public static func offered(festiveTheme: Bool) -> [String] {
        festiveTheme ? standard + festive : standard
    }
}
