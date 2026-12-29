import XCTest
import HITListCore
@testable import HITList

/// The one place the weather service and the companions meet (round 18).
@MainActor
final class CompanionSkySourceTests: XCTestCase {
    func testStartsUnknownAndTakesWhatTheServiceSays() {
        let source = CompanionSkySource(arguments: UserDefaults(suiteName: "CompanionSkySourceTests.empty")!)
        XCTAssertEqual(source.sky, .unknown)
        XCTAssertNil(source.observedAt)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        source.set(.rain, at: at)
        XCTAssertEqual(source.sky, .rain)
        XCTAssertEqual(source.observedAt, at)
        source.clear()
        XCTAssertEqual(source.sky, .unknown)
        XCTAssertNil(source.observedAt)
    }

    func testTheZoneIsTheDevicesUntilTheServiceKnowsBetter() {
        let source = CompanionSkySource(arguments: UserDefaults(suiteName: "CompanionSkySourceTests.empty")!)
        XCTAssertNil(source.timeZone)
        XCTAssertEqual(source.zone, TimeZone.current)
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        source.setTimeZone(tokyo)
        XCTAssertEqual(source.zone, tokyo)
        source.clear()
        XCTAssertNil(source.timeZone, "switching weather off forgets where the person is")
        XCTAssertEqual(source.zone, TimeZone.current)
    }

    /// Round 44: a companion in sight is dressed when the sky changes, so the source says so: once for each change.
    func testItSaysWhenTheSkyChangesAndOnlyThen() {
        let source = CompanionSkySource(arguments: UserDefaults(suiteName: "CompanionSkySourceTests.empty")!)
        var told: [CompanionSky] = []
        let token = NotificationCenter.default.addObserver(forName: .companionSkyChanged, object: source, queue: nil) { _ in
            MainActor.assumeIsolated { told.append(source.sky) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        source.clear()
        source.set(.rain)
        source.set(.rain, at: Date(timeIntervalSince1970: 1_800_000_000))
        source.set(.clouds)
        source.setTimeZone(TimeZone(identifier: "Asia/Tokyo"))
        source.clear()
        XCTAssertEqual(told, [.rain, .clouds, .unknown])

        let suite = "CompanionSkySourceTests.\(UUID().uuidString)"
        let arguments = UserDefaults(suiteName: suite)!
        defer { arguments.removePersistentDomain(forName: suite) }
        arguments.set("snow", forKey: "companionSky")
        let held = CompanionSkySource(arguments: arguments)
        let quiet = NotificationCenter.default.addObserver(forName: .companionSkyChanged, object: held, queue: nil) { _ in
            XCTFail("a sky held by a launch argument never changes")
        }
        defer { NotificationCenter.default.removeObserver(quiet) }
        held.set(.rain)
        XCTAssertEqual(held.sky, .snow)
    }

    func testEverySkyHasAStableName() {
        XCTAssertEqual(CompanionSky.allCases.map(\.rawValue), ["unknown", "clear", "clouds", "rain", "snow", "storm", "heat"])
    }
}
