import XCTest
import CoreLocation
@testable import HITList

/// Round 44: a Debug build and the unit tests' host carry the real app's bundle id, and on a Mac the location permission
/// is kept by that id together with who signed it. Neither makes a `CLLocationManager` there unless a launch argument
/// says so: something on George's Mac had lost the real app's answer.
@MainActor
final class LocationHeldBackTests: XCTestCase {
    private func run(_ build: LaunchLocationQuestion.Build, testHost: Bool = false, _ arguments: String...) -> LaunchLocationQuestion.Run {
        .init(build: build, arguments: ["HITList"] + arguments, isTestHost: testHost)
    }

    private func mayOnAMac(_ run: LaunchLocationQuestion.Run, developmentSigned: Bool = false) -> Bool {
        CoreLocationSource.mayBeMade(run, onMac: true, isDevelopmentSigned: developmentSigned)
    }

    func testOnAMacOnlyTheAppPeopleHaveTouchesTheLocation() {
        XCTAssertTrue(mayOnAMac(run(.release)), "TestFlight and the App Store")
        XCTAssertFalse(mayOnAMac(run(.debug), developmentSigned: true))
        XCTAssertFalse(mayOnAMac(run(.debug, testHost: true), developmentSigned: true))
        XCTAssertFalse(mayOnAMac(run(.release, testHost: true)))
        XCTAssertFalse(mayOnAMac(run(.release), developmentSigned: true), "a Release build made here, to measure it")
    }

    func testALaunchArgumentLetsItAndADryRunDoesNotNeedIt() {
        XCTAssertTrue(mayOnAMac(run(.debug, "-askLocationAtLaunch", "YES"), developmentSigned: true))
        XCTAssertFalse(mayOnAMac(run(.debug, "-askLocationAtLaunch", "NO")))
        XCTAssertFalse(mayOnAMac(run(.debug, "-askLocationAtLaunch", "dryrun")), "its alert is the app's own")
        XCTAssertFalse(mayOnAMac(run(.debug, "-seedDemoData", "YES")))
    }

    func testTheIPhoneAndItsSimulatorAreLeftAsTheyWere() {
        for build in [LaunchLocationQuestion.Build.debug, .release] {
            XCTAssertTrue(CoreLocationSource.mayBeMade(run(build), onMac: false, isDevelopmentSigned: true))
        }
    }

    #if os(macOS)
    /// This very process, a Debug build that hosts tests on a Mac: the app's own service, asked for everything that
    /// reads or asks for the permission, gets the stand-in, which answers as a device that holds no answer.
    func testInThisProcessTheServiceHoldsNoLocationManager() async {
        XCTAssertFalse(CoreLocationSource.mayBeMade(.current))
        XCTAssertTrue(CoreLocationSource.forThisRun() is HeldBackLocationSource)
        let suite = "LocationHeldBackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: Preferences.companionWeatherAsked)
        let sky = CompanionSkySource(arguments: UserDefaults(suiteName: "LocationHeldBackTests.none")!)
        // `makeShared` is what `CompanionWeather.shared` is made by; a `CoreLocationSource` would trap in its `init`.
        let service = CompanionWeather.makeShared(arguments: ["HITList"], sky: sky, defaults: defaults)
        await service.cameForward()
        service.refreshAccess()
        await service.allowLocation()
        let on = await service.setOn(true)
        XCTAssertTrue(on)
        XCTAssertEqual(service.access, .notDetermined)
        XCTAssertEqual(service.standing, .noAnswer)
        XCTAssertEqual(service.fixes, 0)
        XCTAssertEqual(service.requests, 0)
    }
    #endif

    /// One place in all the code makes a manager, and one place makes that place. (Read from the checkout: the iPhone's
    /// simulator can; the Mac's sandbox can't.)
    func testNothingElseMakesALocationManager() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var managers: Set<String> = [], sources: Set<String> = [], read = 0
        for folder in ["HITList", "HITListWidgets", "HITListShare", "HITListMCP", "HITListCore/Sources"] {
            let root = checkout.appendingPathComponent(folder)
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                read += 1
                for word in ["CLLocationManager(", "CLLocationUpdate", "CLMonitor(", "LocationButton("] where text.contains(word) {
                    managers.insert(url.lastPathComponent)
                }
                if text.contains("CoreLocationSource()") { sources.insert(url.lastPathComponent) }
            }
        }
        guard read > 50 else { throw XCTSkip("this test host can't read the sources (\(read) files)") }
        XCTAssertEqual(managers, ["CoreLocationSource.swift"])
        XCTAssertEqual(sources, ["CoreLocationSource.swift"], "made by `forThisRun` alone, which asks `mayBeMade`")
    }
}
