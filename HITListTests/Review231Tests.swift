import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// Review 231: Review Inbox's card with a description on a short screen and at a large text size.
@MainActor
final class Review231Tests: XCTestCase {
    private let notes = (1...10).map { "Line \($0) of the description" }.joined(separator: "\n")

    private func height(_ view: some View, in size: CGSize) -> CGFloat {
        #if os(macOS)
        NSHostingController(rootView: view).sizeThatFits(in: size).height
        #else
        UIHostingController(rootView: view).sizeThatFits(in: size).height
        #endif
    }

    /// The card gives the description what the title and "Edit…" leave. 1.0.2's text took no more than that and ended in "…".
    func testTheDescriptionTakesNoMoreRoomThanTheCardHas() {
        let room = CGSize(width: 300, height: 70)
        XCTAssertLessThanOrEqual(height(Text(notes).font(HITType.callout).lineLimit(8), in: room), room.height, "as 1.0.2 showed it")
        XCTAssertLessThanOrEqual(height(NotesPreview(notes: notes), in: room), room.height, "as it is shown now")
    }
}
