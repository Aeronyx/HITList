import XCTest
@testable import HITList

/// Briefs 83 and 209: the location question, as one pure decision. Asked once, in a Release build or a Debug build
/// launched with `-askLocationAtLaunch YES` (or `dryrun`); never in a test, a demo or a screenshot run, with Companions
/// or Weather off, once asked, or once the permission is answered. Its moment (brief 209): never on an empty first
/// launch; `afterATask` after the first task added here, `afterTheLists` on a store that already holds tasks; always in
/// front over a clear screen.
final class WeatherLaunchQuestionTests: XCTestCase {
    /// A Release build that has just added its first task, in front, the screen clear for long enough.
    private func ready(_ change: (inout LaunchLocationQuestion.Situation) -> Void = { _ in }) -> LaunchLocationQuestion.Situation {
        var situation = LaunchLocationQuestion.Situation(build: .release, arguments: ["HITList"], isTestHost: false,
                                                         companionsOn: true, weatherOn: true, asked: false,
                                                         holdsTasks: true, addedTaskHere: true,
                                                         isInFront: true, isScreenClear: true,
                                                         quietFor: LaunchLocationQuestion.afterATask)
        change(&situation)
        return situation
    }

    private func decide(_ situation: LaunchLocationQuestion.Situation,
                        access: WeatherAccess = .notDetermined) -> LaunchLocationQuestion.Decision {
        LaunchLocationQuestion.decide(situation) { access }
    }

    // MARK: - The moment (brief 209)

    func testAnEmptyFirstLaunchAsksNothingAndWaitsForATask() {
        // A new install, in front, nothing over the screen, for as long as you like: no task yet, no question.
        for quiet in [0.0, 2, 60, 3_600] {
            XCTAssertEqual(decide(ready { $0.holdsTasks = false; $0.addedTaskHere = false; $0.quietFor = quiet }),
                           .waitForTask, "\(quiet) s on an empty first screen")
        }
    }

    func testTheFirstTaskAddedHereIsAskedAMomentAfterTheCardCloses() {
        XCTAssertEqual(decide(ready { $0.quietFor = 0 }), .later, "the card has just closed")
        XCTAssertEqual(decide(ready { $0.quietFor = LaunchLocationQuestion.afterATask - 0.5 }), .later)
        XCTAssertEqual(decide(ready()), .ask)
        XCTAssertEqual(decide(ready { $0.isScreenClear = false; $0.quietFor = 60 }), .later, "the card is still open")
    }

    func testAStoreThatAlreadyHoldsTasksIsAskedOnlyAfterTheListsHaveBeenUpAMoment() {
        let held: (inout LaunchLocationQuestion.Situation) -> Void = { $0.addedTaskHere = false }
        for early in [0.0, 2, 5, LaunchLocationQuestion.afterTheLists - 0.5] {
            XCTAssertEqual(decide(ready { held(&$0); $0.quietFor = early }), .later, "never in the first seconds (\(early) s)")
        }
        XCTAssertEqual(decide(ready { held(&$0); $0.quietFor = LaunchLocationQuestion.afterTheLists }), .ask)
        XCTAssertGreaterThanOrEqual(LaunchLocationQuestion.afterTheLists, 5, "a moment, not the first seconds")
        XCTAssertLessThan(LaunchLocationQuestion.afterATask, LaunchLocationQuestion.afterTheLists)
    }

    func testAnUpdateThatWasNeverAskedIsAskedOnce() {
        // 0.9.2 never asked anyone who did not touch the switch: the key was never written, so Weather reads on.
        XCTAssertEqual(decide(ready { $0.addedTaskHere = false; $0.quietFor = 30 }), .ask)
        XCTAssertEqual(decide(ready { $0.asked = true }), .never, "the next launch asks nothing")
    }

    func testOnceAnsweredItIsNeverAskedAgain() {
        for answered in [WeatherAccess.allowed, .denied, .restricted] {
            XCTAssertEqual(decide(ready(), access: answered), .answered, "\(answered): nothing to ask")
        }
        XCTAssertEqual(decide(ready { $0.asked = true }, access: .notDetermined), .never,
                       "asked before (Allow Once lapses back to not determined): HITList never asks again by itself")
    }

    func testWeatherOrCompanionsOffNeverAsk() {
        XCTAssertEqual(decide(ready { $0.weatherOn = false }), .never, "switched off keeps it off")
        XCTAssertEqual(decide(ready { $0.companionsOn = false }), .never, "no companion, no sky, no question")
        XCTAssertEqual(decide(ready { $0.weatherOn = false; $0.holdsTasks = false }), .never,
                       "nothing to wait for either")
    }

    func testNotYetWhileBehindOrCovered() {
        XCTAssertEqual(decide(ready { $0.isInFront = false; $0.quietFor = 60 }), .later, "never in the background")
        XCTAssertEqual(decide(ready { $0.isScreenClear = false; $0.quietFor = 60 }), .later, "never over a card, sheet or tip")
    }

    func testADebugBuildAsksOnlyWhenTold() {
        XCTAssertEqual(decide(ready { $0.build = .debug }), .never)
        XCTAssertEqual(decide(ready { $0.build = .debug; $0.arguments += ["-askLocationAtLaunch", "NO"] }), .never)
        XCTAssertEqual(decide(ready { $0.build = .debug; $0.arguments += ["-askLocationAtLaunch"] }), .never)
        XCTAssertEqual(decide(ready { $0.build = .debug; $0.arguments += ["-askLocationAtLaunch", "YES"] }), .ask)
        XCTAssertEqual(decide(ready { $0.build = .debug; $0.arguments += ["-askLocationAtLaunch", "dryrun"] }), .ask)
        XCTAssertEqual(decide(ready { $0.build = .debug; $0.holdsTasks = false; $0.arguments += ["-askLocationAtLaunch", "YES"] }),
                       .waitForTask, "told to ask, it still waits for the first task")
    }

    func testOnlyADebugBuildDryRuns() {
        let told = ["HITList", "-askLocationAtLaunch", "dryrun"]
        XCTAssertTrue(LaunchLocationQuestion.dryRun(.init(build: .debug, arguments: told, isTestHost: false)))
        XCTAssertFalse(LaunchLocationQuestion.dryRun(.init(build: .release, arguments: told, isTestHost: false)),
                       "a Release build asks for real or not at all")
        XCTAssertFalse(LaunchLocationQuestion.dryRun(.init(build: .debug, arguments: ["HITList", "-askLocationAtLaunch", "YES"],
                                                           isTestHost: false)))
    }

    func testTestsDemosAndScreenshotsNeverAsk() {
        XCTAssertEqual(decide(ready { $0.isTestHost = true }), .never)
        for quiet in [["-seedDemoData", "YES"], ["-seedDemoSky", "rain"], ["-seedDemoWeatherAccess", "denied"]] {
            XCTAssertEqual(decide(ready { $0.arguments += quiet }), .never, "\(quiet)")
            XCTAssertEqual(decide(ready { $0.build = .debug; $0.arguments += quiet + ["-askLocationAtLaunch", "YES"] }),
                           .never, "\(quiet), even when told to ask")
        }
    }

    func testARunThatCannotAskNeverReadsThePermission() {
        var reads = 0
        for situation in [ready { $0.build = .debug }, ready { $0.isTestHost = true },
                          ready { $0.weatherOn = false }, ready { $0.companionsOn = false },
                          ready { $0.asked = true }, ready { $0.isInFront = false },
                          ready { $0.isScreenClear = false }, ready { $0.holdsTasks = false },
                          ready { $0.quietFor = 0 }] {
            _ = LaunchLocationQuestion.decide(situation) { reads += 1; return .notDetermined }
        }
        XCTAssertEqual(reads, 0, "Core Location is not touched unless the question may be shown")
        _ = LaunchLocationQuestion.decide(ready()) { reads += 1; return .notDetermined }
        XCTAssertEqual(reads, 1)
    }
}
