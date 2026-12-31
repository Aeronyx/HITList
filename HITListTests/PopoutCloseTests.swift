import XCTest
import SwiftUI
import SwiftData
@testable import HITList

/// Closing a popout never drops typing in one tap (George's rule, extended to the Mac and iPad panels
/// in round 10 after session 41's report): the quick-add card's ×, Esc and backdrop ask Discard when it
/// has content, and a click on the editor panel's backdrop asks when the editor has typing to lose.
@MainActor
final class PopoutCloseTests: XCTestCase {
    // MARK: Quick-add card

    func testAnEmptyCardJustCloses() {
        XCTAssertEqual(PopoutHost.closeStep(hasContent: false, confirming: false, sinceOffered: 99), .close)
    }

    func testACardWithContentAsksFirstThenCloses() {
        XCTAssertEqual(PopoutHost.closeStep(hasContent: true, confirming: false, sinceOffered: 99), .askDiscard)
        XCTAssertEqual(PopoutHost.closeStep(hasContent: true, confirming: true, sinceOffered: 1), .close,
                       "× (or Esc) again with Discard on show closes")
    }

    func testOneEscPressNeverAsksAndDiscardsAtOnce() {
        // On the Mac a single Esc reaches the ×'s shortcut and the exit command.
        XCTAssertEqual(PopoutHost.closeStep(hasContent: true, confirming: true, sinceOffered: 0.05), .ignore)
    }

    // MARK: Editor panel backdrop

    func testTheBackdropClosesTheEditorWhenNothingIsTyped() {
        let dismissGuard = PanelDismissGuard()
        var asked = 0
        dismissGuard.onAttempt = { asked += 1 }
        XCTAssertFalse(dismissGuard.attempt(), "inactive: the host closes the panel")
        XCTAssertEqual(asked, 0)
    }

    func testTheBackdropAsksWhenTheEditorHasTyping() {
        let dismissGuard = PanelDismissGuard()
        var asked = 0
        dismissGuard.isActive = true
        dismissGuard.onAttempt = { asked += 1 }
        XCTAssertTrue(dismissGuard.attempt(), "active: the editor asks Discard instead")
        XCTAssertEqual(asked, 1)
    }

    #if os(macOS)
    /// They outlive the windows' views: a card that is still on its way out asks its store once more, and a store that is gone ends the test
    /// process two tests later (GitHub's macOS 26, 2026-12-31).
    private static var kept: [ModelContainer] = []

    /// The real editor in a window, as the host shows it: with nothing typed the guard is off, and it stays off
    /// when the task is renamed under the open editor (another device's edit arriving: nothing was typed, there
    /// is nothing to lose, and Confirm no longer writes the old title back: round 28, the sync review's finding 5).
    /// With typing (here an editor that starts from typing carried over from another editor) it is on, and a
    /// backdrop click asks instead of closing.
    func testTheEditorPanelArmsTheGuardFromItsDirtyCheck() throws {
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        let context = container.mainContext
        let task = TaskItem(title: "Buy milk", notes: "")
        context.insert(task)
        try context.save()
        let popouts = PopoutController()
        popouts.open(task)

        func window(_ carryOver: EditorCarryOver?, _ dismissGuard: PanelDismissGuard) -> NSWindow {
            let root = TaskPopout(task: task, carryOver: carryOver)
                .environment(\.panelDismissGuard, dismissGuard)
                .environment(popouts)
                .modelContainer(container)
                .frame(width: 560, height: 600)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: root)
            return window
        }

        let quiet = PanelDismissGuard()
        let first = window(nil, quiet)
        spin()
        XCTAssertFalse(quiet.isActive, "nothing typed")
        task.title = "Buy oat milk"
        spin()
        XCTAssertFalse(quiet.isActive, "renamed under the editor, nothing typed: nothing to lose")
        first.close()

        var typed = TaskEditorDraft(task: task)
        typed.title = "Buy oat milk and bread"
        let carry = EditorCarryOver()
        carry.keep(typed, showsNotes: false, for: task)
        XCTAssertNotNil(carry.kept(for: task.id), "typing to carry over")
        let dismissGuard = PanelDismissGuard()
        let second = window(carry, dismissGuard)
        defer { second.close() }
        spin(until: { dismissGuard.isActive })
        XCTAssertTrue(dismissGuard.isActive, "the draft holds typing: there is something to lose")
        XCTAssertTrue(dismissGuard.attempt())
        XCTAssertTrue(popouts.state.isTaskOpen, "the click asked; the editor is still open")
    }

    private func spin(until done: () -> Bool = { false }, for seconds: TimeInterval = 0.5) {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    #endif
}
