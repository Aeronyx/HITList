import XCTest
@testable import HITListCore

/// When the next sync is asked for (`SyncPump`; `dev/SYNC-ENGINE.md` section 6a).
final class SyncPumpTests: XCTestCase {
    private let front = SyncSurroundings(isReachable: true, path: "wifi", isInFront: true)
    private let behind = SyncSurroundings(isReachable: true, path: "wifi", isInFront: false)
    private let offline = SyncSurroundings(isReachable: false, path: "", isInFront: true)
    private func trouble(_ kind: SyncTrouble.Kind, _ after: TimeInterval? = nil) -> SyncTrouble { SyncTrouble(kind, "x", retryAfter: after) }
    private func waits(_ trouble: SyncTrouble?, _ around: SyncSurroundings) -> [TimeInterval] {
        (0..<7).map { SyncPump.wait(step: $0, trouble: trouble, around: around) }
    }

    func testAChangeWaitsASecondAndThenLongerEachTime() {
        XCTAssertEqual(waits(nil, front), [1, 5, 30, 120, 600, 600, 600], "as before")
    }

    func testInFrontNeverLongerThanHalfAMinuteWhileICloudCantBeReached() {
        XCTAssertEqual(waits(trouble(.network), front), [1, 5, 30, 30, 30, 30, 30])
        XCTAssertEqual(waits(trouble(.busy), front), [1, 5, 30, 30, 30, 30, 30])
    }

    func testBehindOtherAppsAndWithoutAPathItIsAsSparingAsItWas() {
        XCTAssertEqual(waits(trouble(.network), behind), [1, 5, 30, 120, 600, 600, 600])
        XCTAssertEqual(waits(trouble(.network), offline), [1, 5, 30, 120, 600, 600, 600])
        XCTAssertEqual(waits(trouble(.other), front), [1, 5, 30, 120, 600, 600, 600], "what does not pass by itself")
    }

    func testICloudsOwnTimeIsAlwaysKept() {
        XCTAssertEqual(waits(trouble(.network, 3), front), [3, 5, 30, 30, 30, 30, 30])
        XCTAssertEqual(waits(trouble(.limited, 90), front), [90, 90, 90, 120, 600, 600, 600])
        XCTAssertEqual(SyncPump.wait(step: 0, trouble: trouble(.limited), around: front), 30, "a limit with no time named")
        XCTAssertEqual(SyncPump.wait(step: 0, trouble: trouble(.busy, 45), around: front), 45)
    }

    func testASignIsAReasonWhereSomethingIsOwed() {
        for sign in SyncSign.allCases where sign != .front && sign != .person {
            XCTAssertFalse(SyncPump.answers(sign, waiting: 0, trouble: nil, sinceLastSign: nil), "\(sign): all is well")
        }
        for sign in SyncSign.allCases {
            XCTAssertTrue(SyncPump.answers(sign, waiting: 1, trouble: nil, sinceLastSign: nil), "\(sign)")
            XCTAssertTrue(SyncPump.answers(sign, waiting: 0, trouble: trouble(.network), sinceLastSign: nil), "\(sign)")
        }
        XCTAssertTrue(SyncPump.answers(.front, waiting: 0, trouble: nil, sinceLastSign: nil), "other devices may have changed something")
        XCTAssertTrue(SyncPump.answers(.person, waiting: 0, trouble: nil, sinceLastSign: nil))
    }

    /// The app's own relay answers every few seconds: with iCloud alone in trouble, that is not a sync each time.
    func testAnswersOfOurOwnAreAReasonOnlyNowAndThen() {
        XCTAssertFalse(SyncPump.answers(.answer, waiting: 1, trouble: trouble(.network), sinceLastSign: 9))
        XCTAssertTrue(SyncPump.answers(.answer, waiting: 1, trouble: trouble(.network), sinceLastSign: 10))
        XCTAssertTrue(SyncPump.answers(.path, waiting: 1, trouble: trouble(.network), sinceLastSign: 1))
    }

    func testNoSignIsAReasonAgainstALimitButAPersonHearsSo() {
        for sign in SyncSign.allCases {
            XCTAssertEqual(SyncPump.answers(sign, waiting: 1, trouble: trouble(.limited, 60), sinceLastSign: nil), sign == .person, "\(sign)")
        }
    }
}
