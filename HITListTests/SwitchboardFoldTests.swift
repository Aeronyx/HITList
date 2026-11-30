import XCTest
import SwiftUI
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

    /// Review 182, finding 1: a Flipboard that meets an empty store (Reset local cache refilling from iCloud, the
    /// in-memory fallback, a move between syncs) forgets no fold, and a board that comes back with the same id is folded
    /// as it was left. Only a delete on this device forgets one.
    func testAnEmptyStoreForgetsNoFoldAndABoardThatComesBackIsFoldedAsLeft() throws {
        SwitchboardFolds.save(SwitchboardFolds().setting(bed, folded: true))
        let empty = ModelContainerFactory.preview()
        var window: AnyObject? = show(FlipboardView(selectedTask: .constant(nil)).environment(PopoutController()).modelContainer(empty))
        spin()
        XCTAssertTrue(SwitchboardFolds.load().isFolded(bed), "the Flipboard on an empty store forgot a fold")
        window = nil

        let refilled = ModelContainerFactory.preview()
        let back = try Flipboard.createSwitchboard(name: "Before Bed", in: refilled.mainContext)
        back.id = bed
        try refilled.mainContext.save()
        window = show(FlipboardView(selectedTask: .constant(nil)).environment(PopoutController()).modelContainer(refilled))
        spin()
        XCTAssertTrue(SwitchboardFolds.load().isFolded(bed), "the board came back folded as it was left")
        XCTAssertNotNil(window)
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
        for keeps in [Fold.Event.switchDropped] {
            XCTAssertTrue(Fold.folded(after: keeps, wasFolded: true), "\(keeps) leaves a folded board folded")
            XCTAssertFalse(Fold.folded(after: keeps, wasFolded: false), "\(keeps) leaves an open board open")
        }
    }

    // MARK: What a panel shows and takes (review 182, findings 8 and 6)

    /// Two Mac windows (or an iPad's two scenes) share the fold: a board folded in one while a switch's card is open on
    /// it in the other stays open there until the card closes, so the card is never left under a folded header.
    func testABoardWithASwitchCardOpenOnItIsShownOpen() {
        XCTAssertTrue(SwitchboardFolds.showsFolded(isFolded: true, switchCardOnBoard: false))
        XCTAssertFalse(SwitchboardFolds.showsFolded(isFolded: true, switchCardOnBoard: true), "the card keeps its row")
        XCTAssertFalse(SwitchboardFolds.showsFolded(isFolded: false, switchCardOnBoard: false))
        XCTAssertFalse(SwitchboardFolds.showsFolded(isFolded: false, switchCardOnBoard: true))
    }

    /// The header folds only when no card is open on the Flipboard (a click there is a click away, as it always was),
    /// and never while the board's own card stands in its place.
    func testTheHeaderFoldsOnlyWithNoCardOpen() {
        XCTAssertTrue(SwitchboardFolds.headerFolds(anyCardOpen: false, boardCardInHeader: false))
        XCTAssertFalse(SwitchboardFolds.headerFolds(anyCardOpen: true, boardCardInHeader: false))
        XCTAssertFalse(SwitchboardFolds.headerFolds(anyCardOpen: false, boardCardInHeader: true))
        XCTAssertFalse(SwitchboardFolds.headerFolds(anyCardOpen: true, boardCardInHeader: true))
    }

    // MARK: The name and the fold on the header's first line (review 182, finding 3)

    /// The title's ideal width is the name's and the fold's own (its 6 pt gap and the chevron), nothing more, so the
    /// lights turn to segments, the bar or their own line where they did in 0.9.19, give or take the chevron.
    func testTheTitlesIdealWidthIsTheNameTheGapAndTheChevron() {
        let fold = CGSize(width: 6 + 7, height: 19)
        let a = SwitchboardTitleLayout.arrange(width: nil, nameIdeal: CGSize(width: 120, height: 19),
                                               name: { _ in CGSize(width: 120, height: 19) }, fold: fold)
        XCTAssertEqual(a.size, CGSize(width: 133, height: 19))
        XCTAssertEqual(a.name, CGRect(x: 0, y: 0, width: 120, height: 19))
        XCTAssertEqual(a.fold, CGRect(x: 120, y: 0, width: 13, height: 19))
    }

    /// A name that fits: the name hugs its words and the fold takes the rest of the line.
    func testANameThatFitsLeavesTheFoldTheRestOfTheLine() {
        let a = SwitchboardTitleLayout.arrange(width: 300, nameIdeal: CGSize(width: 120, height: 19),
                                               name: { _ in CGSize(width: 120, height: 19) }, fold: CGSize(width: 13, height: 19))
        XCTAssertEqual(a.name, CGRect(x: 0, y: 0, width: 120, height: 19))
        XCTAssertEqual(a.fold, CGRect(x: 120, y: 0, width: 180, height: 19))
        XCTAssertEqual(a.size, CGSize(width: 300, height: 19))
    }

    /// A name that wraps does so exactly where it did in 0.9.19 but for the chevron and its gap (review 182, second
    /// review): the name is offered the line less the fold's own width, nothing more; the header behind the chevron
    /// folds too, so the fold needs no reserve of its own. The fold is the name's full height.
    func testANameThatWrapsGivesUpOnlyTheChevronAndItsGap() {
        var offered: CGFloat?
        let a = SwitchboardTitleLayout.arrange(width: 200, nameIdeal: CGSize(width: 420, height: 19),
                                               name: { width in offered = width; return CGSize(width: width - 10, height: 57) },
                                               fold: CGSize(width: 13, height: 19))
        XCTAssertEqual(offered, 200 - 13, "the name gives up the gap and the chevron, no more")
        XCTAssertEqual(a.name.height, 57)
        XCTAssertEqual(a.fold.minX, a.name.maxX)
        XCTAssertEqual(a.fold.width, 200 - a.name.width)
        XCTAssertGreaterThanOrEqual(a.fold.width, 13)
        XCTAssertEqual(a.fold.height, 57, "the fold is as tall as the wrapped name")
        XCTAssertEqual(a.size, CGSize(width: 200, height: 57))
    }

    // MARK: A row's scroll request (review 182, second review)

    /// A row's request goes when the row does, however the board came to be shown folded (its chevron, another window,
    /// a card closing on a board folded elsewhere): opened by its chevron later, its row starts at its first switch and
    /// is never sent to a switch a light asked for long before. A board shown open keeps its request.
    func testARowsScrollRequestGoesWithTheRow() {
        let requests: [UUID: Int] = [bed: 3, clean: 7]
        XCTAssertEqual(SwitchboardFolds.rowRequests(requests, openBoards: [clean]), [clean: 7])
        XCTAssertEqual(SwitchboardFolds.rowRequests(requests, openBoards: [bed, clean]), requests)
        XCTAssertEqual(SwitchboardFolds.rowRequests(requests, openBoards: []), [:])
    }

    // MARK: The folded panel's height and insets (review 182, item 8)

    /// Folded, a panel is its header: 14 pt over the name, the name's line, 3 pt, the cadence line, 15 pt under it. The
    /// whole of it folds but the name and the lights, so this is the height the fold is hit on: 61 pt on the Mac and
    /// 66.33 pt on an iPhone (measured in the app as well, `SwitchboardUITests`), and an open panel's header has the
    /// same 14 pt over it.
    func testTheFoldedPanelIsItsHeaderBetweenEvenInsets() throws {
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: context)
        func panel(folded: Bool) -> some View {
            SwitchboardPanel(folded: folded) {
                SwitchboardHeader(board: board, line: "Daily · resets 4:00 AM", lights: [], isFirst: true, isLast: true,
                                  folded: folded, onAdd: {}, onEdit: {}, onMove: { _ in }, onDelete: {})
            } row: {
                EmptyView()
            } card: {
                EmptyView()
            }
            .frame(width: 360)
        }
        let folded = Self.size(panel(folded: true)).height
        #if os(macOS)
        XCTAssertEqual(folded, 61, accuracy: 0.5)
        #else
        XCTAssertEqual(folded, 66.33, accuracy: 0.5)
        #endif
        let open = Self.size(panel(folded: false)).height
        XCTAssertEqual(folded - open, BoardPanel.foldedBottomInset - BoardPanel.inset, accuracy: 0.01,
                       "folded, 15 pt under the cadence line where an open panel has 12 under its row")
        XCTAssertEqual(BoardPanel.topInset, 14)
        XCTAssertEqual(BoardPanel.foldedBottomInset, 15)
    }

    private static func size<V: View>(_ view: V) -> CGSize {
        let sized = view.fixedSize()
        #if os(macOS)
        return NSHostingView(rootView: sized).fittingSize
        #else
        return UIHostingController(rootView: sized).sizeThatFits(in: CGSize(width: 400, height: 800))
        #endif
    }

    // MARK: Hosting

    private func show<V: View>(_ view: V) -> AnyObject {
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
        #else
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
        #endif
    }

    private func spin(for seconds: TimeInterval = 0.6) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
