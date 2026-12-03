import XCTest
import SwiftData
import HITListCore
@testable import HITList
#if os(macOS)
import AppKit
#endif

/// Brief 167 and round 34: the move to the new sync made by the app itself (`SyncEngineAutoMove`), one test per rule,
/// and the proof that with the move off a launch makes nothing. Nothing here talks to iCloud: George's word and the
/// look for the engine's zone are stand-ins.
@MainActor
final class SyncEngineAutoMoveTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let store = "HITList-t167.store"

    override func setUp() async throws {
        suite = "SyncEngineAutoMoveTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
    }

    /// A launch on the mirror that may move: signed in, the mirror running and caught up, the look made (nothing
    /// there), George's word given. Each test changes the one fact its rule is about.
    private func ready(_ change: (inout SyncEngineAutoMove.Facts) -> Void = { _ in }) -> SyncEngineAutoMove.Facts {
        var facts = SyncEngineAutoMove.Facts(isOn: true, engine: .mirror, preferred: .mirror, caughtUp: true, word: .go,
                                             zone: .absent)
        change(&facts)
        return facts
    }

    private final class Look: SyncEngineZoneLooking, @unchecked Sendable {
        var answer: Result<Bool, Error>
        private(set) var asked = 0
        init(_ answer: Result<Bool, Error>) { self.answer = answer }
        func zoneExists() async throws -> Bool {
            asked += 1
            return try answer.get()
        }
    }

    private final class Asker: SyncEngineWordAsking, @unchecked Sendable {
        var answer: SyncEngineAutoMove.Word
        private(set) var asked = 0
        init(_ answer: SyncEngineAutoMove.Word) { self.answer = answer }
        func ask() async -> SyncEngineAutoMove.Word {
            asked += 1
            return answer
        }
    }

    private struct Offline: Error {}

    /// The tests' clock: `clock.now` moves when a test moves it.
    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    /// `imported`: whether the mirror has ended an import in this launch (it has, unless a test is about that).
    /// `account`: a sign-in state that changes while the launch runs.
    private func runner(look: Look = Look(.success(false)), bolt: Bool = true, signedIn: Bool = true,
                        asker: Asker = Asker(.go), clock: Clock = Clock(), left: Int? = 0,
                        imported: @escaping @MainActor () -> Bool = { true },
                        account: (@MainActor () -> Bool)? = nil,
                        logged: @escaping @MainActor (String) -> Void = { _ in },
                        move: @escaping @MainActor () async throws -> Void) -> SyncEngineAutoMove.Runner {
        let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                           mirrorRunning: { true }, signedIn: account ?? { signedIn }, caughtUp: { bolt },
                                           mirrorTried: imported, leftBehind: { left }, now: { clock.now }, log: logged,
                                           move: move)
        return SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: look, asker: asker)
    }

    /// Lets a runner's look, question and move run to their end, in the order the rules start them.
    private func settle(_ run: SyncEngineAutoMove.Runner) async {
        for _ in 0..<4 {
            await run.looking?.value
            await run.asking?.value
            await run.moving?.value
        }
    }

    // MARK: - On, and waiting for George's word

    /// 0.9.16: the move is in every build (George, 2026-11-18: "I also want it to force everyone to move over to the new
    /// sync engine"), and a build with it still starts no account until he has said so (R0, below).
    func testTheMoveIsOnAndWaitsForGeorgesWord() {
        XCTAssertTrue(SyncEngineSwitch.movesByItself, "0.9.16 ships the move made by the app itself")
        XCTAssertTrue(SyncEngineAutoMove.isOn(constant: SyncEngineSwitch.movesByItself, storeName: "HITList.store",
                                              isDebug: false, arguments: ["HITList"]))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.word = .notAsked }), .wait(.wordNotAsked))
        XCTAssertFalse(SyncEngineAutoMove.isOn(constant: false, storeName: "HITList.store",
                                               isDebug: true, arguments: ["HITList", "-syncEngineAutoMove", "YES"]),
                       "the Debug argument never reaches the real store")
        XCTAssertFalse(SyncEngineAutoMove.isOn(constant: false, storeName: store, isDebug: false,
                                               arguments: ["HITList", "-syncEngineAutoMove", "YES"]),
                       "nor a released build")
        XCTAssertTrue(SyncEngineAutoMove.isOn(constant: false, storeName: store, isDebug: true,
                                              arguments: ["HITList", "-syncEngineAutoMove", "YES"]),
                      "the rehearsal's way: a Debug side store that asks")
        // Brief 172's finding 10: a Debug build runs the move only where it is asked to. With the constant alone,
        // every agent's side store on the mirror and a Development build's own store followed the zones the
        // rehearsals left in iCloud's Development side.
        XCTAssertFalse(SyncEngineAutoMove.isOn(constant: true, storeName: store, isDebug: true, arguments: ["HITList"]))
        XCTAssertFalse(SyncEngineAutoMove.isOn(constant: true, storeName: "HITList-Development.store", isDebug: true,
                                               arguments: ["HITList"]))
        XCTAssertTrue(SyncEngineAutoMove.isOn(constant: true, storeName: store, isDebug: true,
                                              arguments: ["HITList", "-syncEngineAutoMove", "YES"]))
    }

    /// With the move off a launch makes nothing: nothing is decided, asked, looked for, made, read or written, and
    /// which engine a store opens on does not change, whatever the move's keys say.
    func testOff_aLaunchMakesNothing() {
        for engine in [SyncEngineBoard.Engine.mirror, .own] {
            for zone in [SyncEngineAutoMove.ZoneLook.notYet, .found, .absent, .unknown] {
                for bolt in [false, true] {
                    for word in [SyncEngineAutoMove.Word.notAsked, .go, .notYet] {
                        let facts = SyncEngineAutoMove.Facts(isOn: false, engine: engine, preferred: engine, caughtUp: bolt,
                                                             word: word, zone: zone)
                        XCTAssertEqual(SyncEngineAutoMove.decide(facts), .never(.off))
                        XCTAssertFalse(SyncEngineAutoMove.shouldLook(facts, sinceLastLook: nil))
                        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(facts, sinceLastAsk: nil))
                    }
                }
            }
        }
        // The launch's hook makes nothing.
        let container = ModelContainerFactory.preview()
        XCTAssertNil(SyncEngineAutoMove.Runner.start(container: container, isOn: false))
        // The launch's decision of the engine ignores every key of the move.
        func decided() -> SyncEngineBoard.Engine {
            SyncEngineSwitch.decide(storeName: store, isTesting: false, isDebug: false, arguments: ["HITList"], defaults: defaults)
        }
        XCTAssertEqual(decided(), .mirror)
        defaults.set(Date(), forKey: SyncEngineAutoMove.movedAtKey(store))
        defaults.set(true, forKey: SyncEngineAutoMove.stayKey(store))
        defaults.set("x", forKey: SyncEngineAutoMove.failureKey(store))
        XCTAssertEqual(decided(), .mirror, "only the preference moves a store")
        SyncEngineSwitch.setPreference(.own, storeName: store, defaults: defaults)
        XCTAssertEqual(decided(), .own)
    }

    // MARK: - R0 George's word

    /// The first device of an account starts only on George's word: no record, a paused one and no answer are all a no.
    func testR0_theFirstDeviceOfAnAccountWaitsForGeorgesWord() {
        for zone in [SyncEngineAutoMove.ZoneLook.absent, .unknown] {
            XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = zone; $0.word = .notAsked }), .wait(.wordNotAsked))
            XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = zone; $0.word = .notYet }), .wait(.notReleased))
            XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = zone; $0.word = .paused }), .wait(.paused))
            XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = zone; $0.word = .unknown }), .wait(.wordUnknown))
            XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = zone; $0.word = .go }), .move)
        }
        // Never asked where nothing could move anyway, nor where the word is not needed.
        XCTAssertTrue(SyncEngineAutoMove.shouldAsk(ready { $0.word = .notAsked }, sinceLastAsk: nil))
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.word = .notAsked; $0.zone = .notYet }, sinceLastAsk: nil), "the look comes first")
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.word = .notAsked; $0.zone = .found }, sinceLastAsk: nil), "a device that follows needs no word")
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.word = .notAsked; $0.signedIn = false }, sinceLastAsk: nil))
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.word = .notAsked; $0.engine = .own; $0.preferred = .own }, sinceLastAsk: nil))
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.word = .notAsked; $0.inMemory = true }, sinceLastAsk: nil))
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.word = .notAsked; $0.movedBefore = true }, sinceLastAsk: nil))
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.word = .go }, sinceLastAsk: 99_999), "a yes is not asked again")
    }

    /// Asked once, and again no sooner than half an hour while the answer was not yes (a Mac stays open for weeks):
    /// when the app comes forward or the mirror's state changes, never by a timer. Once it is yes the device moves.
    func testR0_theWordIsAskedOnceThenAgainNoSoonerThanHalfAnHour() async {
        let asker = Asker(.notYet)
        let look = Look(.success(false))
        let clock = Clock()
        var moves = 0
        let run = runner(look: look, asker: asker, clock: clock) { moves += 1 }
        XCTAssertEqual(run.evaluate(), .wait(.zoneNotLooked))
        await settle(run)
        XCTAssertEqual(look.asked, 1)
        XCTAssertEqual(asker.asked, 1)
        XCTAssertEqual(run.word, .notYet)
        for _ in 0..<5 { XCTAssertEqual(run.evaluate(), .wait(.notReleased)) }
        run.cameForward()
        await settle(run)
        XCTAssertEqual(asker.asked, 1, "not again within half an hour")
        XCTAssertEqual(look.asked, 1, "nor the look")
        clock.now.addTimeInterval(SyncEngineAutoMove.askAgainAfter + 1)
        asker.answer = .go
        run.cameForward()
        await settle(run)
        XCTAssertEqual(asker.asked, 2)
        XCTAssertEqual(look.asked, 2, "another of the account's devices may have moved meanwhile: looked again too")
        XCTAssertEqual(run.word, .go)
        XCTAssertEqual(moves, 1, "the word given: the device moves")
        clock.now.addTimeInterval(SyncEngineAutoMove.askAgainAfter + 1)
        run.cameForward()
        await settle(run)
        XCTAssertEqual(asker.asked, 2, "nothing is asked once the move is made")
    }

    /// Round 39, brief 201 (lose-data 3, runbook F2): a device that heard "go" and then waited for its mirror asks
    /// again before it moves, once that yes is older than half an hour, and a pause given meanwhile stops it. A yes
    /// heard within the half hour moves at once, as before; a move already written still finishes (nothing here
    /// reads the word once the preference is written).
    func testR0_aPauseReachesADeviceThatHeardGoAndStillWaitsForItsMirror() async {
        let clock = Clock()
        let asker = Asker(.go)
        var caughtUp = false
        var moves = 0
        let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                           mirrorRunning: { true }, signedIn: { true }, caughtUp: { caughtUp },
                                           mirrorTried: { true }, leftBehind: { 0 }, now: { clock.now }, log: { _ in },
                                           move: { moves += 1 })
        let run = SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: Look(.success(false)),
                                            asker: asker)
        run.evaluate()
        await settle(run)
        XCTAssertEqual(run.word, .go)
        XCTAssertEqual(asker.asked, 1)
        XCTAssertEqual(run.evaluate(), .wait(.mirrorBehind))
        // Two hours on, George pauses; then this device's mirror catches up.
        clock.now.addTimeInterval(2 * 3600)
        asker.answer = .paused
        caughtUp = true
        XCTAssertNotEqual(run.evaluate(), .move, "a yes two hours old is asked again before the device moves on it")
        await settle(run)
        XCTAssertEqual(asker.asked, 2)
        XCTAssertEqual(run.word, .paused)
        XCTAssertEqual(moves, 0, "the pause reached a device that had heard go")
        XCTAssertEqual(run.evaluate(), .wait(.paused))
        // The word given again: asked half an hour on, and the device moves.
        clock.now.addTimeInterval(SyncEngineAutoMove.askAgainAfter)
        asker.answer = .go
        run.cameForward()
        await settle(run)
        XCTAssertEqual(asker.asked, 3)
        XCTAssertEqual(moves, 1)

        // A yes heard ten minutes before the mirror catches up: moved on at once, not asked again.
        defaults.removeObject(forKey: SyncEngineAutoMove.movedAtKey(store))
        let soon = Asker(.go)
        var ready = false
        var movedSoon = 0
        let fresh = SyncEngineAutoMove.Runner(
            storeName: store, defaults: defaults,
            live: SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false }, mirrorRunning: { true },
                                          signedIn: { true }, caughtUp: { ready }, mirrorTried: { true }, leftBehind: { 0 },
                                          now: { clock.now }, log: { _ in }, move: { movedSoon += 1 }),
            look: Look(.success(false)), asker: soon)
        fresh.evaluate()
        await settle(fresh)
        clock.now.addTimeInterval(10 * 60)
        ready = true
        XCTAssertEqual(fresh.evaluate(), .move)
        await settle(fresh)
        XCTAssertEqual(soon.asked, 1)
        XCTAssertEqual(movedSoon, 1)
    }

    /// The rule itself: a yes older than half an hour is asked again before the move, and only then; a device that
    /// follows its account needs no word.
    func testR0_aStaleYesIsAskedAgainOnlyBeforeAMove() {
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.wordIsStale = true }), .wait(.wordStale))
        XCTAssertTrue(SyncEngineAutoMove.shouldAsk(ready { $0.wordIsStale = true }, sinceLastAsk: SyncEngineAutoMove.askAgainAfter))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.wordIsStale = true; $0.zone = .found }), .move,
                       "a device that follows its account needs no word")
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.wordIsStale = true; $0.zone = .unknown }), .wait(.wordStale))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.wordIsStale = true; $0.caughtUp = false }), .wait(.mirrorBehind),
                       "still behind: patience counts as before, and nothing is asked until the move would be made")
        XCTAssertFalse(SyncEngineAutoMove.shouldAsk(ready { $0.wordIsStale = true; $0.caughtUp = false }, sinceLastAsk: 99_999))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready()), .move, "a fresh yes moves")
    }

    /// Brief 201's first review (finding 3; its own test, kept under its name): a yes's age is read from the wall clock,
    /// so a clock set back after the yes would keep it fresh for as long as it was set back, and a pause given
    /// meanwhile would not be heard. An age below zero is stale too.
    func testREV201_aClockSetBackKeepsAnOldYesFreshAndThePauseIsMissed() async {
        let clock = Clock()
        let asker = Asker(.go)
        var caughtUp = false
        var moves = 0
        let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                           mirrorRunning: { true }, signedIn: { true }, caughtUp: { caughtUp },
                                           mirrorTried: { true }, leftBehind: { 0 }, now: { clock.now }, log: { _ in },
                                           move: { moves += 1 })
        let run = SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: Look(.success(false)),
                                            asker: asker)
        run.evaluate()
        await settle(run)
        XCTAssertEqual(run.word, .go)
        // Two hours pass for the person; the device's clock reads an hour earlier than when it heard the yes.
        clock.now.addTimeInterval(-3600)
        asker.answer = .paused
        caughtUp = true
        run.evaluate()
        await settle(run)
        XCTAssertEqual(moves, 0, "an old yes is asked again whatever the wall clock says, and the pause is heard")
        XCTAssertEqual(run.word, .paused)
        XCTAssertTrue(SyncEngineAutoMove.isStale(age: -1))
        XCTAssertFalse(SyncEngineAutoMove.isStale(age: 0))
        // What is left, as its comment says (brief 201, round 2b): a clock set back by less than the yes's age makes the
        // yes look younger, and it can then stand past the half hour by that much.
        XCTAssertFalse(SyncEngineAutoMove.isStale(age: (SyncEngineAutoMove.askAgainAfter + 600) - 900),
                       "a yes 40 minutes old, the clock set back 15 minutes: 25 minutes by the clock, not asked again")
        XCTAssertFalse(SyncEngineAutoMove.isStale(age: SyncEngineAutoMove.askAgainAfter - 1))
        XCTAssertTrue(SyncEngineAutoMove.isStale(age: SyncEngineAutoMove.askAgainAfter))
    }

    /// Brief 201's first review (finding 6): a device whose move stopped because the copy kept before the new sync
    /// couldn't be saved said "once it's up to date" while it was up to date. Its waiting line now says why it waits
    /// and what to do, in the launch whose try failed (brief 201, round 2b: not at the next, which tries again itself),
    /// and the words go once a move is made.
    func testR2_aDeviceThatCouldNotKeepItsCopySaysWhyItWaits() async {
        let other = runner(look: Look(.success(true))) { throw CocoaError(.fileWriteUnknown) }
        other.evaluate()
        await settle(other)
        XCTAssertEqual(other.line, SyncEngineAutoMove.backupWaitingLine,
                       "the backup failed (brief 201's second review: any failed try says so)")
        let failing = runner(look: Look(.success(true))) { throw SyncEngine.KeptCopyNotWritten() }
        failing.evaluate()
        await settle(failing)
        let line = failing.line ?? ""
        XCTAssertTrue(line.hasPrefix("Waiting to join the new sync"), line)
        XCTAssertTrue(line.contains("couldn't save a copy of your tasks"), line)
        XCTAssertFalse(line.contains("Free some space"), "a guess: the copy's own error is not known (brief 201, round 2b)")
        XCTAssertTrue(line.contains("If this keeps happening, send the sync log."), line)
        XCTAssertTrue(line.hasSuffix("Until then, what you change here doesn't reach your devices on the new sync."), line)
        // The next launch has not tried yet (its mirror behind here): the usual words, which are true of it now.
        let next = runner(look: Look(.success(true)), bolt: false) {}
        next.evaluate()
        await settle(next)
        XCTAssertEqual(next.line, SyncEngineAutoMove.waitingToJoinLine,
                       "a failed try is said only in the launch in which it failed (brief 201, round 2b)")
        // A move that is made puts the words away.
        let moving = runner(look: Look(.success(true))) {}
        moving.evaluate()
        await settle(moving)
        XCTAssertEqual(moving.line, SyncEngineAutoMove.waitingToJoinLine)
    }

    /// Round 39, brief 201 (lose-data 5): the line a waiting device shows says what waiting costs.
    func testR2_theWaitingLineSaysWhatWaitingCosts() {
        let line = SyncEngineAutoMove.line(zone: .found, moved: false) ?? ""
        XCTAssertTrue(line.hasPrefix("Waiting to join the new sync: HITList moves this device once it's up to date."), line)
        // Brief 201's second review: a third device still on the earlier sync does see it; the devices on the new sync don't.
        XCTAssertTrue(line.hasSuffix("Until then, what you change here doesn't reach your devices on the new sync."), line)
    }

    /// Round 39, brief 201 (lose-data 6): the log line of a move made because the mirror never caught up names how
    /// many records stay in the earlier sync's zone, or says that nobody knows when no comparison ran (it used to say
    /// nothing then, which read as none).
    func testR1_aMoveAfterSevenDaysNamesWhatStaysBehindOrSaysItIsNotKnown() async {
        XCTAssertTrue(SyncEngineAutoMove.patienceLine(leftBehind: 4).contains("; 4 record(s) that only the earlier sync's iCloud holds stay there"))
        XCTAssertTrue(SyncEngineAutoMove.patienceLine(leftBehind: 0).contains("; 0 record(s)"))
        let unknown = SyncEngineAutoMove.patienceLine(leftBehind: nil)
        XCTAssertTrue(unknown.hasPrefix("The earlier sync has not caught up in 7 days: moving with what this device holds"), unknown)
        XCTAssertTrue(unknown.contains("is not known"), unknown)
        XCTAssertTrue(unknown.hasSuffix("(kept, not deleted)"), unknown)
        // Through the runner: patience run out, no comparison believed in this launch.
        defaults.set(Date(timeIntervalSince1970: 1_000_000_000), forKey: SyncEngineAutoMove.readySinceKey(store))
        defaults.set(5, forKey: SyncEngineAutoMove.readyLaunchesKey(store))
        var lines: [String] = []
        var moves = 0
        let run = runner(bolt: false, left: nil, logged: { lines.append($0) }) { moves += 1 }
        run.evaluate()
        await settle(run)
        XCTAssertEqual(moves, 1)
        XCTAssertTrue(lines.contains(unknown), "\(lines)")
    }

    /// A pause stops the accounts that have not started.
    func testR0_aPauseStopsAnAccountThatHasNotStarted() async {
        let asker = Asker(.paused)
        var moves = 0
        let run = runner(asker: asker) { moves += 1 }
        run.evaluate()
        await settle(run)
        XCTAssertEqual(run.evaluate(), .wait(.paused))
        XCTAssertEqual(moves, 0)
    }

    // MARK: - R1 When

    func testR1_movesOnTheMirrorOnlyOnceTheMirrorHasCaughtUp() {
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.caughtUp = false }), .wait(.mirrorBehind))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready()), .move)
        // Caught up: the bolt filled, or a believed comparison that found only what this device holds and iCloud's
        // earlier copy lacks or holds older (the engine sends that itself). Never while iCloud holds something this
        // device has not taken, nor while the mirror is still syncing, retrying, offline or in error.
        typealias Item = SyncRecordCheck.Item
        func difference(_ kinds: [SyncComparison.Difference.Kind]) -> SyncRecordCheck.Difference {
            SyncRecordCheck.Difference(items: Set(kinds.map { Item(kind: $0, entity: "TaskItem", id: UUID()) }))
        }
        XCTAssertTrue(SyncEngineAutoMove.caughtUp(.synced(Date()), difference: nil))
        XCTAssertTrue(SyncEngineAutoMove.caughtUp(.differs("2 differ", stuck: true), difference: difference([.onlyHere, .newerHere])))
        XCTAssertFalse(SyncEngineAutoMove.caughtUp(.differs("1 differs", stuck: false), difference: difference([.onlyThere])),
                       "a record only iCloud holds would be left behind")
        XCTAssertFalse(SyncEngineAutoMove.caughtUp(.differs("2 differ", stuck: true), difference: difference([.onlyHere, .newerThere])))
        XCTAssertFalse(SyncEngineAutoMove.caughtUp(.differs("?", stuck: false), difference: nil), "a difference nobody can name")
        XCTAssertFalse(SyncEngineAutoMove.caughtUp(.syncing, difference: nil))
        XCTAssertFalse(SyncEngineAutoMove.caughtUp(.offline, difference: nil))
        XCTAssertFalse(SyncEngineAutoMove.caughtUp(.error("x", Date()), difference: nil))
        XCTAssertEqual(SyncEngineAutoMove.leftBehind(difference([.onlyThere, .newerThere, .onlyHere])), 2)
        XCTAssertEqual(SyncEngineAutoMove.leftBehind(nil), 0)
    }

    /// A device whose mirror never catches up is not left on it alone for good: seven days and three launches after
    /// it was first ready, it moves with what it holds, and the log says what stays in the earlier sync's zone.
    func testR1_aDeviceWhoseMirrorNeverCatchesUpMovesAfterSevenDaysAndThreeLaunches() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let week = SyncEngineAutoMove.patience
        XCTAssertFalse(SyncEngineAutoMove.waitedLongEnough(readySince: nil, launches: 9, now: start))
        XCTAssertFalse(SyncEngineAutoMove.waitedLongEnough(readySince: start, launches: 3, now: start.addingTimeInterval(week - 1)))
        XCTAssertFalse(SyncEngineAutoMove.waitedLongEnough(readySince: start, launches: 2, now: start.addingTimeInterval(week + 1)))
        XCTAssertTrue(SyncEngineAutoMove.waitedLongEnough(readySince: start, launches: 3, now: start.addingTimeInterval(week)))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready {
            $0.caughtUp = false; $0.waitedLongEnough = true; $0.mirrorTriedThisLaunch = true
        }), .move)
        // Brief 172's finding 5: every launch is behind at its start. Patience never runs out before the mirror has
        // ended an import in the launch at hand.
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.caughtUp = false; $0.waitedLongEnough = true }), .wait(.mirrorBehind))

        // Three launches over eight days, the mirror behind each time: the third moves, and says why.
        let clock = Clock()
        var moves = 0
        var lines: [String] = []
        func launch() async {
            var imported = false
            let run = runner(bolt: false, clock: clock, left: 4, imported: { imported }, logged: { lines.append($0) }) { moves += 1 }
            let launches = defaults.integer(forKey: SyncEngineAutoMove.readyLaunchesKey(store))
            run.evaluate()
            await settle(run)
            run.evaluate()
            await settle(run)
            XCTAssertEqual(moves, 0, "never before this launch's mirror has had its chance")
            XCTAssertEqual(defaults.integer(forKey: SyncEngineAutoMove.readyLaunchesKey(store)), launches,
                           "a launch counts once the mirror has tried in it, not at its start")
            imported = true
            for _ in 0..<3 { run.evaluate() } // the mirror's state changing: counted once per launch
            await settle(run)
        }
        await launch()
        XCTAssertEqual(defaults.integer(forKey: SyncEngineAutoMove.readyLaunchesKey(store)), 1)
        XCTAssertNotNil(defaults.object(forKey: SyncEngineAutoMove.readySinceKey(store)))
        clock.now.addTimeInterval(4 * 86_400)
        await launch()
        XCTAssertEqual(moves, 0)
        clock.now.addTimeInterval(4 * 86_400)
        await launch()
        XCTAssertEqual(moves, 1, "the third launch, eight days on: it moves at the mirror's next change")
        XCTAssertTrue(lines.contains { $0.contains("has not caught up") && $0.contains("4 record(s)") && $0.contains("kept, not deleted") }, "\(lines)")
        XCTAssertNil(defaults.object(forKey: SyncEngineAutoMove.readySinceKey(store)), "the count is put away with the move")
    }

    /// Brief 172's finding 4. "Cancel the move" on a move that waits is the person's word, as a move back is: the
    /// app never makes that move again by itself (it did, at the mirror's next change).
    func testR4_aCancelledMoveIsNeverMadeAgainByTheApp() async throws {
        let container = ModelContainerFactory.preview()
        var moves = 0
        let run = runner { moves += 1 }
        SyncEngineSwitch.setPreference(.own, storeName: store, defaults: defaults) // moved by hand, waiting
        XCTAssertEqual(run.evaluate(), .never(.moveWaiting))
        await settle(run)
        // Cancel: a move to the engine this launch runs.
        try await SyncEngine.move(to: .mirror, container: container, storeName: store, defaults: defaults, current: .mirror,
                                  backUp: { _ in nil }, relaunch: false)
        XCTAssertEqual(SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults), .mirror)
        XCTAssertEqual(run.evaluate(), .never(.movedBefore))
        await settle(run)
        XCTAssertEqual(moves, 0, "the person's Cancel stands")
        XCTAssertFalse(run.tried)
        // And at every later launch.
        let later = runner { moves += 1 }
        later.evaluate()
        await settle(later)
        XCTAssertEqual(moves, 0)
    }

    /// Brief 172: a sign-out and a sign-in in one launch (a Mac left open). The zone that was found, and the word,
    /// were the earlier account's: both are asked again, and the new account does not follow the old one's zone.
    func testR2_anotherAccountsAnswersAreForgottenWhenTheAccountChanges() async {
        var signedIn = true
        var moves = 0
        let look = Look(.success(true)), asker = Asker(.notYet)
        let run = runner(look: look, bolt: false, asker: asker, account: { signedIn }) { moves += 1 }
        run.evaluate()
        await settle(run)
        XCTAssertEqual(run.zone, .found)
        signedIn = false
        XCTAssertEqual(run.evaluate(), .wait(.signedOut))
        XCTAssertEqual(run.zone, .notYet, "what was found belonged to the account that left")
        XCTAssertEqual(run.word, .notAsked)
        look.answer = .success(false)
        signedIn = true
        run.evaluate()
        await settle(run)
        XCTAssertEqual(run.zone, .absent, "looked again for the account that came")
        XCTAssertEqual(look.asked, 2)
        XCTAssertEqual(run.evaluate(), .wait(.notReleased))
        XCTAssertEqual(moves, 0)
    }

    func testR1_neverOnTheEngineNorWhileAMoveWaitsNorByArgument() {
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.engine = .own; $0.preferred = .own }), .never(.onEngine))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.engine = .own }), .never(.onEngine), "a move back waiting")
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.preferred = .own }), .never(.moveWaiting))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.byArgument = true }), .never(.argument))
    }

    func testR1_neverOnTheInMemoryFallbackNorWithoutTheMirror() {
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.inMemory = true }), .never(.inMemory))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.mirrorRunning = false }), .never(.mirrorOff))
        XCTAssertFalse(SyncEngineAutoMove.shouldLook(ready { $0.inMemory = true; $0.zone = .notYet }, sinceLastLook: nil))
    }

    func testR1_neverWhileSignedOutNorWhileAResetWaits() {
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.signedIn = false }), .wait(.signedOut))
        XCTAssertFalse(SyncEngineAutoMove.shouldLook(ready { $0.signedIn = false; $0.zone = .notYet }, sinceLastLook: nil), "no look while signed out")
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.resetWaiting = true }), .wait(.resetWaiting))
    }

    func testR1_neverTwice_movedByItselfBeforeOrMovedBackByHand() async throws {
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.movedBefore = true }), .never(.movedBefore))
        defaults.set(Date(), forKey: SyncEngineAutoMove.movedAtKey(store))
        XCTAssertTrue(SyncEngineAutoMove.movedBefore(store: store, defaults: defaults))
        defaults.removeObject(forKey: SyncEngineAutoMove.movedAtKey(store))
        XCTAssertFalse(SyncEngineAutoMove.movedBefore(store: store, defaults: defaults))
        // A move back by hand is the person's word: never moved by itself again.
        let container = ModelContainerFactory.preview()
        SyncEngineSwitch.setPreference(.own, storeName: store, defaults: defaults)
        try await SyncEngine.move(to: .mirror, container: container, storeName: store, defaults: defaults, current: .own,
                                  backUp: { _ in nil }, relaunch: false)
        XCTAssertTrue(SyncEngineAutoMove.movedBefore(store: store, defaults: defaults))
        // And within one launch, one try.
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.triedThisLaunch = true }), .never(.triedThisLaunch))
    }

    /// The move is the hand move's own steps: a backup that succeeded, the preference written, no relaunch, and
    /// **never a fresh copy**: the device keeps its store and merges. A backup that fails moves nothing. Rows that
    /// share an id are left as they are on the mirror (round 39, brief 201): the engine merges them at its start.
    func testR1_aBackupThatSucceededComesFirstAndTheStoreIsKept() async throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let a = TaskItem(title: "a"), b = TaskItem(title: "b")
        b.id = a.id
        context.insert(a); context.insert(b)
        try context.save()
        var backups = 0
        let failing = runner {
            try await SyncEngine.move(to: .own, container: container, storeName: self.store, defaults: self.defaults,
                                      current: .mirror, backUp: { _ in throw CocoaError(.fileWriteNoPermission) }, relaunch: false)
        }
        failing.evaluate()
        await settle(failing)
        XCTAssertEqual(SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults), .mirror, "no backup, no move")
        XCTAssertFalse(SyncEngineAutoMove.movedByItself(store: store, defaults: defaults))
        let moving = runner {
            try await SyncEngine.move(to: .own, container: container, storeName: self.store, defaults: self.defaults,
                                      current: .mirror, backUp: { _ in backups += 1; return nil }, relaunch: false)
        }
        XCTAssertEqual(moving.evaluate(), .wait(.zoneNotLooked), "the look is waited for")
        await settle(moving)
        XCTAssertEqual(backups, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 2,
                       "rows that share an id are never merged on the mirror, the move's own context included")
        XCTAssertEqual(SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults), .own, "takes effect at the next launch")
        XCTAssertTrue(SyncEngineAutoMove.movedByItself(store: store, defaults: defaults))
        XCTAssertNil(ModelContainerFactory.requestedReset(in: defaults), "the store is never set aside by this move")
        XCTAssertEqual(moving.line, SyncEngineAutoMove.line(zone: .absent, moved: true))
    }

    func testR1_aFailedMoveIsLoggedAndTriedAtALaterLaunchNotInALoop() async {
        var lines: [String] = []
        var tries = 0
        let first = runner(logged: { lines.append($0) }) { tries += 1; throw CocoaError(.fileWriteOutOfSpace) }
        first.evaluate()
        await settle(first)
        XCTAssertEqual(tries, 1)
        XCTAssertTrue(lines.contains { $0.contains("didn't happen") && $0.contains("next launch") }, "\(lines)")
        XCTAssertNotNil(defaults.string(forKey: SyncEngineAutoMove.failureKey(store)))
        // The mirror's state changes again and again: no second try this launch.
        for _ in 0..<5 { XCTAssertEqual(first.evaluate(), .never(.triedThisLaunch)) }
        XCTAssertEqual(tries, 1)
        // The next launch tries again.
        let second = runner { tries += 1 }
        second.evaluate()
        await settle(second)
        XCTAssertEqual(tries, 2)
        XCTAssertNil(defaults.string(forKey: SyncEngineAutoMove.failureKey(store)))
    }

    // MARK: - R2 A device follows its own account

    func testR2_theLookComesFirstAndIsWaitedFor() async {
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = .notYet }), .wait(.zoneNotLooked))
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = .notYet; $0.word = .notAsked }), .wait(.zoneNotLooked))
        XCTAssertTrue(SyncEngineAutoMove.shouldLook(ready { $0.zone = .notYet; $0.caughtUp = false }, sinceLastLook: nil))
        XCTAssertFalse(SyncEngineAutoMove.shouldLook(ready { $0.zone = .notYet; $0.engine = .own; $0.preferred = .own }, sinceLastLook: nil))
        let look = Look(.success(false))
        var moves = 0
        let run = runner(look: look, bolt: false) { moves += 1 }
        run.evaluate()
        run.evaluate()
        await settle(run)
        for _ in 0..<3 { run.evaluate() }
        XCTAssertEqual(look.asked, 1, "one CloudKit call while nothing changes")
        XCTAssertEqual(run.zone, .absent)
        XCTAssertEqual(moves, 0, "the mirror has not caught up")
    }

    /// Another device of this account has moved: this one follows as soon as it has caught up, **whatever George's
    /// word says now**. A pause, or a word not yet given, must never leave one person's devices on two syncs.
    func testR2_aDeviceFollowsItsAccountWhateverTheWordSays() async {
        for word in [SyncEngineAutoMove.Word.notAsked, .notYet, .paused, .unknown, .go] {
            XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = .found; $0.word = word }), .move, "\(word)")
            XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = .found; $0.word = word; $0.caughtUp = false }), .wait(.mirrorBehind))
        }
        let asker = Asker(.paused)
        var moves = 0
        let run = runner(look: Look(.success(true)), asker: asker) { moves += 1 }
        run.evaluate()
        await settle(run)
        XCTAssertEqual(moves, 1)
        XCTAssertEqual(asker.asked, 0, "the word is not even asked for")
    }

    func testR2_theZoneFoundSaysThisDeviceIsWaitingToJoin() async {
        let run = runner(look: Look(.success(true)), bolt: false) { }
        run.evaluate()
        await settle(run)
        XCTAssertEqual(run.zone, .found)
        XCTAssertEqual(run.line, SyncEngineAutoMove.line(zone: .found, moved: false))
        XCTAssertTrue(run.line?.contains("Waiting to join the new sync") == true)
        XCTAssertNil(SyncEngineAutoMove.line(zone: .absent, moved: false), "nothing to say otherwise")
    }

    func testR2_theMovedDeviceSaysTheOtherDevicesNeedTheUpdate() {
        XCTAssertTrue(SyncEngineAutoMove.otherDevicesNote.contains("other devices"))
        XCTAssertFalse(SyncEngineAutoMove.movedByItself(store: store, defaults: defaults))
        defaults.set(Date(), forKey: SyncEngineAutoMove.movedAtKey(store))
        XCTAssertTrue(SyncEngineAutoMove.movedByItself(store: store, defaults: defaults))
    }

    /// A look that fails is known as nothing: the device is treated as the first of its account, and waits for the word.
    func testR2_aLookThatFailsIsKnownAsNothing() async {
        var moves = 0
        let waiting = runner(look: Look(.failure(Offline())), asker: Asker(.notYet)) { moves += 1 }
        waiting.evaluate()
        await settle(waiting)
        XCTAssertEqual(waiting.zone, .unknown)
        XCTAssertEqual(moves, 0)
        XCTAssertEqual(SyncEngineAutoMove.decide(ready { $0.zone = .unknown }), .move, "with the word it moves, and merges")
    }

    /// The hidden group says what George's word is now, in a word a person reads at once.
    func testR4_theHiddenGroupSaysWhatTheWordIs() {
        XCTAssertEqual(SyncEngineWords.everyoneValue(.go), "Moving by themselves")
        // Round 39, brief 201: "not yet" is also a record for a later build; it was "you have not given the word".
        XCTAssertEqual(SyncEngineWords.everyoneValue(.notYet), "Not moving yet: you have not given the word for this build")
        XCTAssertEqual(SyncEngineWords.everyoneValue(.paused), "Paused")
        XCTAssertEqual(SyncEngineWords.everyoneValue(.unknown), "Couldn't ask iCloud")
        XCTAssertEqual(SyncEngineWords.everyoneValue(.notAsked), "Asking iCloud…")
    }

    /// Brief 172's table: the rules' tests call `evaluate` themselves, so the lines that make the app call it (the
    /// start at launch, the watch on the mirror's marks, the app coming forward, the finish and the check) could be
    /// deleted with every test green. This reads them in the sources.
    func testTheAppCallsTheRulesAtLaunchOnTheMirrorsChangesAndWhenItComesForward() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let app = try? String(contentsOf: root.appending(path: "HITList/HITListApp.swift"), encoding: .utf8),
              let move = try? String(contentsOf: root.appending(path: "HITList/Services/SyncEngine/SyncEngineAutoMove.swift"), encoding: .utf8)
        else { throw XCTSkip("the sources are out of this process's reach") }
        for line in ["SyncEngineAutoMove.Runner.start(container: container)", "SyncEngineMoveFinish.install(container: container)",
                     "SyncEngineMoveCheck.startIfDue()", "SyncEngineAutoMove.Runner.shared?.cameForward()"] {
            XCTAssertTrue(app.contains(line), "HITListApp no longer has: \(line)")
        }
        for line in ["evaluate()\n            watchMirror()", "_ = CloudSyncMonitor.shared.state", "_ = CloudSyncMonitor.shared.accountStatus",
                     "_ = CloudSyncMonitor.shared.recordDifference", "self.evaluate()\n                    self.watchMirror()",
                     "SyncEngineMoveFinish.moveWritten()", "relaunch: false"] {
            XCTAssertTrue(move.contains(line), "SyncEngineAutoMove no longer has: \(line)")
        }
    }

    /// The app coming forward asks again (no sooner than half an hour), and never after this launch's try.
    func testComingForwardAsksAgainAndNeverAfterTheTry() async {
        let clock = Clock()
        let asker = Asker(.notYet)
        var moves = 0
        let run = runner(asker: asker, clock: clock) { moves += 1 }
        run.begin()
        await settle(run)
        XCTAssertEqual(asker.asked, 1)
        run.cameForward()
        await settle(run)
        XCTAssertEqual(asker.asked, 1, "not within half an hour")
        clock.now.addTimeInterval(SyncEngineAutoMove.askAgainAfter)
        asker.answer = .go
        run.cameForward()
        await settle(run)
        XCTAssertEqual(asker.asked, 2)
        XCTAssertEqual(moves, 1, "George's word came meanwhile")
        clock.now.addTimeInterval(SyncEngineAutoMove.askAgainAfter)
        run.cameForward()
        await settle(run)
        XCTAssertEqual(asker.asked, 2, "one try per launch: nothing is asked after it")
        XCTAssertEqual(moves, 1)
    }

    #if os(macOS)
    /// Round 39, brief 201 (runbook F3): on a Mac the scene stays "active" when the app is left, so coming back never
    /// reached the runner through the scene hook. The app's own activation does, with the same half-hour floor: a Mac
    /// left open for days hears George's word when the person next comes back to it.
    func testOnTheMacTheAppsOwnActivationAsksAgainNoSoonerThanHalfAnHour() async throws {
        let center = NotificationCenter()
        let clock = Clock()
        let asker = Asker(.notYet)
        var moves = 0
        let run = runner(asker: asker, clock: clock) { moves += 1 }
        run.begin()
        run.listenForActivation(center: center)
        run.listenForActivation(center: center) // once: a second call adds no second listener
        await settle(run)
        XCTAssertEqual(asker.asked, 1)
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(for: .milliseconds(100))
        await settle(run)
        XCTAssertEqual(asker.asked, 1, "not again within half an hour")
        clock.now.addTimeInterval(SyncEngineAutoMove.askAgainAfter)
        asker.answer = .go
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        for _ in 0..<100 where asker.asked < 2 { try await Task.sleep(for: .milliseconds(20)) }
        await settle(run)
        XCTAssertEqual(asker.asked, 2, "the person came back to the Mac half an hour on: asked again")
        XCTAssertEqual(moves, 1, "and the word given meanwhile moves it")
        // The launch wires it (the rules' tests call it themselves).
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "HITList/Services/SyncEngine/SyncEngineAutoMove.swift")
        guard let text = try? String(contentsOf: source, encoding: .utf8) else { throw XCTSkip("the sources are out of reach") }
        XCTAssertTrue(text.contains("runner.begin()\n            runner.listenForActivation()"))
        XCTAssertTrue(text.contains("NSApplication.didBecomeActiveNotification"))
    }
    #endif

    /// The words of a move that waits say what is true since the app finishes it itself: nothing to quit, nothing
    /// to swipe away (brief 172's finding 9).
    func testR4_aWaitingMovesWordsSayTheAppFinishesIt() {
        for words in [SyncEngineAutoMove.movingLine, SyncEngineWords.waitingNote(.own), SyncEngineWords.moveNote(to: .own),
                      SyncEngineAutoMove.line(zone: .absent, moved: true) ?? ""] {
            XCTAssertFalse(words.localizedCaseInsensitiveContains("swipe"), words)
            XCTAssertFalse(words.localizedCaseInsensitiveContains("quit"), words)
            XCTAssertFalse(words.contains("next time it opens"), words)
        }
        XCTAssertTrue(SyncEngineAutoMove.movingLine.hasSuffix("Nothing to do."))
        XCTAssertTrue(SyncEngineWords.waitingNote(.mirror).contains("the earlier sync"))
    }

    /// The rows that act show only where the group was revealed by hand (or a Debug side store, or a move that waits
    /// to be cancelled): a tester whose device moved by itself sees what happened, and no row that moves it back alone.
    func testR4_onlyARevealedGroupShowsTheRowsThatAct() {
        XCTAssertFalse(SyncEngineSwitchRows.showsTheSwitch(revealed: false, isDebugSideStore: false))
        XCTAssertTrue(SyncEngineSwitchRows.showsTheSwitch(revealed: true, isDebugSideStore: false))
        XCTAssertTrue(SyncEngineSwitchRows.showsTheSwitch(revealed: false, isDebugSideStore: true))
        XCTAssertTrue(SyncEngineSwitchRows.showsTheSwitch(revealed: false, isDebugSideStore: false, waiting: true))
        // Round 35: a moved device that was never revealed shows none of the rows; what happened is said in the
        // Sync group (`AutoMoveRows`).
        XCTAssertFalse(Troubleshooting.isShown(revealed: false, isDebugSideStore: false))
    }

    // MARK: - The hand move's fresh copy (the way back only)

    /// Finding (round 33): a waiting move back that took a fresh copy, taken back, left the store to be set aside at
    /// the next launch.
    func testFinding_aWaitingFreshCopyTakenBackIsTakenBackWhole() async throws {
        let container = ModelContainerFactory.preview()
        SyncEngineSwitch.setPreference(.own, storeName: store, defaults: defaults)
        try await SyncEngine.move(to: .mirror, container: container, storeName: store, defaults: defaults, current: .own,
                                  freshCopy: true, backUp: { _ in nil }, relaunch: false)
        XCTAssertEqual(ModelContainerFactory.requestedReset(in: defaults), store)
        // "Cancel the move": back to the engine this launch runs.
        try await SyncEngine.move(to: .own, container: container, storeName: store, defaults: defaults, current: .own,
                                  backUp: { _ in nil }, relaunch: false)
        XCTAssertEqual(SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults), .own)
        XCTAssertNil(ModelContainerFactory.requestedReset(in: defaults), "nothing is set aside on the engine it never left")
    }
}

// MARK: - Brief 201's second review

/// The second reviewer's own tests of brief 201 (`round-39/201/rev201b-reviewer-tests.patch`), taken whole: the first
/// as written, the second changed with its finding's mend (it pinned the untrue line).
@MainActor
final class Review201bAutoMoveTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let store = "HITList-r201b.store"

    override func setUp() async throws {
        suite = "Review201bAutoMoveTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
    }

    /// A question whose answer can be held back, as a slow network holds it.
    private final class SlowAsker: SyncEngineWordAsking, @unchecked Sendable {
        private let lock = NSLock()
        private var _answer: SyncEngineAutoMove.Word
        private var _asked = 0
        private var _holds = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        init(_ answer: SyncEngineAutoMove.Word) { _answer = answer }
        var answer: SyncEngineAutoMove.Word {
            get { lock.withLock { _answer } }
            set { lock.withLock { _answer = newValue } }
        }
        var holds: Bool {
            get { lock.withLock { _holds } }
            set { lock.withLock { _holds = newValue } }
        }
        var asked: Int { lock.withLock { _asked } }
        var inFlight: Int { lock.withLock { waiting.count } }
        func ask() async -> SyncEngineAutoMove.Word {
            let hold = lock.withLock { () -> Bool in _asked += 1; return _holds }
            if hold { await withCheckedContinuation { c in lock.withLock { waiting.append(c) } } }
            return answer
        }
        func release() {
            let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in let w = waiting; waiting = []; return w }
            all.forEach { $0.resume() }
        }
    }

    private struct NoZone: SyncEngineZoneLooking { func zoneExists() async throws -> Bool { false } }
    private struct Zone: SyncEngineZoneLooking { func zoneExists() async throws -> Bool { true } }
    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    private func settle(_ run: SyncEngineAutoMove.Runner) async {
        for _ in 0..<4 {
            await run.looking?.value
            await run.asking?.value
            await run.moving?.value
        }
    }

    /// Brief 201's second review (finding 3): the first device of an account whose try to move failed said nothing; a
    /// device waiting to join said "once it's up to date". Both now say the move did not happen and why, for the copy
    /// and for the backup, until a try moves.
    func testAFailedTryIsSaidOnTheFirstDeviceAndOnOneWaitingToJoin() async throws {
        for (zone, error, expected) in [
            (false, SyncEngine.KeptCopyNotWritten() as Error, SyncEngineAutoMove.keptCopyFailedLine),
            (false, CocoaError(.fileWriteUnknown) as Error, SyncEngineAutoMove.backupFailedLine),
            (false, CocoaError(.fileWriteOutOfSpace) as Error, SyncEngineAutoMove.diskFullFailedLine),
            (true, SyncEngine.KeptCopyNotWritten() as Error, SyncEngineAutoMove.keptCopyWaitingLine),
            (true, CocoaError(.fileWriteUnknown) as Error, SyncEngineAutoMove.backupWaitingLine),
            (true, CocoaError(.fileWriteOutOfSpace) as Error, SyncEngineAutoMove.diskFullWaitingLine),
        ] {
            let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                               mirrorRunning: { true }, signedIn: { true }, caughtUp: { true },
                                               mirrorTried: { true }, leftBehind: { 0 }, now: { Date() }, log: { _ in },
                                               move: { throw error })
            let look: SyncEngineZoneLooking = zone ? Zone() : NoZone()
            let run = SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: look,
                                                asker: SlowAsker(.go))
            run.evaluate()
            await settle(run)
            XCTAssertEqual(run.line, expected, "zone \(zone), \(error)")
        }
        XCTAssertNil(SyncEngineAutoMove.line(zone: .absent, moved: false), "nothing failed: nothing to say on the first device")
        // "Free some space" only where the error itself says the disk is full (brief 201, round 2b: on this file
        // system a copy is a clone, and a full disk is the least likely cause of a failed one).
        for words in [SyncEngineAutoMove.keptCopyFailedLine, SyncEngineAutoMove.backupFailedLine,
                      SyncEngineAutoMove.keptCopyWaitingLine, SyncEngineAutoMove.backupWaitingLine] {
            XCTAssertFalse(words.contains("Free some space"), words)
            XCTAssertTrue(words.contains("If this keeps happening, send the sync log."), words)
        }
        for words in [SyncEngineAutoMove.diskFullFailedLine, SyncEngineAutoMove.diskFullWaitingLine] {
            XCTAssertTrue(words.contains("Free some space"), words)
        }
        XCTAssertTrue(SyncEngineAutoMove.isDiskFull(CocoaError(.fileWriteOutOfSpace)))
        XCTAssertTrue(SyncEngineAutoMove.isDiskFull(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
        XCTAssertTrue(SyncEngineAutoMove.isDiskFull(NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue,
                                                            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain,
                                                                                                     code: Int(ENOSPC))])),
                      "said by the error beneath")
        XCTAssertFalse(SyncEngineAutoMove.isDiskFull(CocoaError(.fileWriteUnknown)))
        XCTAssertFalse(SyncEngineAutoMove.isDiskFull(SyncEngine.KeptCopyNotWritten()))
        for words in [SyncEngineAutoMove.keptCopyFailedLine, SyncEngineAutoMove.backupFailedLine,
                      SyncEngineAutoMove.diskFullFailedLine, SyncEngineAutoMove.keptCopyWaitingLine,
                      SyncEngineAutoMove.backupWaitingLine, SyncEngineAutoMove.diskFullWaitingLine] {
            XCTAssertTrue(words.localizedCaseInsensitiveContains("tries again the next time it opens"), words)
            for word in ["CloudKit", "engine", "zone", "mirror", "up to date"] {
                XCTAssertFalse(words.localizedCaseInsensitiveContains(word), "\(words): \(word)")
            }
        }
        XCTAssertEqual(SyncEngineAutoMove.sentence("saved."), "saved.")
        XCTAssertEqual(SyncEngineAutoMove.sentence("saved"), "saved.")
    }

    /// A failed try's words are for a store that may still move by itself: never on the new sync (a move made later by
    /// hand), never on a store its person kept on the earlier sync (Cancel the move, or a move back: the stay key), and
    /// only in the launch whose try failed (brief 201, round 2b).
    func testAFailedTryIsSaidOnlyWhereTheAppMayStillMoveTheStore() async throws {
        func runner(engine: SyncEngineBoard.Engine) -> SyncEngineAutoMove.Runner {
            let live = SyncEngineAutoMove.Live(engine: { engine }, byArgument: { false }, inMemory: { false },
                                               mirrorRunning: { engine == .mirror }, signedIn: { true }, caughtUp: { true },
                                               mirrorTried: { true }, leftBehind: { 0 }, now: { Date() }, log: { _ in },
                                               move: { throw SyncEngine.KeptCopyNotWritten() })
            return SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: NoZone(),
                                             asker: SlowAsker(.go))
        }
        let onTheMirror = runner(engine: .mirror)
        onTheMirror.evaluate()
        await settle(onTheMirror)
        XCTAssertEqual(onTheMirror.line, SyncEngineAutoMove.keptCopyFailedLine, "on the earlier sync, still to move: said")
        let onTheEngine = runner(engine: .own)
        onTheEngine.evaluate()
        await settle(onTheEngine)
        XCTAssertNil(onTheEngine.line, "on the new sync it has moved: nothing to say of a try that failed before")
        // Later in that launch its person keeps it on the earlier sync (Cancel the move): the line goes.
        defaults.set(true, forKey: SyncEngineAutoMove.stayKey(store))
        onTheMirror.moveTakenBack()
        XCTAssertNil(onTheMirror.line, "kept on the earlier sync by its person: the app never moves it, so nothing is said of a try")
        let kept = runner(engine: .mirror)
        kept.evaluate()
        await settle(kept)
        XCTAssertNil(kept.line)
    }

    // MARK: - Brief 201, round 2 and 2b: a failed try is said in its own launch, after the earlier sync's own trouble

    /// The facts a test changes after the try.
    private final class Facts201 {
        var signedIn = true
        var caughtUp = true
    }

    /// The first device of an account whose try fails in this launch (the kept copy): its runner and the facts.
    private func failedFirstDevice(caughtUp: Bool = true, patient: Bool = false) async -> (SyncEngineAutoMove.Runner, Facts201) {
        let facts = Facts201()
        facts.caughtUp = caughtUp
        if patient {
            defaults.set(Date().addingTimeInterval(-8 * 86_400), forKey: SyncEngineAutoMove.readySinceKey(store))
            defaults.set(SyncEngineAutoMove.patientLaunches, forKey: SyncEngineAutoMove.readyLaunchesKey(store))
        }
        let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                           mirrorRunning: { true }, signedIn: { facts.signedIn }, caughtUp: { facts.caughtUp },
                                           mirrorTried: { true }, leftBehind: { 0 }, now: { Date() }, log: { _ in },
                                           move: { throw SyncEngine.KeptCopyNotWritten() })
        let run = SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: NoZone(),
                                            asker: SlowAsker(.go))
        run.evaluate()
        await settle(run)
        XCTAssertTrue(run.tried)
        return (run, facts)
    }

    /// Signed out of iCloud after the try: the earlier sync's own words ("Not signed in to iCloud") come first.
    func testAFailedTryGivesWayToTheEarlierSyncsWordsWhenSignedOut() async {
        let (run, facts) = await failedFirstDevice()
        XCTAssertEqual(run.line, SyncEngineAutoMove.keptCopyFailedLine)
        facts.signedIn = false
        run.evaluate()
        XCTAssertNil(run.line, "signed out: the earlier sync's own words")
    }

    /// The earlier sync paused (its iCloud full) after the try, or all along on a try made because R1's patience ran
    /// out: "Sync paused: iCloud storage is full" is what the person needs to read, and it comes first.
    func testAFailedTryGivesWayToTheEarlierSyncsWordsWhilePausedForAFullICloud() async {
        let (run, facts) = await failedFirstDevice()
        XCTAssertEqual(run.line, SyncEngineAutoMove.keptCopyFailedLine)
        facts.caughtUp = false
        run.evaluate()
        XCTAssertNil(run.line, "the earlier sync's trouble comes first")
        defaults.removePersistentDomain(forName: suite)
        let (patient, _) = await failedFirstDevice(caughtUp: false, patient: true)
        XCTAssertNotNil(defaults.string(forKey: SyncEngineAutoMove.failureKey(store)), "patience ran out: it tried, and failed")
        XCTAssertNil(patient.line, "tried with its mirror paused: the earlier sync's words come first")
        // In the app the earlier sync's changes reach the line through the watch on its marks, kept after a failed try:
        // the sources say it (the watch reads the live monitor, which a hosted test does not drive).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let source = try? String(contentsOf: root.appending(path: "HITList/Services/SyncEngine/SyncEngineAutoMove.swift"),
                                       encoding: .utf8) else { return }
        let code = source.replacingOccurrences(of: " ", with: "")
        XCTAssertTrue(code.contains("guardself.failedThisLaunch!=nilelse{return}\nself.refreshLine()\nself.watchMirror()"),
                      "the watch refreshes the line after a failed try")
        XCTAssertTrue(code.contains("failedThisLaunch=errorisSyncEngine.KeptCopyNotWritten"), "set where the move catches")
    }

    /// George's word paused after the try: no try is coming on that word, and the earlier sync's own words come first.
    func testAFailedTryGivesWayToTheEarlierSyncsWordsWhenTheWordIsPaused() async {
        let (run, _) = await failedFirstDevice()
        XCTAssertEqual(run.line, SyncEngineAutoMove.keptCopyFailedLine)
        run.wordAnswered(.paused)
        XCTAssertEqual(run.word, .paused)
        XCTAssertNil(run.line, "the word paused: the earlier sync's own words")
    }

    /// Finding (items 6 and 8), with its mend (brief 201's second review, finding 3): a device whose other devices have
    /// moved and whose own move failed (the copy kept before the new sync could not be written: a full disk) said it
    /// moves "once it's up to date"; it is up to date. Its line now says the move didn't happen and why, and the sync
    /// log's line has one full stop where the error's own words end.
    func testTheWaitingLineAfterAFailedMoveSaysWhyItWaits() async throws {
        var lines: [String] = []
        let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                           mirrorRunning: { true }, signedIn: { true }, caughtUp: { true },
                                           mirrorTried: { true }, leftBehind: { 0 }, now: { Date() },
                                           log: { lines.append($0) },
                                           move: { throw SyncEngine.KeptCopyNotWritten() })
        let run = SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: Zone(),
                                            asker: SlowAsker(.paused))
        run.evaluate()
        await settle(run)
        XCTAssertTrue(run.tried)
        XCTAssertNotNil(defaults.string(forKey: SyncEngineAutoMove.failureKey(store)))
        XCTAssertNotEqual(run.line, SyncEngineAutoMove.waitingToJoinLine, "not the line of a device that is merely behind")
        XCTAssertTrue(run.line?.contains("couldn't save a copy of your tasks") == true, run.line ?? "")
        XCTAssertFalse(lines.contains { $0.contains("..") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.contains("couldn't be saved. HITList tries again") }, "\(lines)")
    }

    /// Finding (item 2): while a stale yes is being asked again, `lastAsked` is already the new question's start and
    /// `word` is still the old `.go`, so any decision made before the answer lands (the mirror's marks changing again,
    /// the Mac's activation, the scene coming forward) reads the old yes as fresh and moves: George's pause, given
    /// meanwhile, does not reach this device.
    func testAYesBeingAskedAgainIsNotAFreshYes() async throws {
        let clock = Clock()
        let asker = SlowAsker(.go)
        var caughtUp = false
        var moves = 0
        let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                           mirrorRunning: { true }, signedIn: { true }, caughtUp: { caughtUp },
                                           mirrorTried: { true }, leftBehind: { 0 }, now: { clock.now }, log: { _ in },
                                           move: { moves += 1 })
        let run = SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: NoZone(), asker: asker)
        run.evaluate()
        await settle(run)
        XCTAssertEqual(run.word, .go)
        XCTAssertEqual(run.evaluate(), .wait(.mirrorBehind))
        // Two hours on George pauses; the mirror catches up; the question goes out again and is slow to come back.
        clock.now.addTimeInterval(2 * 3600)
        asker.answer = .paused
        asker.holds = true
        caughtUp = true
        XCTAssertEqual(run.evaluate(), .wait(.wordStale))
        for _ in 0..<200 where asker.inFlight == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(asker.inFlight, 1, "the second question is on its way")
        // The mirror's marks change once more while it is (or the person brings the app forward).
        clock.now.addTimeInterval(1)
        let during = run.evaluate()
        asker.release()
        await settle(run)
        XCTAssertNotEqual(during, .move, "the old yes moved the device while it was being asked again")
        XCTAssertEqual(moves, 0, "George's pause did not reach a device that had heard go two hours before")
    }
}

// MARK: - Review 201b, second reading

/// The second reviewer's tests of the mends (round 1b, second reading). Each pinned what the code did then, and is
/// changed with its mend (brief 201, round 2b).
@MainActor
final class Review201bSecondReadingTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let store = "HITList-r201c.store"

    override func setUp() async throws {
        suite = "Review201bSecondReadingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
    }

    private struct NoZone: SyncEngineZoneLooking { func zoneExists() async throws -> Bool { false } }
    private struct Answer: SyncEngineWordAsking {
        let word: SyncEngineAutoMove.Word
        func ask() async -> SyncEngineAutoMove.Word { word }
    }

    private func settle(_ run: SyncEngineAutoMove.Runner) async {
        for _ in 0..<4 {
            await run.looking?.value
            await run.asking?.value
            await run.moving?.value
        }
    }

    /// Finding 1 of the second reading, with its mend: a failed try written in an earlier launch was said at every later
    /// launch until a move succeeded, in place of the earlier sync's own status words, also where this launch will not
    /// try (George paused, the word withdrawn, iCloud off for HITList) and with "tries again the next time it opens",
    /// which was then untrue. Now a try is said only in the launch in which it failed.
    func testAnEarlierLaunchsFailedTryIsSaidWhereThisLaunchWillNotTry() async {
        // An earlier launch: the backup failed.
        let earlier = SyncEngineAutoMove.Runner(
            storeName: store, defaults: defaults,
            live: SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false }, mirrorRunning: { true },
                                          signedIn: { true }, caughtUp: { true }, mirrorTried: { true }, leftBehind: { 0 },
                                          now: { Date() }, log: { _ in }, move: { throw CocoaError(.fileWriteUnknown) }),
            look: NoZone(), asker: Answer(word: .go))
        earlier.evaluate()
        await settle(earlier)
        XCTAssertEqual(earlier.line, SyncEngineAutoMove.backupFailedLine, "said in the launch whose try failed")
        for (word, mirrorRunning, why) in [(SyncEngineAutoMove.Word.paused, true, "George paused"),
                                           (.notYet, true, "the word withdrawn"),
                                           (.go, false, "iCloud off for HITList on this device")] {
            let live = SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false },
                                               mirrorRunning: { mirrorRunning }, signedIn: { true }, caughtUp: { true },
                                               mirrorTried: { true }, leftBehind: { 0 }, now: { Date() }, log: { _ in },
                                               move: {})
            let run = SyncEngineAutoMove.Runner(storeName: store, defaults: defaults, live: live, look: NoZone(),
                                                asker: Answer(word: word))
            let decision = run.evaluate()
            await settle(run)
            XCTAssertNotEqual(run.evaluate(), .move, "\(why): this launch does not move (\(decision))")
            XCTAssertNil(run.line, "\(why): the earlier sync's own words, not an earlier launch's try")
        }
    }

    /// Finding 2 of the second reading, with its mend: once the merge failed again the status line said "Tidying up …"
    /// (SyncWords) just above a group titled "Couldn't tidy up" (SyncEngineWords), with a hollow bolt beside a red icon.
    /// Both now say it couldn't, and the marks have the look of something that needs the person.
    func testTheStatusLineAndTheHoldGroupAgreeOnceTheMergeFailedAgain() throws {
        let key = SyncSchema.key(SyncSchema.taskItem, id: UUID())
        let hold = SyncHold.duplicates([key])
        XCTAssertEqual(SyncWords.engineHold(hold, waiting: 0, duplicates: 1), "Tidying up 1 item saved twice on this device",
                       "while the merge may still come: as before")
        XCTAssertEqual(SyncEngineMarks.held(hold, waiting: 0),
                       .engine(SyncEngineMarks(look: .hollow, words: "Tidying up 1 item saved twice on this device")))
        XCTAssertEqual(SyncWords.engineHold(hold, waiting: 0, duplicates: 1, unmerged: 1),
                       "Couldn't tidy up 1 item saved twice on this device")
        XCTAssertEqual(SyncWords.engineHold(hold, waiting: 0, duplicates: 1, unmerged: 2),
                       "Couldn't tidy up 2 items saved twice on this device")
        XCTAssertEqual(SyncEngineWords.holdTitle(hold, unmerged: 1), "Couldn't tidy up", "the group below it says the same")
        XCTAssertEqual(SyncEngineMarks.held(hold, waiting: 0, unmerged: 1),
                       .engine(SyncEngineMarks(look: .needsYou, words: "Couldn't tidy up 1 item saved twice on this device")),
                       "the look of something that needs the person, as the group's red icon")
        // The marks read the engine's own count (`SyncEngine.unmerged`), as the group does: the sources say it (no
        // engine runs under hosted tests).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: root.appending(path: "HITList/Services/SyncState.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("held(hold, waiting: status.waiting, unmerged: SyncEngine.shared?.unmerged.count)"))
    }

    /// Finding 3 of the second reading, with its mend: `wholeKey` was forgotten only by a move to the new sync. A purge of
    /// HITList's data in iCloud, or the check's own `sameKey` from an earlier stint, left the fallback's row offered
    /// where iCloud may hold nothing. Now the key follows the new sync's status, and the check's key is not read.
    func testWhatKeepsTheFallbacksRowOffered() async throws {
        XCTAssertTrue(LocalCacheReset.noteIfWhole(SyncStatus(state: .idle, firstFetchDone: true), store: store, defaults: defaults))
        // Later the person removes HITList's data in iCloud's settings: the engine holds `zonePurged`.
        XCTAssertTrue(LocalCacheReset.noteIfWhole(SyncStatus(state: .held(.zonePurged), firstFetchDone: true), store: store,
                                                  defaults: defaults), "the hold is written: iCloud no longer holds the store")
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults),
                       "after a purge the key no longer says iCloud holds this store whole")
        XCTAssertEqual(LocalCacheReset.blocker(syncRuns: false, inMemory: true, signedIn: true, moveWaiting: false, onEngine: true,
                                               engine: SyncStatus(state: .held(.failed("x"))), mirrorPaused: false,
                                               wasWholeInICloud: LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults)),
                       .notKnownInICloud, "the fallback no longer offers a reset that downloads an empty zone")
        // The check's key from an earlier stint outlives a new move; it no longer vouches.
        defaults.set(true, forKey: SyncEngineMoveCheck.sameKey(store))
        try await SyncEngine.move(to: .own, container: ModelContainerFactory.preview(), storeName: store, defaults: defaults,
                                  current: .mirror, backUp: { _ in nil }, relaunch: false)
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults),
                       "\"a store just moved must be whole again first\" is true whatever sameKey says")
    }
}
