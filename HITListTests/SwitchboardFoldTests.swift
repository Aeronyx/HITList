import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 182, George 2026-11-30: "the only Switchboard you can minimize is the Ungrouped one, which is annoying." Every
/// Switchboard folds away to its header now, as Ungrouped does (brief 126). The fold is this device's, per board, kept
/// in `AppGroup.defaults` beside Ungrouped's and never in the model: these pin which boards are folded, what folds and
/// unfolds one, and that a deleted board leaves nothing behind.
@MainActor
final class SwitchboardFoldTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let bed = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
    private let clean = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        AppGroup.defaults.removeObject(forKey: SwitchboardFolds.key)
    }

    override func tearDown() async throws {
        AppGroup.defaults.removeObject(forKey: SwitchboardFolds.key)
        container = nil
    }

    // MARK: Which boards are folded

    func testANewBoardStartsOpen() {
        XCTAssertFalse(SwitchboardFolds(stored: "").isFolded(bed), "nothing kept: every board open")
        let folds = SwitchboardFolds(stored: "").setting(bed, folded: true)
        XCTAssertFalse(folds.isFolded(clean), "folding one board leaves the next open")
    }

    func testEachBoardFoldsOnItsOwnAndIsKept() {
        let folds = SwitchboardFolds().setting(bed, folded: true).setting(clean, folded: true).setting(bed, folded: false)
        XCTAssertFalse(folds.isFolded(bed))
        XCTAssertTrue(folds.isFolded(clean))
        let read = SwitchboardFolds(stored: folds.stored)
        XCTAssertEqual(read, folds, "what is written reads back the same")
        XCTAssertTrue(read.isFolded(clean))
        XCTAssertFalse(read.isFolded(bed))
    }

    func testTheStoredFormIsStableAndForgiving() {
        let folds = SwitchboardFolds().setting(clean, folded: true).setting(bed, folded: true)
        XCTAssertEqual(folds.stored, [bed, clean].map(\.uuidString).joined(separator: ","), "sorted, so it never churns")
        XCTAssertEqual(SwitchboardFolds().stored, "")
        // Anything that isn't a board's id is passed over, never a crash.
        let read = SwitchboardFolds(stored: "nonsense,\(bed.uuidString),,")
        XCTAssertTrue(read.isFolded(bed))
        XCTAssertEqual(read.stored, bed.uuidString)
    }

    func testTheFoldLivesInTheAppGroupsDefaultsUnderItsOwnKey() {
        XCTAssertEqual(SwitchboardFolds.key, "flipboard.foldedSwitchboards")
        XCTAssertNotEqual(SwitchboardFolds.key, FlipboardView.ungroupedFoldedKey, "Ungrouped's key stays its own")
        SwitchboardFolds.save(SwitchboardFolds().setting(bed, folded: true))
        XCTAssertEqual(AppGroup.defaults.string(forKey: SwitchboardFolds.key), bed.uuidString)
        XCTAssertTrue(SwitchboardFolds.load().isFolded(bed))
    }

    // MARK: A board that goes leaves nothing behind

    func testFoldsOfBoardsThatAreGoneAreForgotten() {
        let folds = SwitchboardFolds().setting(bed, folded: true).setting(clean, folded: true)
        let kept = folds.keeping([clean])
        XCTAssertFalse(kept.isFolded(bed))
        XCTAssertTrue(kept.isFolded(clean))
        XCTAssertEqual(kept.stored, clean.uuidString)
        XCTAssertEqual(folds.keeping([]).stored, "", "no boards, nothing kept")
    }

    func testDeletingABoardForgetsItsFold() throws {
        let doomed = try Flipboard.createSwitchboard(name: "Before Bed", in: context)
        let other = try Flipboard.createSwitchboard(name: "Deep Clean", cadence: .weekly, in: context)
        SwitchboardFolds.save(SwitchboardFolds().setting(doomed.id, folded: true).setting(other.id, folded: true))
        Flipboard.deleteSwitchboard(doomed, deletingSwitches: false, in: context)
        let left = SwitchboardFolds.load()
        XCTAssertFalse(left.isFolded(doomed.id), "the deleted board's fold is gone")
        XCTAssertTrue(left.isFolded(other.id), "the other board stays folded")
        XCTAssertEqual(AppGroup.defaults.string(forKey: SwitchboardFolds.key), other.id.uuidString)
    }

    // MARK: What folds and unfolds a board

    func testWhatFoldsAndUnfoldsABoard() {
        typealias Fold = SwitchboardFolds
        XCTAssertTrue(Fold.folded(after: .toggle, wasFolded: false), "the chevron folds an open board")
        XCTAssertFalse(Fold.folded(after: .toggle, wasFolded: true), "and opens a folded one")
        for need in [Fold.Event.lightTapped, .switchCardOpened, .switchLanded] {
            XCTAssertFalse(Fold.folded(after: need, wasFolded: true), "\(need) needs the row: it opens")
            XCTAssertFalse(Fold.folded(after: need, wasFolded: false), "\(need) leaves an open board open")
        }
        for keeps in [Fold.Event.switchDropped, .boardCardOpened] {
            XCTAssertTrue(Fold.folded(after: keeps, wasFolded: true), "\(keeps) leaves a folded board folded")
            XCTAssertFalse(Fold.folded(after: keeps, wasFolded: false), "\(keeps) leaves an open board open")
        }
    }
}
