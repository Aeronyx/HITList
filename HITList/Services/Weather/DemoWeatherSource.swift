#if DEBUG
import Foundation
import CoreLocation
import HITListCore

/// A sky without location or network, for screenshots and UI tests (brief 80): `HITList -seedDemoSky rain` (any
/// `CompanionSky`). The weather service then reports that sky through `CompanionSkySource`, as a real observation
/// would, with Settings → Extras → Weather shown on for the run (not saved). Core Location and WeatherKit are never
/// touched. `-seedDemoWeatherAccess denied` (or `restricted`) shows the refused setting instead, for the Mac, where no
/// session may answer the system's prompt; `undetermined` a device that holds no answer, allowed by the row that asks
/// (round 44). `-seedDemoSkyDelay 8` keeps the sky back that many seconds, as a real answer takes its time: the
/// companion is on screen before it comes. Debug builds only.
///
/// (`-companionSky rain` is the companions' own override in `CompanionSkySource`; it holds the sky whatever this
/// service says.)
@MainActor
final class DemoWeatherSource: WeatherLocationSource, WeatherConditionSource, WeatherZoneSource {
    static let skyArgument = "-seedDemoSky"
    static let accessArgument = "-seedDemoWeatherAccess"
    static let delayArgument = "-seedDemoSkyDelay"

    let sky: CompanionSky
    private(set) var permission: WeatherAccess
    let delay: Duration
    var accessChanged: (@MainActor () -> Void)?

    init(sky: CompanionSky, permission: WeatherAccess = .allowed, delay: Duration = .zero) {
        self.sky = sky
        self.permission = permission
        self.delay = delay
    }

    /// The demo the launch arguments ask for, if any.
    static func requested(arguments: [String] = CommandLine.arguments) -> DemoWeatherSource? {
        let sky = value(after: skyArgument, in: arguments).flatMap(CompanionSky.init(rawValue:))
        let access: WeatherAccess? = switch value(after: accessArgument, in: arguments) {
        case "denied": .denied
        case "restricted": .restricted
        case "undetermined": .notDetermined
        default: nil
        }
        guard sky != nil || access != nil else { return nil }
        let delay = value(after: delayArgument, in: arguments).flatMap(Double.init) ?? 0
        return DemoWeatherSource(sky: sky ?? .rain, permission: access ?? .allowed, delay: .seconds(max(0, delay)))
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.index(after: index) < arguments.endIndex else { return nil }
        return arguments[arguments.index(after: index)]
    }

    /// A WeatherKit condition core's table turns into `sky`.
    static func condition(for sky: CompanionSky) -> String? {
        switch sky {
        case .unknown: nil
        case .clear: "clear"
        case .clouds: "cloudy"
        case .rain: "rain"
        case .snow: "snow"
        case .storm: "thunderstorms"
        case .heat: "hot"
        }
    }

    struct NoSky: Error {}

    func access() -> WeatherAccess { permission }
    /// The question, answered with Allow where there was no answer.
    func requestAccess() async -> WeatherAccess {
        if permission == .notDetermined { permission = .allowed }
        return permission
    }
    func approximateLocation() async throws -> CLLocation { CLLocation(latitude: 0, longitude: 0) }

    func currentCondition(at location: CLLocation) async throws -> WeatherReading {
        if delay > .zero { try await Task.sleep(for: delay) }
        guard let condition = Self.condition(for: sky) else { throw NoSky() }
        return WeatherReading(condition: condition, date: Date())
    }

    func credit() async throws -> WeatherCredit { .fallback }

    /// No place, so no zone of its own: the device's (`-companionZone` holds one for screenshots).
    func timeZone(at location: CLLocation) async throws -> TimeZone? { nil }
}
#endif
