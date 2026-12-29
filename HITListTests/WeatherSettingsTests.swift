import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Briefs 80 and 83: the Weather row's words in Extras, the system question's words, and that the section still draws with it on both platforms.
@MainActor
final class WeatherSettingsTests: XCTestCase {
    func testTheRowSaysWhatItDoesOrWhyItCant() {
        for standing in [WeatherStanding.companionsOff, .switchedOff, .notAsked, .looking, .showing] {
            XCTAssertEqual(WeatherSettingsText.subtitle(for: standing),
                           "Your companion dresses for the weather and keeps the hours of where you are.", "\(standing)")
        }
        XCTAssertEqual(WeatherSettingsText.subtitle(for: .refused),
                       "HITList isn't allowed to use your location, so your companion keeps this device's hours, without weather. Allow it below.")
        XCTAssertEqual(WeatherSettingsText.subtitle(for: .restricted),
                       "Location is restricted on this device, so your companion keeps its hours, without weather.")
        // Round 44: George's Mac held no answer, and the row read as if all was well.
        XCTAssertEqual(WeatherSettingsText.subtitle(for: .noAnswer),
                       "There's no answer yet about your location, so your companion goes without weather. Allow it below.")
        XCTAssertEqual(WeatherSettingsText.subtitle(for: .noReply),
                       "The last look at the weather got no answer. HITList looks again when you come back to it.")
        XCTAssertEqual(WeatherSettingsText.allow, "Allow location…")
        XCTAssertEqual(WeatherSettingsText.settingsPath, "Privacy & Security → Location Services → HITList")
    }

    /// The log's lines are kept: each says why there is no weather, and none what the sky is, or where.
    func testTheLogSaysWhyAndNothingOfTheSky() {
        let lines = WeatherStanding.allCases.compactMap(\.logLine)
        XCTAssertEqual(Set(lines).count, WeatherStanding.allCases.count - 1, "each its own line; the first look says nothing")
        XCTAssertNil(WeatherStanding.looking.logLine)
        for line in lines {
            for sky in CompanionSky.allCases where sky != .unknown { XCTAssertFalse(line.contains(sky.rawValue), line) }
        }
        XCTAssertEqual(WeatherStanding.allCases.filter(\.isAllowed), [.looking, .noReply, .showing])
    }

    /// Brief 83: the system's question says what the location is for, on both platforms (one Info.plist).
    func testTheQuestionsWordsAreTrue() {
        XCTAssertEqual(WeatherSettingsText.purpose,
                       "HITList uses your approximate location to keep your companion on local time and dressed for the weather where you are. Only Apple's weather and map services see it, and HITList never stores it.")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") as? String,
                       WeatherSettingsText.purpose)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSLocationDefaultAccuracyReduced") as? Bool, true,
                       "approximate only")
    }

    func testTheFallbackCreditIsApplesNameAndLegalPage() {
        XCTAssertEqual(WeatherCredit.fallback.serviceName, "\u{F8FF} Weather")
        XCTAssertEqual(WeatherCredit.fallback.legalURL.absoluteString, "https://weatherkit.apple.com/legal-attribution.html")
        XCTAssertNil(WeatherCredit.fallback.markURL)
    }

    func testExtrasDrawsWithTheWeatherRow() {
        let host = HostedView(DelightSettingsSection().frame(width: 420))
        XCTAssertGreaterThan(host.fittingHeight, 200)
    }
}

/// Lays a SwiftUI view out off screen and reports its height.
@MainActor
private struct HostedView<Content: View> {
    let content: Content
    init(_ content: Content) { self.content = content }

    var fittingHeight: CGFloat {
        #if os(iOS)
        let controller = UIHostingController(rootView: content)
        return controller.sizeThatFits(in: CGSize(width: 420, height: 10_000)).height
        #else
        let view = NSHostingView(rootView: content)
        return view.fittingSize.height
        #endif
    }
}
