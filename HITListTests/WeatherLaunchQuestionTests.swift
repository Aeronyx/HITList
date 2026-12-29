import XCTest
import SwiftData
@testable import HITList

/// Briefs 83 and 209, round 44: the location question, as one pure decision. Asked once (again only where the device
/// holds no answer, at most every thirty days), in a Release build or a Debug build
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
        XCTAssertEqual(decide(ready { $0.asked = true; $0.askedAt = $0.now.addingTimeInterval(-3_600) }), .never,
                       "the next launch asks nothing")
    }

    func testOnceAnsweredItIsNeverAskedAgain() {
        for answered in [WeatherAccess.allowed, .denied, .restricted] {
            XCTAssertEqual(decide(ready(), access: answered), .answered, "\(answered): nothing to ask")
        }
        for answered in [WeatherAccess.allowed, .denied, .restricted] {
            for askedAt in [nil, Date.now.addingTimeInterval(-400 * 86_400)] {
                XCTAssertEqual(decide(ready { $0.asked = true; $0.askedAt = askedAt }, access: answered), .never,
                               "\(answered) is an answer, however long ago it was given")
            }
        }
    }

    // MARK: - A device that holds no answer (round 44)

    /// George's Mac: asked by a version that kept no day, and macOS holds no answer. Once more, at the usual moment.
    func testAskedBeforeWithNoAnswerOnFileIsAskedOnceMoreAtTheUsualMoment() {
        let lost: (inout LaunchLocationQuestion.Situation) -> Void = { $0.asked = true; $0.addedTaskHere = false }
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = LaunchLocationQuestion.afterTheLists }), .ask)
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 5 }), .later, "never in the first seconds")
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 60; $0.isScreenClear = false }), .later)
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 60; $0.isInFront = false }), .later)
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 60; $0.holdsTasks = false }), .waitForTask)
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 60; $0.weatherOn = false }), .never, "switched off keeps it off")
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 60; $0.companionsOn = false }), .never)
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 60; $0.build = .debug }), .never)
        XCTAssertEqual(decide(ready { lost(&$0); $0.quietFor = 60; $0.isTestHost = true }), .never)
    }

    func testAtMostEveryThirtyDays() {
        let day: TimeInterval = 86_400
        func after(_ days: Double) -> LaunchLocationQuestion.Decision {
            decide(ready { $0.asked = true; $0.askedAt = $0.now.addingTimeInterval(-days * day) })
        }
        XCTAssertEqual([0, 1, 29.9].map(after), [.never, .never, .never], "left unanswered, or Allow Once ran out: a month's peace")
        XCTAssertEqual([30, 31, 400].map(after), [.ask, .ask, .ask])
        XCTAssertEqual(after(-300), .ask, "a clock that was a year ahead that day does not silence it for a year")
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
                          ready { $0.asked = true; $0.askedAt = $0.now }, ready { $0.isInFront = false },
                          ready { $0.isScreenClear = false }, ready { $0.holdsTasks = false },
                          ready { $0.quietFor = 0 }] {
            _ = LaunchLocationQuestion.decide(situation) { reads += 1; return .notDetermined }
        }
        XCTAssertEqual(reads, 0, "Core Location is not touched unless the question may be shown")
        _ = LaunchLocationQuestion.decide(ready()) { reads += 1; return .notDetermined }
        XCTAssertEqual(reads, 1)
    }
}

// MARK: - Reviewer of brief 209 (uncommitted): the engine's author check, which the builder left without a test

@MainActor
final class Review209EngineAuthorTests: XCTestCase {
    /// A save by a context labelled the engine's (`SwiftDataSyncStore.author`) is tasks from iCloud; any other save of
    /// a task is a person's. Read on the posting thread, inside `save()`, as `CompanionWeather.start` does.
    func testTheEnginesSaveIsNotATaskAddedHere() throws {
        let container = ModelContainerFactory.preview()
        var seen: [Bool] = []
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            guard let context = note.object as? ModelContext, context.container === container,
                  HITTips.insertsTask(note) else { return }
            seen.append(CompanionWeather.isEnginesSave(note))
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let engine = SwiftDataSyncStore.makeContext(container)
        engine.insert(TaskItem(title: "From iCloud"))
        try engine.save()
        let person = ModelContext(container)
        person.insert(TaskItem(title: "Typed here"))
        try person.save()
        container.mainContext.insert(TaskItem(title: "Typed in quick add"))
        try container.mainContext.save()

        XCTAssertEqual(seen, [true, false, false], "only the engine's own save is tasks arriving")
    }
}

/// Brief 209, review 4 and 8: on the Mac the two system questions never stand together, and a card left open with the
/// focus elsewhere still covers the screen.
@MainActor
final class LaunchScreenClearTests: XCTestCase {
    func testTheScreenIsClearOnlyWithNoQuestionAndNoCard() {
        XCTAssertTrue(LaunchScreenProbe.clear(surface: true, askingForNotifications: false, cardOpen: false))
        XCTAssertFalse(LaunchScreenProbe.clear(surface: true, askingForNotifications: true, cardOpen: false),
                       "the notification question is up: the location question waits for its answer")
        XCTAssertFalse(LaunchScreenProbe.clear(surface: true, askingForNotifications: false, cardOpen: true),
                       "a quick-add or task card is open")
        XCTAssertFalse(LaunchScreenProbe.clear(surface: false, askingForNotifications: false, cardOpen: false))
    }

    func testTheNotificationQuestionIsMarkedWhileItIsAsked() async {
        XCTAssertFalse(NotificationScheduler.isAskingForPermission)
        let during = await NotificationScheduler.whileAsking {
            await MainActor.run { NotificationScheduler.isAskingForPermission }
        }
        XCTAssertTrue(during, "marked while the system's question is on its way")
        XCTAssertFalse(NotificationScheduler.isAskingForPermission, "and no longer once it is answered")
    }
}
