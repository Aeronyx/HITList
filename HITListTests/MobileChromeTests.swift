import XCTest
import SwiftUI
import SwiftData
@testable import HITList

/// The iPhone chrome (brief 20): the island's measurements, the glass decision, the start tab, and that
/// the "…" and view-options controls build.
@MainActor
final class MobileChromeTests: XCTestCase {
    func testIslandIsACapsuleInsetFromTheEdges() {
        XCTAssertEqual(IslandMetrics.height, 64)
        XCTAssertEqual(IslandMetrics.sideInset, HITSpacing.l)
        XCTAssertEqual(IslandMetrics.bottomGap, HITSpacing.s)
        XCTAssertEqual(IslandMetrics.cornerRadius, IslandMetrics.height / 2, "a capsule")
        XCTAssertEqual(IslandMetrics.pillRadius, IslandMetrics.cornerRadius - IslandMetrics.pillInset, "concentric pill")
    }

    // MARK: The island's motion (brief 58)

    func testPillIsConcentricWithTheIslandOnBothAxes() {
        XCTAssertEqual(IslandMetrics.pillInset, 6)
        XCTAssertEqual(IslandMetrics.pillHeight, 52, "the bottom island less its inset above and below")
        XCTAssertEqual(IslandMetrics.pillRadius, IslandMetrics.pillHeight / 2, "a capsule, concentric with the island")
        XCTAssertEqual(IslandMetrics.sidePillWidth, 54, "upright: the island's 66 pt less its inset on both sides")
        XCTAssertEqual(IslandMetrics.pillOpacity, 0.18)
    }

    func testPillSlidesOnAFirmSpringAndJumpsUnderReduceMotion() {
        let spring = HITMotion.SpringSpec.tabPill
        XCTAssertEqual(spring.response, 0.28)
        XCTAssertEqual(spring.damping, 0.86)
        XCTAssertLessThan(spring.overshoot, 0.01, "no visible bounce: under a point on a tab's 80 pt move")
        XCTAssertNotNil(HITMotion.tabPill(reduceMotion: false))
        XCTAssertNil(HITMotion.tabPill(reduceMotion: true), "Reduce Motion: the pill jumps")
        XCTAssertEqual(HITMotion.TabPill.stretch, 1.1)
        XCTAssertLessThanOrEqual(HITMotion.TabPill.stretchDuration + HITMotion.TabPill.settleDuration, 0.25,
                                 "the stretch is over by the time the pill arrives")
    }

    /// Round 43: the island answers a tap in its next frame, however long the page takes to build. Its icons change at once, with no
    /// animation that would stand still meanwhile, and Core Animation slides the pill.
    func testThePillIsUnderItsCellWhicheverWayTheIslandRuns() {
        // An iPhone 16's island: 393 pt less the sides and the pill's inset, at 3x, its cells 87.25 pt each on whole pixels.
        let cells = CGSize(width: 393 - 2 * IslandMetrics.sideInset - 2 * IslandMetrics.pillInset, height: IslandMetrics.height)
        let frames = (0..<4).map { IslandPillPlace(index: $0, count: 4).frame(in: cells, scale: 3) }
        XCTAssertEqual(frames.first?.minX, 0)
        XCTAssertEqual(frames.last?.maxX, cells.width)
        for (a, b) in zip(frames, frames.dropFirst()) { XCTAssertEqual(a.maxX, b.minX, accuracy: 0.001, "side by side") }
        for frame in frames {
            XCTAssertEqual(frame.minX * 3, (frame.minX * 3).rounded(), accuracy: 0.001, "on a whole pixel")
            XCTAssertEqual(frame.width, cells.width / 4, accuracy: 0.34)
            XCTAssertEqual(frame.minY, IslandMetrics.pillInset)
            XCTAssertEqual(frame.height, IslandMetrics.pillHeight)
        }
        XCTAssertEqual(IslandPillPlace(index: 0, count: 4).frame(in: cells, rightToLeft: true, scale: 3), frames[3], "read from the right")

        let upright = CGSize(width: IslandMetrics.sideWidth, height: 4 * IslandMetrics.sideItemHeight)
        let third = IslandPillPlace(index: 2, count: 4, axis: .vertical).frame(in: upright, scale: 3)
        XCTAssertEqual(third, CGRect(x: IslandMetrics.pillInset, y: 2 * IslandMetrics.sideItemHeight, width: IslandMetrics.sidePillWidth,
                                     height: IslandMetrics.sideItemHeight))
        XCTAssertEqual(IslandPillPlace(index: 2, count: 4, axis: .vertical).frame(in: upright, rightToLeft: true, scale: 3), third)
    }

    #if os(iOS)
    func testThePillIsMovedByTheSystemAndJumpsUnderReduceMotion() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.isHidden = false
        defer { window.isHidden = true }
        let island = IslandPillView(frame: CGRect(x: 22, y: 700, width: 349, height: 64))
        window.addSubview(island)
        func place(_ index: Int) -> IslandPillPlace { IslandPillPlace(index: index, count: 4) }
        func frame(_ index: Int) -> CGRect { place(index).frame(in: island.bounds.size, scale: island.traitCollection.displayScale) }
        func isUnder(_ index: Int, _ why: String, line: UInt = #line) {
            let there = frame(index), pill = island.pill.frame
            for (a, b) in [(pill.minX, there.minX), (pill.minY, there.minY), (pill.width, there.width), (pill.height, there.height)] {
                XCTAssertEqual(a, b, accuracy: 0.001, why, line: line)
            }
        }
        island.go(to: place(1), still: false)
        island.layoutIfNeeded()
        isUnder(1, "in its place when it is first laid out, with nothing to slide from")
        XCTAssertTrue((island.pill.layer.animationKeys() ?? []).isEmpty)

        island.go(to: place(3), still: false)
        XCTAssertTrue((island.pill.layer.animationKeys() ?? []).contains { $0.hasPrefix("position") }, "Core Animation has it, whatever the app does next")
        XCTAssertNotNil(island.pill.layer.animation(forKey: "stretch"))
        XCTAssertEqual(island.pill.center.x, frame(3).midX, accuracy: 0.001)

        island.pill.layer.removeAllAnimations()
        island.go(to: place(0), still: true)
        island.layoutIfNeeded()
        isUnder(0, "in its place")
        XCTAssertTrue((island.pill.layer.animationKeys() ?? []).isEmpty, "Reduce Motion: it jumps")

        island.frame.size.width = 400
        island.layoutIfNeeded()
        isUnder(0, "an island of another size puts it in its place there")
    }

    /// The page is built in the frame after the one that shows the tap, and of two taps in a row only the last one's.
    func testThePageComesAFrameAfterTheTap() {
        let frames = NextFrame()
        var done: [String] = []
        frames.run { done.append("first") }
        XCTAssertEqual(done, [], "not in the frame of the tap")
        frames.run { done.append("second") }
        func wait(for count: Int) {
            let deadline = Date().addingTimeInterval(5)
            while done.count < count, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1)) // and no more come after
        }
        wait(for: 1)
        XCTAssertEqual(done, ["second"])
        frames.run { done.append("third") }
        wait(for: 2)
        XCTAssertEqual(done, ["second", "third"], "and it goes on doing so")
    }
    #endif

    func testOnlyAChangeOfTabTicks() {
        XCTAssertEqual(TabTap(tapped: .inbox, selected: .today), .change)
        XCTAssertTrue(TabTap(tapped: .inbox, selected: .today).playsHaptic)
        XCTAssertEqual(TabTap(tapped: .today, selected: .today), .reselect, "a re-tap pops to the root")
        XCTAssertFalse(TabTap(tapped: .today, selected: .today).playsHaptic, "no haptic on a re-tap")
        for tapped in MobileTab.allCases {
            for selected in MobileTab.allCases {
                XCTAssertEqual(TabTap(tapped: tapped, selected: selected).playsHaptic, tapped != selected)
            }
        }
    }

    func testScreensCrossfadeWithASmallRiseAndNoSlide() {
        // Round 43: 0.2 s and ease-in-out until then. The new screen has been waited for while it was built, so it comes quickly.
        XCTAssertEqual(HITMotion.TabSwitch.duration, 0.16)
        XCTAssertEqual(HITMotion.TabSwitch.rise, 6)
        XCTAssertEqual(HITMotion.TabSwitch.reducedDuration, 0.12, "Reduce Motion: opacity only, a little quicker")
        XCTAssertEqual(HITMotion.tabSwitch(reduceMotion: false), .easeOut(duration: 0.16))
        XCTAssertEqual(HITMotion.tabSwitch(reduceMotion: true), .easeOut(duration: 0.12))
        XCTAssertLessThanOrEqual(HITMotion.TabSwitch.duration, 0.25, "within the motion system's 250 ms")
    }

    func testTheUprightIslandHasRoomToBreathe() {
        // Brief 63: the friend on the iPhone Duo found the upright island's tabs cramped.
        XCTAssertEqual(IslandMetrics.sideItemHeight, 60, "52 before")
        XCTAssertEqual(IslandMetrics.sideWidth, 66, "60 before")
        XCTAssertEqual(IslandMetrics.sideHeight, 4 * 60 + 2 * 6)
        XCTAssertEqual(IslandMetrics.sideLabelGap, 5)
        XCTAssertEqual(IslandMetrics.labelGap, 3, "the bottom island unchanged")
        XCTAssertEqual(IslandMetrics.sideAddButtonGap, 16, "the + under the upright island")
        XCTAssertEqual(IslandMetrics.addButtonGap, 12, "the + above the bottom island unchanged")
        XCTAssertEqual(IslandMetrics.sideAddButtonSize, CGSize(width: 66, height: 50), "as wide as the island")
        XCTAssertEqual(IslandMetrics.sideChromeHeight, 8 + 50 + 16 + 252)
        XCTAssertEqual(IslandMetrics.sideColumnWidth, 74)

        // Still inside the outer display's 84 pt bar column and on the camera's line, which sits 36 pt into it.
        let column: CGFloat = 84
        let offset = IslandPlacement.sideOffset(columnWidth: column, cameraCentre: 36)
        XCTAssertEqual(offset, -6, "follows the camera")
        XCTAssertGreaterThanOrEqual(column / 2 + offset - IslandMetrics.sideWidth / 2, 0, "inside the column's inner edge")
        XCTAssertLessThanOrEqual(column / 2 + offset + IslandMetrics.sideWidth / 2, column, "inside the screen's edge")

        // The fallback to the bottom island moves up with the taller island: upright (678 pt) it stands at the
        // side, on its side (466 pt) it goes to the bottom.
        XCTAssertEqual(IslandPlacement.sideMinimumWindowHeight, 636)
        XCTAssertEqual(IslandPlacement(verticalBarEdge: .trailing, windowHeight: 678), .side(.trailing))
        XCTAssertEqual(IslandPlacement(verticalBarEdge: .trailing, windowHeight: 466), .bottom)
        XCTAssertEqual(IslandPlacement(verticalBarEdge: .trailing, windowHeight: 620), .bottom,
                       "a column too short for the taller island and the system's items")
    }

    // MARK: The Duo's bar column (brief 106)

    func testTheScreensControlsLeaveTheColumnForTheTitlesRow() {
        // Where the island stands upright the column is the system's status, Back, the island and the "+".
        XCTAssertEqual(ScreenControlsPlacement(islandPlacement: .side(.trailing), isPhoneShell: true), .titleRow)
        XCTAssertEqual(ScreenControlsPlacement(islandPlacement: .side(.leading), isPhoneShell: true), .titleRow)
        XCTAssertFalse(ScreenControlsPlacement.titleRow.inSystemColumn)
        // Every other iPhone, the outer display on its side (the island at the bottom), the iPad and the Mac: unchanged.
        XCTAssertEqual(ScreenControlsPlacement(islandPlacement: .bottom, isPhoneShell: true), .toolbar)
        XCTAssertEqual(ScreenControlsPlacement(islandPlacement: .bottom, isPhoneShell: false), .toolbar)
        XCTAssertEqual(ScreenControlsPlacement(islandPlacement: .side(.trailing), isPhoneShell: false), .toolbar,
                       "outside the phone shell (the iPad, the Duo's sidebar layout) the toolbar keeps them")
    }

    func testNothingInTheColumnTouchesAnythingElse() {
        // The outer display upright, top to bottom: the system's status (a call pushes it 60 pt down), Back on a pushed
        // screen, clear room, the island and the "+" on the home indicator's gap. Summed against its 678 pt.
        XCTAssertEqual(BarColumnBudget.displayHeight, 678)
        XCTAssertEqual(BarColumnBudget.islandTop + IslandMetrics.sideChromeHeight + BarColumnBudget.bottomSafeArea,
                       BarColumnBudget.displayHeight, "the island and the + stand on the home indicator's gap")
        for pushed in [false, true] {
            for call in [false, true] {
                let room = BarColumnBudget.clearRoom(pushed: pushed, call: call)
                XCTAssertGreaterThanOrEqual(room, BarColumnBudget.minimumGap,
                                            "pushed \(pushed), call \(call): \(room) pt between the system's items and the island")
            }
        }
        XCTAssertEqual(BarColumnBudget.islandTop, 318, "measured: the island's top on the simulator")
        XCTAssertEqual(BarColumnBudget.clearRoom(pushed: false, call: false), 166, "a tab's first screen")
        XCTAssertEqual(BarColumnBudget.clearRoom(pushed: true, call: false), 96, "a pushed screen: Back")
        XCTAssertEqual(BarColumnBudget.clearRoom(pushed: true, call: true), 36, "a pushed screen during a call")
        // Why the controls left: the system's pill under Back landed on the island's top cell on every pushed screen, and
        // during a call on every first screen (the friend's Flipboard).
        XCTAssertLessThan(BarColumnBudget.clearRoom(pushed: true, call: false) - BarColumnBudget.systemPill, 0)
        XCTAssertLessThan(BarColumnBudget.clearRoom(pushed: false, call: true) - BarColumnBudget.systemPill, 0)
        XCTAssertGreaterThan(BarColumnBudget.clearRoom(pushed: false, call: false) - BarColumnBudget.systemPill, 0,
                             "a tab's first screen without a call just cleared it, as the supervisor saw")
    }

    func testTheTitleRowsControlsAreTheToolbarsGroupAtItsIPhoneSize() {
        XCTAssertEqual(TitleRowControlMetrics.control, 44, "a toolbar item's target")
        XCTAssertEqual(TitleRowControlMetrics.pillWidth, 2 * 44 + 2 * 4)
        XCTAssertEqual(TitleRowControlMetrics.pillHeight, 44)
        XCTAssertEqual(TitleRowControlMetrics.glyphSize, 17, "the system toolbar's glyphs")
        XCTAssertEqual(TitleRowControlMetrics.width, SyncBolt.frame.width + 6 + 96 + 12, "the bolt, its gap, the pill, the room after it")
        // The content keeps the 382 pt left of the 84 pt column: the longest built-in title ("Shared Tasks", 224 pt in
        // Inter Bold 34) after the 20 pt margin, then the item, fit with 8 pt between; the system shortens a longer
        // Group's name before the bolt.
        XCTAssertLessThanOrEqual(20 + 224 + 8 + TitleRowControlMetrics.width, 382)
        // The title's row stays while the list scrolls: only there, and a point is all it takes.
        XCTAssertTrue(ScreenControlsPlacement.titleRow.pinsTitleRow)
        XCTAssertFalse(ScreenControlsPlacement.toolbar.pinsTitleRow, "every other iPhone folds its large title as before")
        XCTAssertEqual(ScreenControlsPlacement.titleRowAnchor, 1)
    }

    func testTheIslandStillFallsToTheBottomOnItsSide() {
        // On its side the outer display is 466 pt tall: no room for the island under the system's items.
        XCTAssertGreaterThan(IslandPlacement.sideMinimumWindowHeight, 466)
        XCTAssertLessThanOrEqual(IslandPlacement.sideMinimumWindowHeight, BarColumnBudget.displayHeight)
        XCTAssertEqual(IslandPlacement(verticalBarEdge: .trailing, windowHeight: 466), .bottom)
        XCTAssertEqual(IslandPlacement(verticalBarEdge: .trailing, windowHeight: BarColumnBudget.displayHeight), .side(.trailing))
        XCTAssertEqual(ScreenControlsPlacement(islandPlacement: IslandPlacement(verticalBarEdge: .trailing, windowHeight: 466),
                                               isPhoneShell: true), .toolbar,
                       "on its side the system's column holds Back and the pill, with nothing of ours under them")
    }

    func testIslandRendersOnBothAxes() {
        for axis in [Axis.horizontal, .vertical] {
            let bar = MobileTabBar(selection: .constant(.upcoming), day: 7, axis: axis)
                .frame(width: 393, height: 300)
                .preferredColorScheme(.dark)
            XCTAssertNotNil(ImageRenderer(content: bar).cgImage, "\(axis)")
        }
    }

    func testChromeHeightIsTheIslandPlusThePlus() {
        XCTAssertEqual(IslandMetrics.chromeHeight,
                       IslandMetrics.bottomGap + IslandMetrics.height + IslandMetrics.addButtonGap + FloatingAddButton.size.height)
        XCTAssertEqual(IslandMetrics.chromeHeight, 134)
        XCTAssertEqual(FloatingAddButton.size, CGSize(width: 76, height: 50), "a wide oval, a good bit larger than build 13's")
    }

    func testRowsMeasureLikeTheReference() {
        let insets = ListMetrics.rowInsets(compact: false)
        #if os(macOS)
        // Round 15: George's Todoist Mac row; the Mac's list draws the top inset below the row too, so the two match.
        XCTAssertEqual(insets.top, 9)
        XCTAssertEqual(insets.bottom, insets.top)
        XCTAssertEqual(ListMetrics.rowLineGap, 5.5)
        #else
        // Todoist's row (George's reference): a little more above the title than below the second line.
        XCTAssertEqual(insets.top, 12)
        XCTAssertEqual(insets.bottom, 10)
        XCTAssertEqual(ListMetrics.rowLineGap, 4)
        #endif
        XCTAssertEqual(insets.leading, insets.trailing)
        let compact = ListMetrics.rowInsets(compact: true)
        XCTAssertLessThan(compact.top, insets.top)
        XCTAssertLessThan(compact.bottom, insets.bottom)
    }

    func testRowTypeIsTheDuosStepOnEveryIPhone() {
        // Brief 63: a friend on the iPhone Duo asked for slightly larger type on the outer display (17 over 13).
        // Round 15 (brief 67): George found every iPhone's rows too small, so that step is every iPhone's and the
        // two placements give one font.
        #if os(iOS)
        XCTAssertEqual(HITType.taskTitleSize, 17)
        XCTAssertEqual(HITType.taskTitleTracking, -0.3, "build 13's tracking, which the Duo kept at 17")
        XCTAssertEqual(HITType.taskMetaSize, 13)
        XCTAssertEqual(HITType.taskTitle, HITFont.inter(17, .regular, relativeTo: .body))
        XCTAssertEqual(HITType.taskMeta, HITFont.inter(13, .regular, relativeTo: .caption2)) // brief 99: scales with caption2
        #endif
        for placement in [IslandPlacement.bottom, .side(.leading), .side(.trailing)] {
            XCTAssertEqual(HITType.taskTitle(for: placement), HITType.taskTitle)
            XCTAssertEqual(HITType.taskMeta(for: placement), HITType.taskMeta)
        }
        XCTAssertEqual(EnvironmentValues().listIslandPlacement, .bottom, "outside the iPhone shell: the usual sizes")
    }

    func testGlassNeedsTheOSAndBothSwitchesOff() {
        XCTAssertTrue(HITEffects.allowsGlass(osSupportsGlass: true, reduceEffects: false, reduceTransparency: false))
        XCTAssertFalse(HITEffects.allowsGlass(osSupportsGlass: false, reduceEffects: false, reduceTransparency: false))
        XCTAssertFalse(HITEffects.allowsGlass(osSupportsGlass: true, reduceEffects: true, reduceTransparency: false))
        XCTAssertFalse(HITEffects.allowsGlass(osSupportsGlass: true, reduceEffects: false, reduceTransparency: true))
    }

    func testStartTabFallsBackToToday() {
        XCTAssertEqual(Preferences.startTabValue(nil), .today)
        XCTAssertEqual(Preferences.startTabValue("nonsense"), .today)
        XCTAssertEqual(Preferences.startTabValue("inbox"), .inbox)
    }

    // MARK: Tabs (brief 35, order swapped back in brief 40)

    func testTabsRunInboxTodayUpcomingFlipboard() {
        XCTAssertEqual(MobileTab.allCases, [.inbox, .today, .upcoming, .flipboard], "Flipboard furthest right")
        XCTAssertEqual(MobileTab.allCases.map(\.title), ["Inbox", "Today", "Upcoming", "Flipboard"])
        XCTAssertEqual(MobileTab.allCases.map(\.rawValue), ["inbox", "today", "upcoming", "flipboard"],
                       "raw values unchanged: a stored start tab still means the same screen")
    }

    func testFlipboardTabLooksLikeItsSidebarRow() {
        // SidebarView: row("Flipboard", "switch.2", .flipboard).
        XCTAssertEqual(MobileTab.flipboard.symbol, "switch.2")
        XCTAssertEqual(MobileTab.flipboard.title, "Flipboard")
        XCTAssertEqual(MobileTab.inbox.symbol, "tray")
        XCTAssertEqual(MobileTab.upcoming.symbol, "calendar.badge.clock")
        XCTAssertNil(MobileTab(rawValue: "browse"), "Browse is a pushed screen now, not a tab")
    }

    func testFlipboardIsAStartScreenAndBrowseFallsBackToToday() {
        XCTAssertEqual(Preferences.startTabValue("flipboard"), .flipboard)
        XCTAssertEqual(Preferences.startTabValue("upcoming"), .upcoming)
        XCTAssertEqual(Preferences.startTabValue("browse"), .today, "someone who chose Browse opens on Today")
        XCTAssertEqual(Preferences.startScreenChoices, [.inbox, .today, .upcoming, .flipboard])
    }

    // MARK: Top-right control (brief 35)

    func testTopRightIsSearchOnATabAndAGearFromBrowseOn() {
        XCTAssertEqual(MobileTopControl.forScreen(atTabRoot: true), .browse, "Inbox, Today, Flipboard, Upcoming")
        XCTAssertEqual(MobileTopControl.forScreen(atTabRoot: false), .settings,
                       "Browse and the lists pushed from it never push a second Browse")
    }

    #if os(iOS)
    /// Brief 184: the system's toolbar group makes a control as wide as its image's alignment rectangle plus 14 pt. Every
    /// pill glyph's image has the same alignment width, the widest glyph's (the flip speaker's at medium weight, 31 pt), so
    /// every control is 45 pt, the widest 0.9.20 drew.
    func testEveryPillGlyphHasOneAlignmentWidth() throws {
        XCTAssertEqual(PillGlyph.itemWidth, 45, "the flip speaker's item in 0.9.20")
        XCTAssertEqual(PillGlyph.alignmentWidth, 31)
        let speaker = try XCTUnwrap(PillGlyph.symbol("speaker.wave.2", role: .menu))
        XCTAssertEqual(speaker.size.width - speaker.alignmentRectInsets.left - speaker.alignmentRectInsets.right,
                       PillGlyph.alignmentWidth, accuracy: 0.01, "the widest glyph sets the width")
        for (name, role) in PillGlyph.glyphs {
            for bold in [false, true] {
                for scale in [CGFloat(2), 3] {
                    let image = PillGlyph.image(name, look: PillGlyph.Look(role: role, bold: bold, scale: scale))
                    let insets = image.alignmentRectInsets
                    XCTAssertEqual(image.size.width - insets.left - insets.right, PillGlyph.alignmentWidth, accuracy: 0.01,
                                   "\(name)\(bold ? " bold" : "") at \(Int(scale))x")
                }
            }
        }
    }

    /// Each glyph is the symbol itself (so the system draws it at the screen's scale and shows it large in the Large
    /// Content Viewer), its alignment rectangle widened on the screen's pixel grid and centred on the symbol's, so the
    /// glyph stands where the system set it.
    func testPillGlyphsAreTheSymbolsWidenedOnThePixelGrid() throws {
        for (name, role) in PillGlyph.glyphs {
            for bold in [false, true] {
                for scale in [CGFloat(2), 3] {
                    let look = PillGlyph.Look(role: role, bold: bold, scale: scale)
                    let what = "\(name)\(bold ? " bold" : "") at \(Int(scale))x"
                    let symbol = try XCTUnwrap(PillGlyph.symbol(name, look: look), what)
                    let image = PillGlyph.image(name, look: look)
                    XCTAssertTrue(image.isSymbolImage, "\(what) is the symbol")
                    XCTAssertEqual(image.size, symbol.size, what)
                    XCTAssertEqual(image.scale, scale, "\(what) at the screen's scale")
                    let widening = PillGlyph.widening(of: symbol, scale: scale)
                    XCTAssertEqual((widening.left * scale).rounded(), widening.left * scale, accuracy: 0.001,
                                   "\(what) on the pixel grid")
                    XCTAssertEqual(widening.left, widening.right, accuracy: 1 / scale + 0.001, "\(what) centred")
                    // A glyph wider than the rectangle (the speaker under Bold Text, 35.33 pt) overhangs it evenly, and
                    // keeps 4 pt either side inside its 45 pt control.
                    let insets = symbol.alignmentRectInsets
                    XCTAssertLessThanOrEqual(symbol.size.width - insets.left - insets.right, PillGlyph.itemWidth - 8, what)
                }
            }
        }
    }

    /// As 0.9.20's system drew them: a menu's glyph (the screen's control) at medium weight as a template, which the
    /// system tints paler; a button's (the magnifying glass, the gear) at regular weight, drawn in the accent.
    func testPillGlyphsKeepTheirWeightAndColour() throws {
        XCTAssertEqual(PillGlyph.weight(.menu), .medium)
        XCTAssertEqual(PillGlyph.weight(.button), .regular)
        XCTAssertEqual(PillGlyph.glyphs.filter { $0.role == .button }.map(\.name),
                       [MobileTopControl.browse.symbol, MobileTopControl.settings.symbol])
        let accent = UIColor(red: 108 / 255, green: 158 / 255, blue: 1, alpha: 1)
        let menu = PillGlyph.image("line.3.horizontal.decrease", role: .menu, accent: accent)
        XCTAssertEqual(menu.renderingMode, .alwaysTemplate)
        let gear = PillGlyph.image(MobileTopControl.settings.symbol, role: .button, accent: accent)
        XCTAssertEqual(gear.renderingMode, .alwaysOriginal)
        // Drawn, the gear's solid pixels are the accent (8-bit sRGB; in whatever byte order, the four bytes are the
        // accent's three and a full alpha).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.preferredRange = .standard
        let drawn = UIGraphicsImageRenderer(size: gear.size, format: format).image { _ in gear.draw(at: .zero) }
        let cg = try XCTUnwrap(drawn.cgImage)
        XCTAssertEqual(cg.bitsPerPixel, 32)
        let data = try XCTUnwrap(cg.dataProvider?.data) as Data
        var solid = 0
        for i in stride(from: 0, to: data.count - 3, by: 4)
            where [data[i], data[i + 1], data[i + 2], data[i + 3]].map(Int.init).sorted() == [108, 158, 255, 255] {
            solid += 1
        }
        XCTAssertGreaterThan(solid, 20, "the gear is drawn in the accent")
        // The menu's glyph is heavier than the same glyph at regular weight (0.9.20's menu look).
        let regular = try XCTUnwrap(PillGlyph.symbol("line.3.horizontal.decrease", role: .button))
        let medium = try XCTUnwrap(PillGlyph.symbol("line.3.horizontal.decrease", role: .menu))
        XCTAssertGreaterThan(medium.size.width, regular.size.width - 0.01)
    }

    /// Under Bold Text 0.9.20's system drew the menus' glyphs at black and the buttons' at semibold. Its items grew by
    /// exactly what those weights add to each glyph's alignment width (measured: the filter lines 41.33 → 42.33 pt, New
    /// 44.67 → 45.67, the magnifying glass 39.67 → 40, the gear 41 → 41.33), so the glyphs, with Bold Text's own step of
    /// two weights, are those weights: the menus' asked for at bold, the buttons' at regular.
    func testUnderBoldTextTheGlyphsAre0920sWeights() throws {
        XCTAssertEqual(PillGlyph.weight(.menu, bold: true), .bold)
        XCTAssertEqual(PillGlyph.weight(.button, bold: true), .regular)
        let measured0920: [(String, PillGlyphRole, CGFloat, CGFloat)] = [
            ("line.3.horizontal.decrease", .menu, 41.33, 42.33), ("folder.badge.plus", .menu, 44.67, 45.67),
            (MobileTopControl.browse.symbol, .button, 39.67, 40), (MobileTopControl.settings.symbol, .button, 41, 41.33),
        ]
        func alignment(_ image: UIImage) -> CGFloat {
            image.size.width - image.alignmentRectInsets.left - image.alignmentRectInsets.right
        }
        for (name, role, plainItem, boldItem) in measured0920 {
            let plain = try XCTUnwrap(PillGlyph.symbol(name, look: PillGlyph.Look(role: role)))
            let bold = try XCTUnwrap(PillGlyph.symbol(name, look: PillGlyph.Look(role: role, bold: true)))
            XCTAssertEqual(alignment(bold) - alignment(plain), boldItem - plainItem, accuracy: 0.34, "\(name) under Bold Text")
        }
        // Bold Text's step is in the symbol, as the system will draw it.
        let regular = try XCTUnwrap(PillGlyph.symbol("magnifyingglass", look: PillGlyph.Look(role: .button)))
        let bold = try XCTUnwrap(PillGlyph.symbol("magnifyingglass", look: PillGlyph.Look(role: .button, bold: true)))
        XCTAssertNotEqual(regular.size, bold.size, "Bold Text draws the magnifying glass at semibold")
    }

    /// Each image is at the screen's own scale (an iPad's 2x gear was a 3x image resampled, and soft), and the cache is
    /// keyed by Bold Text and the scale as well as the glyph, role and accent: switching Bold Text while the app is open
    /// makes the image afresh at once.
    func testPillGlyphsFollowTheScreensScaleAndBoldTextAndAreKeyedByThem() {
        let name = "line.3.horizontal.decrease"
        let plain = PillGlyph.Look(role: .menu, bold: false, scale: 3)
        let bold = PillGlyph.Look(role: .menu, bold: true, scale: 3)
        let twoX = PillGlyph.Look(role: .menu, bold: false, scale: 2)
        XCTAssertNotEqual(plain, bold)
        XCTAssertNotEqual(plain, twoX)
        XCTAssertEqual(PillGlyph.Look(role: .menu, accent: .red), PillGlyph.Look(role: .menu, accent: .green),
                       "a menu's glyph is a template: the accent does not change it")
        XCTAssertNotEqual(PillGlyph.Look(role: .button, accent: .red), PillGlyph.Look(role: .button, accent: .green))
        let first = PillGlyph.image(name, look: plain)
        XCTAssertTrue(PillGlyph.isCached(name, look: plain))
        let heavier = PillGlyph.image(name, look: bold)
        XCTAssertFalse(first === heavier, "Bold Text makes a new image")
        XCTAssertNotEqual(first.size, heavier.size, "at Bold Text's weight")
        XCTAssertEqual(first.scale, 3)
        XCTAssertEqual(PillGlyph.image(name, look: twoX).scale, 2, "at the iPad's 2x")
        XCTAssertEqual(PillGlyph.image("gearshape", look: PillGlyph.Look(role: .button, scale: 2)).scale, 2)
    }

    /// The magnifying glass carries Browse's first-run tip, and a bar button takes a popover tip only when its label is a
    /// bare image; for a bare image the system sizes the control by the image's own width. So its image is itself the
    /// alignment width (45 pt with the system's 14), the glyph centred on it and wholly on it, in both weights and scales.
    func testTheTipCarryingImageIsTheAlignmentWidthItself() throws {
        for bold in [false, true] {
            for scale in [CGFloat(2), 3] {
                let look = PillGlyph.Look(role: .button, bold: bold, scale: scale, accent: .systemBlue)
                let what = "\(bold ? "bold " : "")at \(Int(scale))x"
                let image = PillGlyph.paddedImage(MobileTopControl.browse.symbol, look: look)
                XCTAssertEqual(image.size.width, PillGlyph.alignmentWidth, accuracy: 0.001, what)
                XCTAssertEqual(image.size.width + PillGlyph.itemPadding, PillGlyph.itemWidth, accuracy: 0.001, what)
                XCTAssertEqual(image.scale, scale, what)
                XCTAssertEqual(image.renderingMode, .alwaysOriginal, "drawn in the accent, \(what)")
                let symbol = try XCTUnwrap(PillGlyph.symbol(MobileTopControl.browse.symbol, look: look))
                let left = PillGlyph.widening(of: symbol, scale: scale).left - symbol.alignmentRectInsets.left
                XCTAssertGreaterThanOrEqual(left, 0, "not clipped on the left, \(what)")
                XCTAssertLessThanOrEqual(left + symbol.size.width, image.size.width + 0.001, "nor on the right, \(what)")
            }
        }
        XCTAssertFalse(PillGlyph.paddedImage("magnifyingglass", look: PillGlyph.Look(role: .button))
                           === PillGlyph.image("magnifyingglass", look: PillGlyph.Look(role: .button)),
                       "kept apart from the widened symbol in the cache")
    }

    /// Brief 184 (N5): each control is 45 pt in the system's own bar, and Browse keeps both of its controls in it (a
    /// wider control pushed the gear into the system's overflow menu). Browse is hosted in a window as the iPhone shows
    /// it and its bar's buttons are measured.
    func testEachControlIs45PtAndBrowseKeepsBoth() throws {
        let container = ModelContainerFactory.preview()
        let root = NavigationStack {
            BrowseView()
                .environment(\.mobileChrome, MobileChrome(control: .settings))
        }
        .environment(PopoutController())
        .modelContainer(container)
        // A window in the test host's own scene: a window with none shows no bar.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        let bar = try XCTUnwrap(all(window).compactMap { $0 as? UINavigationBar }.first, "Browse's bar")
        let identified = all(bar).filter { ["browseNew", "settingsButton"].contains($0.accessibilityIdentifier ?? "") }
        let buttons = all(bar).filter { String(describing: type(of: $0)).contains("ButtonBarButton") }
            .map { $0.convert($0.bounds, to: window) }
            .filter { $0.minX > 200 && $0.width > 30 }
        XCTAssertEqual(buttons.count, 2, "Browse keeps both controls in its bar: \(buttons), \(identified)")
        for frame in buttons {
            XCTAssertEqual(frame.width, PillGlyph.itemWidth, accuracy: 0.5, "\(frame)")
        }
    }

    /// The glyphs are `PillGlyph`'s only in the toolbar group; the Duo's title row and the Mac keep the symbol.
    func testPillIconUsesTheImageOnlyInTheToolbarGroup() {
        XCTAssertFalse(EnvironmentValues().pillGlyphs, "off unless screenChrome's group sets it")
        let plain = PillIcon(title: "View options", systemImage: "line.3.horizontal.decrease").labelStyle(.iconOnly)
        let inGroup = plain.environment(\.pillGlyphs, true)
        XCTAssertNotNil(ImageRenderer(content: plain).uiImage)
        XCTAssertNotNil(ImageRenderer(content: inGroup).uiImage)
    }
    #endif

    func testTopRightControlsLookAndRead() {
        XCTAssertEqual(MobileTopControl.browse.symbol, "magnifyingglass")
        XCTAssertEqual(MobileTopControl.browse.title, "Browse")
        XCTAssertEqual(MobileTopControl.browse.identifier, "browseButton")
        XCTAssertEqual(MobileTopControl.settings.symbol, "gearshape")
        XCTAssertEqual(MobileTopControl.settings.title, "Settings")
        XCTAssertEqual(MobileTopControl.settings.identifier, "settingsButton")
    }

    func testViewOptionsMenuRendersWithTheScreensItems() {
        let view = ViewOptionsMenu { Toggle("Show completed", isOn: .constant(true)) }
            .environment(\.screenMenuItems, AnyView(Button("Review Inbox…") {}))
            .frame(width: 200, height: 60)
            .preferredColorScheme(.dark)
        XCTAssertNotNil(ImageRenderer(content: view).cgImage)
    }

    func testScreenOptionButtonRendersAloneAndWithItems() {
        let plain = ScreenOptionButton(action: {}) { Image(systemName: "speaker.wave.2") }
        XCTAssertNotNil(ImageRenderer(content: plain.frame(width: 60, height: 60)).cgImage)
        let withItems = plain.environment(\.screenMenuItems, AnyView(Button("Add Switch…") {}))
        XCTAssertNotNil(ImageRenderer(content: withItems.frame(width: 60, height: 60)).cgImage)
    }

    func testViewOptionsMenuRenders() {
        let view = ViewOptionsMenu { Toggle("Show completed", isOn: .constant(true)) }
            .frame(width: 200, height: 60)
            .preferredColorScheme(.dark)
        XCTAssertNotNil(ImageRenderer(content: view).cgImage)
    }

    func testSyncBoltShapesSayTheState() {
        let now = Date()
        // 15% larger than the original 11 pt (George, brief 54), its tap frame grown with it.
        XCTAssertEqual(SyncBolt.size, 12.65, accuracy: 0.001)
        XCTAssertEqual(SyncBolt.frame.width, 16)
        XCTAssertEqual(SyncBolt.frame.height, 23)
        XCTAssertEqual(SyncBolt.look(for: .synced(now), now: now).symbol, "bolt.fill", "synced: filled")
        XCTAssertEqual(SyncBolt.look(for: .syncing).symbol, "bolt", "syncing: hollow")
        XCTAssertEqual(SyncBolt.look(for: .offline).symbol, "bolt.slash.fill", "offline: struck through")
        XCTAssertEqual(SyncBolt.look(for: .synced(now.addingTimeInterval(-2 * SyncBolt.staleAfter)), now: now).symbol,
                       "bolt.slash.fill", "stale: struck through")
        XCTAssertEqual(SyncBolt.look(for: .synced(now), now: now).color, Theme.bolt, "the theme's bolt pastel, not the accent")
        XCTAssertEqual(SyncBolt.look(for: .notSignedIn, everSignedIn: true).color, HITColor.dueOverdue)
        XCTAssertEqual(SyncBolt.look(for: .offline).color, Theme.secondaryText)
    }

    /// The Mac's and iPad's second toolbar control is the gear that opens Settings (brief 99), iPhone's gear on Browse in
    /// symbol, words and identifier; a screen's own items render in the view options instead.
    func testSettingsGearRendersAndEveryScreensItemsRenderInTheViewOptions() {
        let gear = SettingsGearButton {}.frame(width: 60, height: 60).preferredColorScheme(.dark)
        XCTAssertNotNil(ImageRenderer(content: gear).cgImage, "the gear didn't render")
        for tab in MobileTab.allCases {
            let view = ViewOptionsMenu { Toggle("Show completed", isOn: .constant(true)) }
                .environment(\.screenMenuItems, AnyView(Button(tab.title) {}))
                .frame(width: 200, height: 60)
                .preferredColorScheme(.dark)
            XCTAssertNotNil(ImageRenderer(content: view).cgImage, "\(tab.title)'s view options didn't render")
        }
    }

    #if os(iOS)
    // MARK: Browse (brief 35)

    /// Brief 184 (George, 2026-12-01: "Put Settings below the Quick Add guide on iOS"): Settings is Browse's last row.
    func testBrowseEndsWithCompletedThenTheGuideThenSettings() {
        XCTAssertEqual(BrowseView.lastRows, [.completed, .quickAddGuide, .settings], "no Flipboard row: it is a tab now")
        XCTAssertEqual(BrowseView.lastRows.map(\.title), ["Completed", "Quick add guide", "Settings"])
        XCTAssertEqual(BrowseView.lastRows.map(\.symbol), ["checkmark.circle", "questionmark.circle", "gearshape"])
    }

    // MARK: Browse's top left (brief 40)

    func testBrowseProfileShowsTheNameThenTheFirstNameThenTheAvatar() {
        let tenPerCharacter: (String) -> CGFloat = { CGFloat($0.count) * 10 }
        func fit(_ name: String?, _ width: CGFloat = 100) -> BrowseProfileButton.Fit {
            BrowseProfileButton.fit(name: name, maxWidth: width, width: tenPerCharacter)
        }
        XCTAssertEqual(fit("George"), .name("George"))
        XCTAssertEqual(fit("George Thornton"), .name("George"), "too long: the first name")
        XCTAssertEqual(fit("George Thornton", 150), .name("George Thornton"), "15 characters: fits exactly")
        XCTAssertEqual(fit("Bartholomew Fitzgerald"), .avatarOnly, "not even the first name fits")
        XCTAssertEqual(fit("  George  "), .name("George"), "trimmed")
        XCTAssertEqual(fit(nil, 130), .prompt("Add your name"), "no profile yet")
        XCTAssertEqual(fit("   ", 130), .prompt("Add your name"))
        XCTAssertEqual(fit(nil), .prompt("Add name"), "the short prompt where the long one doesn't fit")
        XCTAssertEqual(fit(nil, 40), .avatarOnly)
        XCTAssertNil(BrowseProfileButton.Fit.avatarOnly.text)
    }

    func testBrowseProfileMeasuresWithItsOwnFont() {
        let short = BrowseProfileButton.textWidth("Al")
        let long = BrowseProfileButton.textWidth("Alexandria")
        XCTAssertGreaterThan(short, 0)
        XCTAssertGreaterThan(long, short)
        // Measured on an iPhone 17 (2026-11-04): the name's first ten characters (80 pt) kept Browse's New and gear, its
        // first eleven (94 pt) pushed the gear into a "…" overflow. The room leaves a margin for an iPhone 16.
        func real(_ name: String?) -> BrowseProfileButton.Fit {
            BrowseProfileButton.fit(name: name, maxWidth: BrowseProfileButton.maxNameWidth, width: BrowseProfileButton.textWidth)
        }
        XCTAssertLessThan(BrowseProfileButton.maxNameWidth, 80)
        XCTAssertEqual(real("George"), .name("George"))
        XCTAssertEqual(real("George Thornton"), .name("George"))
        XCTAssertEqual(real(nil), .prompt("Add name"))
    }
    #endif
}
