import Foundation

/// The Weather row's words (Settings → Extras), apart from the row so tests can read them and so the row's layout
/// and its words can change separately (round 19: brief 83 owns the words, brief 86 the layout).
enum WeatherSettingsText {
    static let about = "Your companion dresses for the weather and keeps the hours of where you are."

    /// What the row says: what the switch does, or why there is no weather (never what the weather is, or where).
    static func subtitle(for standing: WeatherStanding) -> String {
        switch standing {
        case .refused:
            "HITList isn't allowed to use your location, so your companion keeps this device's hours, without weather. Allow it below."
        case .restricted:
            "Location is restricted on this device, so your companion keeps its hours, without weather."
        case .noAnswer:
            "There's no answer yet about your location, so your companion goes without weather. Allow it below."
        case .noReply:
            "The last look at the weather got no answer. HITList looks again when you come back to it."
        case .companionsOff, .switchedOff, .notAsked, .looking, .showing: about
        }
    }

    /// The row that asks the system's question once more, where the device holds no answer.
    static let allow = "Allow location…"

    /// Where the switch is, under the system's settings (the row above it opens them).
    static let settingsPath = "Privacy & Security → Location Services → HITList"

    /// The system question's words (`NSLocationWhenInUseUsageDescription` in `project.yml`, both platforms): what the
    /// location is for, and nothing it is not used for. A test holds the Info.plist to this.
    static let purpose = "HITList uses your approximate location to keep your companion on local time and dressed for the weather where you are. Only Apple's weather and map services see it, and HITList never stores it."
}
