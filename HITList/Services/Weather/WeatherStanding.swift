import Foundation

/// Where the companion's weather stands (round 44): that it has some, or why it goes without. One answer for the two
/// that tell it, the words in Settings (`WeatherSettingsText`) and the line in the log (`CompanionWeather.tell`): on
/// George's Mac macOS held no answer about the location any more, the companion stood dry in the rain, and neither
/// said a word.
enum WeatherStanding: Equatable, CaseIterable {
    /// Companions is off: nobody needs a sky.
    case companionsOff
    /// The person (or a profile on the device) said no to the location.
    case refused, restricted
    case switchedOff
    /// The system's question has not come yet (`LaunchLocationQuestion`).
    case notAsked
    /// It has come, and the device holds no answer: it was never given one, or has lost it.
    case noAnswer
    /// Allowed, and the first look at the sky is on its way.
    case looking
    /// Allowed, but the last look brought nothing: no location, no network, no word from Apple Weather, or one that was
    /// hours old when it came.
    case noReply
    case showing

    /// Allowed and on: Apple's weather is in use, so its attribution shows.
    var isAllowed: Bool { [.looking, .noReply, .showing].contains(self) }

    /// The log's line; nil for what is about to change by itself. These lines are kept, so none says what the sky is
    /// or where: the sky and the zone are promised to stay in memory (`docs/privacy.md`).
    var logLine: String? {
        switch self {
        case .companionsOff: "No weather: Companions is off"
        case .refused: "No weather: the location is refused"
        case .restricted: "No weather: the location is restricted on this device"
        case .switchedOff: "No weather: switched off"
        case .notAsked: "No weather: the location has not been asked for yet"
        case .noAnswer: "No weather: asked for the location before, and this device holds no answer"
        case .looking: nil
        case .noReply: "No weather: the last look got no answer"
        case .showing: "Weather: answered"
        }
    }
}
