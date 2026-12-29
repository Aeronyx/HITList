import SwiftUI
import XCTest
@testable import HITList

final class CompletionAnimatorTests: XCTestCase {
    private let a = UUID(), b = UUID()

    func testRowGoesPendingThenAnimatingThenRemoved() {
        var animator = CompletionAnimator<String>()
        XCTAssertNil(animator.phase(of: a))

        let token = animator.begin(a, anchor: "Today")
        XCTAssertEqual(animator.phase(of: a), .pending)
        XCTAssertEqual(animator.heldIDs, [a])
        XCTAssertEqual(animator.anchors[a], "Today")

        XCTAssertTrue(animator.collapse(a, token: token))
        XCTAssertEqual(animator.phase(of: a), .animating)
        XCTAssertEqual(animator.heldIDs, [a], "still held while it collapses")

        XCTAssertTrue(animator.remove(a, token: token))
        XCTAssertNil(animator.phase(of: a))
        XCTAssertTrue(animator.isEmpty)
    }

    func testCollapseOnlyFromPending() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "")
        XCTAssertTrue(animator.collapse(a, token: token))
        XCTAssertFalse(animator.collapse(a, token: token))
        XCTAssertEqual(animator.phase(of: a), .animating)
    }

    func testRowThatStaysListedIsRemovedStraightFromPending() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "")
        XCTAssertTrue(animator.remove(a, token: token))
        XCTAssertNil(animator.phase(of: a))
    }

    func testUndoWhilePendingCancelsAndStaleTimersDoNothing() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "")

        XCTAssertTrue(animator.cancel(a))
        XCTAssertNil(animator.phase(of: a))

        XCTAssertFalse(animator.collapse(a, token: token))
        XCTAssertFalse(animator.remove(a, token: token))
        XCTAssertTrue(animator.isEmpty)
    }

    func testUndoWhileAnimatingCancels() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "")
        animator.collapse(a, token: token)

        XCTAssertTrue(animator.cancel(a))
        XCTAssertFalse(animator.remove(a, token: token))
        XCTAssertFalse(animator.cancel(a), "nothing left to cancel")
    }

    func testCompletingAgainAfterUndoIgnoresTheFirstCompletionsTimers() {
        var animator = CompletionAnimator<String>()
        let first = animator.begin(a, anchor: "Today")
        animator.cancel(a)
        let second = animator.begin(a, anchor: "Tomorrow")
        XCTAssertNotEqual(first, second)

        // The first completion's timers fire mid-way through the second animation.
        XCTAssertFalse(animator.collapse(a, token: first))
        XCTAssertFalse(animator.remove(a, token: first))
        XCTAssertEqual(animator.phase(of: a), .pending)
        XCTAssertEqual(animator.anchors[a], "Tomorrow")

        XCTAssertTrue(animator.collapse(a, token: second))
        XCTAssertTrue(animator.remove(a, token: second))
    }

    func testRapidCompletionsAreIndependent() {
        var animator = CompletionAnimator<Int>()
        let ids = (0..<5).map { _ in UUID() }
        let tokens = ids.enumerated().map { animator.begin($1, anchor: $0) }
        XCTAssertEqual(animator.heldIDs, Set(ids))
        XCTAssertEqual(Set(tokens).count, ids.count)

        // Timers interleave; each row finishes on its own and none is lost or finished twice.
        animator.collapse(ids[0], token: tokens[0])
        animator.collapse(ids[2], token: tokens[2])
        animator.remove(ids[0], token: tokens[0])
        XCTAssertFalse(animator.remove(ids[1], token: tokens[0]), "another row's token")
        animator.cancel(ids[3])

        XCTAssertNil(animator.phase(of: ids[0]))
        XCTAssertEqual(animator.phase(of: ids[1]), .pending)
        XCTAssertEqual(animator.phase(of: ids[2]), .animating)
        XCTAssertNil(animator.phase(of: ids[3]))
        XCTAssertEqual(animator.phase(of: ids[4]), .pending)
        XCTAssertEqual(animator.anchors, [ids[1]: 1, ids[2]: 2, ids[4]: 4])
    }

    // MARK: - Timing (CompletionMotion)

    func testStrikeStaysAt200msAndTheStepsUseTheirRoles() {
        XCTAssertEqual(CompletionMotion.strikeDuration, 0.2)
        XCTAssertEqual(CompletionMotion.slideAway(calmMotion: false), HITMotion.exit)
        XCTAssertEqual(CompletionMotion.slideAway(calmMotion: true), HITMotion.Role.exit.reducedAnimation)
        XCTAssertGreaterThan(CompletionMotion.slideDistance, 0)
    }

    /// The lists hold a completed row for 380 ms before it goes; the pop and the strike must be over by then so the celebration is
    /// seen whole. The gap closes while the row fades (round 44).
    func testCelebrationFinishesBeforeTheRowCollapses() {
        XCTAssertEqual(CompletionMotion.hold, .milliseconds(380), "George, build 11: snappier")
        XCTAssertLessThan(Duration.seconds(HITMotion.Celebrate.totalDuration), CompletionMotion.hold)
        XCTAssertLessThan(Duration.seconds(CompletionMotion.strikeDuration), CompletionMotion.hold)
        XCTAssertLessThan(CompletionMotion.gapDelay, .seconds(HITMotion.Role.exit.arrival))
    }

    // MARK: - Several at once (round 44)

    private let start = ContinuousClock.now
    private func after(_ milliseconds: Int) -> ContinuousClock.Instant { start + .milliseconds(milliseconds) }
    private func wait(_ animator: CompletionAnimator<String>, _ milliseconds: Int) -> Duration? {
        animator.wait(at: after(milliseconds), hold: CompletionMotion.hold, patience: CompletionMotion.patience)
    }

    func testOneAloneGoesOnceItsCheckHasBeenSeen() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "", at: start)
        XCTAssertEqual(wait(animator, 0), .milliseconds(380))
        XCTAssertNil(wait(animator, 380), "no longer than it always took")
        XCTAssertEqual(animator.seen(at: after(379), hold: CompletionMotion.hold), [:])
        XCTAssertEqual(animator.seen(at: after(380), hold: CompletionMotion.hold), [a: token])
    }

    func testTasksCheckedQuicklyGoTogetherOnceTheLastCheckHasBeenSeen() {
        var animator = CompletionAnimator<String>()
        let first = animator.begin(a, anchor: "", at: start), second = animator.begin(b, anchor: "", at: after(300))
        XCTAssertEqual(wait(animator, 380), .milliseconds(300), "the first has had its moment and waits for the second")
        XCTAssertNil(wait(animator, 680))
        XCTAssertEqual(animator.seen(at: after(680), hold: CompletionMotion.hold), [a: first, b: second])
        // One that is on its way already holds up nobody, and is not held up.
        animator.collapse(a, token: first)
        animator.collapse(b, token: second)
        XCTAssertNil(wait(animator, 690))
        _ = animator.begin(UUID(), anchor: "", at: after(700))
        XCTAssertEqual(wait(animator, 700), .milliseconds(380))
    }

    /// Someone who checks on and on, one every 250 ms: after a second and a half the first ones go, without the last, whose check has
    /// not been seen.
    func testNoRowWaitsLongerThanASecondAndAHalf() {
        var animator = CompletionAnimator<String>()
        let ids = (0..<8).map { _ in UUID() }
        for (index, id) in ids.enumerated() { _ = animator.begin(id, anchor: "", at: after(index * 250)) }
        XCTAssertEqual(wait(animator, 1499), .milliseconds(1))
        XCTAssertNil(wait(animator, 1500))
        XCTAssertEqual(Set(animator.seen(at: after(1500), hold: CompletionMotion.hold).keys), Set(ids[0...4]))
    }

    func testUndoOfOneLeavesTheOthersTheirTime() {
        var animator = CompletionAnimator<String>()
        let first = animator.begin(a, anchor: "", at: start)
        _ = animator.begin(b, anchor: "", at: after(300))
        animator.cancel(b)
        XCTAssertNil(wait(animator, 380), "the first has nobody to wait for")
        XCTAssertEqual(animator.seen(at: after(380), hold: CompletionMotion.hold), [a: first])
    }

    /// What a list sees of three checked at once: held together, then on their way together, then gone together.
    @MainActor
    func testTheirWayIsOneMovement() async {
        final class List { var states: [[CompletionPhase?]] = []; var rows = CompletionAnimator<String>() }
        let list = List(), ids = (0..<3).map { _ in UUID() }
        let rows = Binding<CompletionAnimator<String>>(get: { list.rows }, set: { new in
            list.rows = new
            let state = ids.map { new.phase(of: $0) }
            if state != list.states.last { list.states.append(state) }
        })
        let tokens = ids.map { list.rows.begin($0, anchor: "") }
        await withTaskGroup(of: Void.self) { group in
            for (id, token) in zip(ids, tokens) {
                group.addTask { @MainActor in await rows.finish(id, token: token, reduceMotion: false) { _ in .leaves } }
            }
        }
        XCTAssertEqual(list.states, [[.animating, .animating, .animating], [nil, nil, nil]])
    }

    /// With Show completed on a row settles where it is, and a repeating task on its next day goes there: neither fades.
    @MainActor
    func testRowsThatStayOrMoveOnDoNotFade() async {
        final class List { var phases: [CompletionPhase?] = []; var rows = CompletionAnimator<String>() }
        for fate in [CompletedRowFate.settles, .movesOn] {
            let list = List(), id = a
            let rows = Binding<CompletionAnimator<String>>(get: { list.rows }, set: { list.rows = $0; list.phases.append($0.phase(of: id)) })
            let token = list.rows.begin(id, anchor: "")
            await rows.finish(id, token: token, reduceMotion: false) { _ in fate }
            XCTAssertEqual(list.phases, [nil], "\(fate)")
        }
    }

    // MARK: - Taps (George, 2026-11-02: no fast-tap toggling)

    func testTappingAnOpenTaskCompletesIt() {
        let animator = CompletionAnimator<String>()
        XCTAssertEqual(animator.tap(on: a, isCompleted: false, undoable: false), .complete)
    }

    /// A second tap while the row is still checking, striking and flashing does nothing, even though the
    /// task is saved as complete and the toast offers to undo it.
    func testTappingARowInItsAnimationDoesNothing() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "")
        XCTAssertEqual(animator.tap(on: a, isCompleted: true, undoable: true), .ignore)
        XCTAssertEqual(animator.tap(on: a, isCompleted: true, undoable: false), .ignore)
        // A recurring task has already advanced (open again) while its row animates: still nothing.
        XCTAssertEqual(animator.tap(on: a, isCompleted: false, undoable: true), .ignore)

        animator.collapse(a, token: token)
        XCTAssertEqual(animator.tap(on: a, isCompleted: true, undoable: true), .ignore, "nor while it collapses")
        XCTAssertEqual(animator.tap(on: b, isCompleted: false, undoable: false), .complete, "other rows are unaffected")
    }

    /// Once the row has settled as completed (Show completed, the Completed list), a tap unchecks it:
    /// through the toast's record while the toast lists it, plainly after.
    func testTappingASettledCompletedRowUnchecksIt() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "")
        animator.remove(a, token: token)
        XCTAssertEqual(animator.tap(on: a, isCompleted: true, undoable: true), .undo)
        XCTAssertEqual(animator.tap(on: a, isCompleted: true, undoable: false), .uncheck)
    }

    func testCancelAllReleasesEveryRow() {
        var animator = CompletionAnimator<String>()
        let token = animator.begin(a, anchor: "")
        _ = animator.begin(b, anchor: "")
        animator.cancelAll()
        XCTAssertTrue(animator.isEmpty)
        XCTAssertFalse(animator.collapse(a, token: token))
    }
}
