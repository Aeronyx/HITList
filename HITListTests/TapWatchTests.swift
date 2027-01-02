import XCTest
@testable import HITList

/// Round 46, brief 248: the next tap that is answered late says so itself, in one line of the sync log; one that isn't costs nothing.
@MainActor
final class TapWatchTests: XCTestCase {
    /// A clock that stands until it is told to go on, a tap when the test says so, and what was written.
    @MainActor private final class Lab {
        var now: TimeInterval = 1000
        var tapped: TimeInterval?
        var lines: [(words: String, fields: [String: String])] = []
        private(set) lazy var watch = TapWatch(clock: { [unowned self] in now }, tappedAt: { [unowned self] in tapped },
                                               write: { [unowned self] in lines.append(($0, $1)) })
    }

    private lazy var lab = Lab()

    /// A tap answered `late` seconds after it, with `work` behind it.
    private func answer(_ kind: TapAnswer.Kind, late: TimeInterval, work: () -> Void = {}) {
        lab.tapped = lab.now
        lab.now += late
        TapAnswer.give(kind, watch: lab.watch, {}, then: work)
    }

    private func waitForALine() async {
        for _ in 0..<400 where lab.lines.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testALateAnswerIsToldOfWithWhoHeldIt() async throws {
        lab.watch.cameToTheFront()
        lab.now += 12
        lab.tapped = lab.now
        lab.watch.piece("reminders") { lab.now += 0.3 }
        lab.watch.piece("widgets") { lab.now += 0.1 }
        lab.now += 0.24 // somebody without a name
        let asked = lab.now - 0.64
        TapAnswer.give(.completed, watch: lab.watch, {}) {
            lab.watch.piece("save") { lab.now += 0.02 }
            lab.watch.sound.began(asked: lab.now, took: 1.2)
        }
        await waitForALine()
        XCTAssertEqual(lab.tapped, asked)
        let line = try XCTUnwrap(lab.lines.first)
        XCTAssertEqual(lab.lines.count, 1)
        XCTAssertEqual(line.words, "A completed task was answered \(SyncLogFormat.duration(0.64)) after the tap")
        XCTAssertEqual(line.fields["before"], "reminders \(SyncLogFormat.duration(0.3)), widgets \(SyncLogFormat.duration(0.1)), other \(SyncLogFormat.duration(0.24))")
        XCTAssertEqual(line.fields["save"], SyncLogFormat.duration(0.02))
        XCTAssertEqual(line.fields["list"], SyncLogFormat.duration(0))
        XCTAssertEqual(line.fields["sound"], SyncLogFormat.duration(1.2))
        XCTAssertEqual(line.fields["inFront"], SyncLogFormat.duration(12))
        XCTAssertEqual(Set(line.fields.keys), ["before", "save", "list", "sound", "inFront"], "no title, no id")
    }

    func testAnswersInTimeSayNothing() async {
        for late in [0, 0.02, 0.2, TapWatch.patience] { answer(.added, late: late) }
        // VoiceOver's action and a shortcut of the keyboard have no finger that lifted.
        lab.tapped = nil
        TapAnswer.give(.completed, watch: lab.watch, {}) {}
        // Nor was the last tap of ten seconds ago meant for this.
        answer(.completed, late: 11)
        try? await Task.sleep(for: .milliseconds(1300))
        XCTAssertTrue(lab.lines.isEmpty)
    }

    /// Short pieces hold up no finger and are not kept, and of the others only the last few.
    func testItKeepsLittle() {
        for _ in 0..<500 { lab.watch.piece("counts") { lab.now += 0.001 } }
        XCTAssertTrue(lab.watch.pieces.isEmpty)
        for _ in 0..<500 { lab.watch.piece("counts") { lab.now += 0.05 } }
        XCTAssertLessThanOrEqual(lab.watch.pieces.count, 40)
    }

    func testFieldsCountOnlyWhatLiesBetweenTheTapAndItsAnswer() {
        let pieces = [TapWatch.Piece(name: "counts", from: 9, to: 9.5), .init(name: "share sheet", from: 9.9, to: 10.1),
                      .init(name: "save", from: 10.6, to: 10.7), .init(name: "list", from: 10.7, to: 10.9)]
        let fields = TapWatch.fields(pieces, tapped: 10, answered: 10.5, inFront: 3, sound: nil)
        XCTAssertEqual(fields["before"], "share sheet \(SyncLogFormat.duration(0.1)), other \(SyncLogFormat.duration(0.4))", "those without a name last")
        XCTAssertEqual(fields["save"], SyncLogFormat.duration(0.1))
        XCTAssertEqual(fields["list"], SyncLogFormat.duration(0.2))
        XCTAssertNil(fields["sound"], "none was asked for, or none has begun yet")
    }
}
