#if os(macOS)
import XCTest
import AppKit
@testable import HITList

/// Brief 193: the red button puts the window away in two steps. First the window leaves the screen (fully transparent),
/// with nothing else done, so nothing SwiftUI does for a scene going to the background can hold it on screen; a turn of
/// the run loop later it is ordered out, and SwiftUI's background, the scene-phase hook and all that follows run as
/// before. A return in between keeps it where it is. The windows here sit far off every display and are never key.
@MainActor
final class MacWindowKeeperTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.orderOut(nil) }
        windows = []
    }

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 300, height: 200),
                              styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        windows.append(window)
        return window
    }

    /// Lets the main queue run what was put on it.
    private func nextTurn() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    func testTheWindowLeavesTheScreenBeforeItIsOrderedOut() async {
        let keeper = MacWindowKeeper()
        let window = window()
        keeper.adopt(window)
        XCTAssertFalse(keeper.shouldClose(window), "put away, not closed")
        // At once: transparent, still ordered in, so SwiftUI has heard nothing yet.
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertTrue(window.isVisible, "ordered out only on the next turn")
        await nextTurn()
        XCTAssertFalse(window.isVisible, "ordered out")
        XCTAssertEqual(window.alphaValue, 1, "opaque again for its return")
        XCTAssertTrue(keeper.reopen())
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertFalse(keeper.reopen(), "nothing hidden any more")
    }

    func testAReturnBeforeTheTurnKeepsTheWindowWhereItIs() async {
        let keeper = MacWindowKeeper()
        let window = window()
        keeper.adopt(window)
        XCTAssertFalse(keeper.shouldClose(window))
        XCTAssertTrue(keeper.reopen())
        XCTAssertEqual(window.alphaValue, 1)
        await nextTurn()
        XCTAssertTrue(window.isVisible, "the late order-out is not carried out after a return")
        XCTAssertEqual(window.alphaValue, 1)
    }

    func testASecondWindowClosesAsBefore() {
        let keeper = MacWindowKeeper()
        let first = window(), second = window()
        keeper.adopt(first)
        keeper.adopt(second)
        XCTAssertTrue(keeper.shouldClose(first), "another window of the app is on screen")
        XCTAssertEqual(first.alphaValue, 1, "a real close is left to AppKit")
    }

    /// A window in full screen closes as before (hiding it would leave an empty Space). The window says it is in full
    /// screen through its style mask, which is all the keeper reads; a test cannot take a window into full screen.
    func testAFullScreenWindowClosesAsBefore() {
        let keeper = MacWindowKeeper()
        let window = FullScreenWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 300, height: 200),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        windows.append(window)
        keeper.adopt(window)
        XCTAssertTrue(window.styleMask.contains(.fullScreen))
        XCTAssertTrue(keeper.shouldClose(window), "closes, as before")
        XCTAssertEqual(window.alphaValue, 1)
    }

    /// Review of brief 193, finding 6: a window with a sheet closes as before, not made transparent.
    func testAWindowWithASheetClosesAsBefore() async {
        let keeper = MacWindowKeeper()
        let window = window()
        keeper.adopt(window)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 80), styleMask: [.titled],
                             backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        window.beginSheet(sheet, completionHandler: nil)
        XCTAssertNotNil(window.attachedSheet)
        XCTAssertTrue(keeper.shouldClose(window), "closes, as before")
        XCTAssertEqual(window.alphaValue, 1)
        window.endSheet(sheet)
        sheet.orderOut(nil)
    }

    /// Review of brief 193, finding 1: the window server still hit-tests a window whose alpha is 0, so until it is
    /// ordered out a click meant for what is behind would land in the invisible window.
    func testTheTransparentWindowTakesNoClicks() async {
        let keeper = MacWindowKeeper()
        let window = window()
        keeper.adopt(window)
        XCTAssertFalse(keeper.shouldClose(window))
        XCTAssertTrue(window.ignoresMouseEvents, "a click on the empty place goes to the window behind")
        await nextTurn()
        XCTAssertFalse(window.ignoresMouseEvents, "ordered out, and ready to take clicks when it is back")
        XCTAssertTrue(keeper.reopen())
        XCTAssertFalse(window.ignoresMouseEvents, "clickable again when it comes back")
        // A return inside the turn, too.
        XCTAssertFalse(keeper.shouldClose(window))
        XCTAssertTrue(keeper.reopen())
        XCTAssertFalse(window.ignoresMouseEvents)
    }

    /// Review of brief 193, finding 2: a child window (the completion's flourish, Add to Calendar's toast) keeps an
    /// alpha of its own; it leaves the screen with its parent, and is opaque again when the parent is back.
    func testAChildWindowLeavesTheScreenWithItsParent() async {
        let keeper = MacWindowKeeper()
        let parent = window(), child = window()
        parent.addChildWindow(child, ordered: .above)
        keeper.adopt(parent)
        XCTAssertFalse(keeper.shouldClose(parent))
        XCTAssertEqual(parent.alphaValue, 0)
        XCTAssertFalse(child.isVisible && child.alphaValue > 0.01, "the child is not drawn while its parent is transparent")
        await nextTurn()
        XCTAssertFalse(child.isVisible, "ordered out with its parent")
        XCTAssertEqual(child.alphaValue, 1, "opaque again for its return")
        XCTAssertTrue(keeper.reopen())
        XCTAssertEqual(child.alphaValue, 1)
        // A return inside the turn.
        XCTAssertFalse(keeper.shouldClose(parent))
        XCTAssertEqual(child.alphaValue, 0)
        XCTAssertTrue(keeper.reopen())
        XCTAssertEqual(child.alphaValue, 1)
    }
}

/// A window that says it is in full screen (`testAFullScreenWindowClosesAsBefore`).
private final class FullScreenWindow: NSWindow {
    override var styleMask: NSWindow.StyleMask {
        get { super.styleMask.union(.fullScreen) }
        set { super.styleMask = newValue.subtracting(.fullScreen) }
    }
}
#endif
