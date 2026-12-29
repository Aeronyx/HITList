import XCTest
import CoreLocation
import HITListCore
@testable import HITList

/// Review of brief 235: the sky with real answer times, and an answer of Apple's that is itself hours old.
@MainActor
final class Review235Tests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var sky: CompanionSkySource!
    private let place = Place()
    private let weather = Weather()

    override func setUp() {
        suite = "Review235Tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        defaults.set(true, forKey: Preferences.companionWeatherAsked)
        sky = CompanionSkySource(arguments: UserDefaults(suiteName: "Review235Tests.none")!)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func service() -> CompanionWeather {
        CompanionWeather(location: { [unowned self] in place }, weather: { [unowned self] in weather },
                         zone: { [unowned self] in place }, sky: sky, defaults: defaults, now: { [unowned self] in now },
                         launch: .init(build: .release, arguments: ["HITList"], isTestHost: false),
                         screen: { (true, true) }, holdsTasks: { true })
    }

    /// A Mac kept in front: the look at the front takes four seconds to be answered, and the hourly one comes an hour
    /// after the front (`becameActive` sleeps `refreshAfter`). By then it has begun to rain.
    func testKeptInFrontTheSkyIsLookedAtAgainAfterAnHour() async {
        let service = service()
        let front = now
        weather.answer = { [unowned self] in now = now.addingTimeInterval(4); return WeatherReading(condition: "clear", date: now) }
        await service.cameForward()
        XCTAssertEqual(sky.sky, .clear)
        weather.answer = { [unowned self] in WeatherReading(condition: "heavyRain", date: now) }
        now = front.addingTimeInterval(CompanionWeather.refreshAfter)
        await service.cameForward()
        XCTAssertEqual(weather.requests, 2, "the hourly look found the answer 3,596 s old and did not look; the next is another hour away")
        XCTAssertEqual(sky.sky, .rain)
    }

    /// Apple Weather can answer with conditions of hours ago: the companion stands dry, and Settings and the log
    /// must say why.
    func testAnAnswerHoursOldIsSaidToo() async {
        let service = service()
        weather.answer = { [unowned self] in WeatherReading(condition: "heavyRain", date: now.addingTimeInterval(-4 * 3600)) }
        await service.cameForward()
        XCTAssertEqual(sky.sky, .unknown)
        XCTAssertNotNil(service.standing.logLine, "\(service.standing): the log says nothing")
        XCTAssertNotEqual(WeatherSettingsText.subtitle(for: service.standing), WeatherSettingsText.about, "Settings reads as if all was well")
    }

    @MainActor
    private final class Place: WeatherLocationSource, WeatherZoneSource {
        var accessChanged: (@MainActor () -> Void)?
        func access() -> WeatherAccess { .allowed }
        func requestAccess() async -> WeatherAccess { .allowed }
        func approximateLocation() async throws -> CLLocation { CLLocation(latitude: 0, longitude: 0) }
        func timeZone(at location: CLLocation) async throws -> TimeZone? { nil }
    }

    @MainActor
    private final class Weather: WeatherConditionSource {
        var answer: () -> WeatherReading = { WeatherReading(condition: "clear", date: .now) }
        private(set) var requests = 0
        func currentCondition(at location: CLLocation) async throws -> WeatherReading { requests += 1; return answer() }
        func credit() async throws -> WeatherCredit { .fallback }
    }
}
