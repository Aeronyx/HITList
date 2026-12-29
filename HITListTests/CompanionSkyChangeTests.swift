import XCTest
import HITListCore
@testable import HITList

/// Round 44 (George: "It's pouring rain outside but my creature doesn't appear to be getting rained on"): the look was
/// taken as the app came to the front, before the answer about the weather had come, and nothing told the director when
/// it did. A companion in sight is dressed when the sky changes, between two acts; night and day still turn only while
/// nobody is looking.
@MainActor
final class CompanionSkyChangeTests: XCTestCase {
    private typealias Cast = CompanionClockTests.TestCast
    private var sky = CompanionSky.unknown

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func time(_ hour: Int, _ minute: Int = 0, second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: hour, minute: minute, second: second))!
    }

    private func director(seed: UInt64 = 3) -> CompanionDirector {
        CompanionDirector(seed: seed, launch: .none, observeSystem: false, cast: Cast.all, defaults: nil,
                          zone: { TimeZone(identifier: "UTC")! }, sky: { [unowned self] in sky })
    }

    /// Fires at each moment the director waits for, until `end` or until `stop`; when it stopped.
    @discardableResult
    private func run(_ d: CompanionDirector, until end: Date, stop: () -> Bool = { false }) -> Date? {
        while let next = d.nextMoment, next < end {
            d.fire(now: next)
            if stop() { return next }
        }
        return nil
    }

    /// The fault itself: the app comes to the front with no sky known, the answer comes seconds later, and the app is
    /// never left.
    func testTheAnswerThatComesAfterTheAppDoesDressesIt() {
        let d = director()
        d.setAppActive(false, now: time(9))
        d.appear("weathered", place: .field, still: false, calm: false, now: time(9))
        d.setAppActive(true, now: time(11, 31))
        XCTAssertEqual(d.stages["weathered"]?.look, CompanionLook(asleep: false, weather: .plain), "nothing known yet")
        sky = .rain
        d.skyChanged(now: time(11, 31, second: 1))
        let stage = d.stages["weathered"]!
        XCTAssertEqual(stage.look, CompanionLook(asleep: false, weather: .rain), "rained on, without leaving the app")
        XCTAssertEqual(stage.sky, .rain)
        XCTAssertEqual(CompanionClock(character: Cast.weathered).restPose(at: time(11, 32), stage: stage).frame,
                       Cast.weathered.index["rain"])
        let wait = d.nextMoment!.timeIntervalSince(time(11, 31, second: 1))
        XCTAssertTrue((2...6).contains(wait), "newly dressed is newly arrived: the first idle soon, not at once (\(wait))")
    }

    func testInTheMiddleOfAnActItFinishesFirst() throws {
        let d = director()
        d.appear("weathered", place: .field, still: false, calm: false, now: time(12))
        let start = try XCTUnwrap(run(d, until: time(13), stop: { d.stages["weathered"]?.act != nil }))
        let act = try XCTUnwrap(d.stages["weathered"]?.act)
        let end = CompanionClock(character: Cast.weathered).end(of: act, stage: d.stages["weathered"]!)
        XCTAssertGreaterThan(end.timeIntervalSince(start), 0.1)
        sky = .rain
        d.skyChanged(now: start.addingTimeInterval(0.05))
        XCTAssertEqual(d.stages["weathered"]?.act, act, "still doing it")
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .plain)
        let dressed = try XCTUnwrap(run(d, until: time(13), stop: { d.stages["weathered"]?.look.weather == .rain }))
        XCTAssertEqual(dressed.timeIntervalSince(end), 0, accuracy: 0.05, "dressed as the act ends")
        XCTAssertNil(d.stages["weathered"]?.act)
    }

    /// Reduce Motion: no act to wait for, and no timer to come back by.
    func testWithReduceMotionItIsDressedAtOnce() throws {
        let d = director()
        d.appear("weathered", place: .field, still: true, calm: false, now: time(12))
        sky = .rain
        d.skyChanged(now: time(12, 1))
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .rain)
        XCTAssertFalse(d.isWaiting, "and still no timer")

        // Told to hold still in the middle of an act, with the sky already another.
        sky = .clear
        let turned = director()
        turned.appear("weathered", place: .field, still: false, calm: false, now: time(12))
        let start = try XCTUnwrap(run(turned, until: time(13), stop: { turned.stages["weathered"]?.act != nil }))
        sky = .rain
        turned.skyChanged(now: start.addingTimeInterval(0.05))
        XCTAssertEqual(turned.stages["weathered"]?.look.weather, .plain)
        turned.setMotion("weathered", still: true, calm: false, now: start.addingTimeInterval(0.1))
        XCTAssertEqual(turned.stages["weathered"]?.look.weather, .rain)
    }

    /// A Mac's window in sight behind another app: its picture is still, so it is dressed there too.
    func testBehindAnotherAppItIsDressedAtOnce() {
        let d = director()
        d.appear("weathered", place: .field, still: false, calm: false, now: time(12))
        d.setAppActive(false, now: time(12, 1))
        sky = .rain
        d.skyChanged(now: time(12, 1, second: 2))
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .rain)
        XCTAssertFalse(d.isWaiting, "nothing runs behind another app")
    }

    /// Night falls only while nobody looks, rain or no rain: a companion awake at ten stays awake as the sky turns.
    func testNightAndDayStillWaitForNobodyLooking() {
        let d = director()
        d.appear("weathered", place: .field, still: false, calm: false, now: time(21, 50))
        sky = .rain
        d.skyChanged(now: time(22, 10))
        XCTAssertEqual(d.stages["weathered"]?.look, CompanionLook(asleep: false, weather: .rain))
        d.setAppActive(false, now: time(22, 20))
        XCTAssertEqual(d.stages["weathered"]?.look, CompanionLook(asleep: true, weather: .rain))
        d.setAppActive(true, now: time(22, 30))
        sky = .snow
        d.skyChanged(now: time(22, 31))
        XCTAssertEqual(d.stages["weathered"]?.look, CompanionLook(asleep: true, weather: .snow), "asleep in the snow")
    }

    func testOutOfTheSnowThePileStartsAgain() throws {
        sky = .snow
        let d = director(seed: 4)
        d.appear("weathered", place: .field, still: false, calm: false, now: time(9))
        let piled = try XCTUnwrap(run(d, until: time(13), stop: { d.stages["weathered"]!.snowDepth > 0 }))
        sky = .clouds
        d.skyChanged(now: piled.addingTimeInterval(1))
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .plain)
        XCTAssertEqual(d.stages["weathered"]?.snowDepth, 0)
        sky = .snow
        d.skyChanged(now: piled.addingTimeInterval(2))
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .snow)
        XCTAssertEqual(d.stages["weathered"]?.snowDepth, 0, "bare snow again")
    }

    /// Clear to cloudy is one look: nothing is drawn anew, and what was coming still comes when it was to come.
    func testASkyThatLooksTheSameChangesNothingToSee() {
        sky = .clear
        let d = director()
        d.appear("weathered", place: .field, still: false, calm: false, now: time(12))
        let next = d.nextMoment
        sky = .clouds
        d.skyChanged(now: time(12, 0, second: 1))
        XCTAssertEqual(d.stages["weathered"]?.sky, .clouds)
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .plain)
        XCTAssertEqual(d.nextMoment, next)
        let asItWas = d.stages
        d.skyChanged(now: time(12, 0, second: 2))
        XCTAssertEqual(d.stages, asItWas, "told the same again: nothing")
    }

    /// A new coat brings no routine on its heels, and costs none: the showing time goes on being spent.
    func testNoRoutineOnTheHeelsOfANewSky() {
        let d = director(seed: 9)
        d.appear("dancer", place: .field, still: false, calm: false, now: time(12))
        let budget = d.routineBudget
        run(d, until: time(12, 2))
        sky = .rain
        d.skyChanged(now: time(12, 2))
        XCTAssertEqual(d.stages["dancer"]?.look.weather, .rain)
        XCTAssertEqual(d.routineBudget, budget - 120, accuracy: 1, "two minutes spent, no more")
        let first = run(d, until: time(13), stop: {
            if case .routine(let i)? = d.stages["dancer"]?.act?.kind { return !Cast.dancer.field.awake.routines[i].little }
            return false
        })
        XCTAssertGreaterThanOrEqual(first?.timeIntervalSince(time(12, 2)) ?? 0, CompanionSchedule.settling)
    }

    /// The wire between the two: the source tells, and a director that listens to the system hears it.
    func testTheDirectorHearsTheSource() {
        let source = CompanionSkySource(arguments: UserDefaults(suiteName: "CompanionSkyChangeTests.empty")!)
        let d = CompanionDirector(seed: 1, launch: .none, observeSystem: true, cast: Cast.all, defaults: nil,
                                  zone: { TimeZone(identifier: "UTC")! }, sky: { source.sky })
        d.appear("weathered", place: .field, still: true, calm: false)
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .plain)
        source.set(.rain)
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .rain)
        source.clear()
        XCTAssertEqual(d.stages["weathered"]?.look.weather, .plain, "switched off, or gone stale: dry again")
        d.disappear("weathered")
    }
}
