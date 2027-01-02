import XCTest
import HITListCore
@testable import HITList

/// The review of brief 248: what goes through the second way into the settings (`AppGroup.notes`) and is read, or taken away, through the first.
@MainActor
final class Review248NotesTests: XCTestCase {
    func testBothWaysInAgreeAtOnce() throws {
        let one = AppGroup.defaults, two = AppGroup.notes, key = "Review248.ledger", flag = "Review248.whole"
        defer { for key in [key, flag] { one.removeObject(forKey: key) } }
        for round in 0..<1_500 {
            let ledger = (0..<(round % 40)).map { "\(round).\($0)" }
            two.set(ledger, forKey: key)
            XCTAssertEqual(one.stringArray(forKey: key), ledger)
            if round % 7 == 0 {
                one.removeObject(forKey: key)
                XCTAssertNil(two.object(forKey: key), "taken away through the first (an account that changes)")
            }
            if round % 2 == 0 { two.set(true, forKey: flag) } else { two.removeObject(forKey: flag) }
            XCTAssertEqual(one.bool(forKey: flag), round % 2 == 0)
        }
    }

    /// The reminders' plan runs beside everything else: a write on one thread is there for a reader on another, through either way.
    func testFromOtherThreadsToo() {
        let one = AppGroup.defaults, two = AppGroup.notes, key = "Review248.threads"
        defer { one.removeObject(forKey: key) }
        for round in 0..<300 {
            let written = expectation(description: "\(round)")
            DispatchQueue.global().async {
                two.set(round, forKey: key)
                let read = one.integer(forKey: key)
                DispatchQueue.main.async {
                    XCTAssertEqual(read, round)
                    XCTAssertEqual(one.integer(forKey: key), round)
                    written.fulfill()
                }
            }
            wait(for: [written], timeout: 30)
        }
    }

    /// The text of an open card, kept by a build before this one and read by this one, and the other way round.
    func testADraftIsReadByEitherWay() {
        let card = UUID(), draft = QuickAddDraft(context: .today, text: "Buy milk tomorrow")
        QuickAddDraftStore.save(draft, card: card, to: AppGroup.defaults, storeName: "Review248")
        XCTAssertEqual(QuickAddDraftStore.draft(for: card, from: AppGroup.notes, storeName: "Review248"), draft)
        QuickAddDraftStore.clear(card: card, from: AppGroup.notes, storeName: "Review248")
        XCTAssertNil(QuickAddDraftStore.load(from: AppGroup.defaults, storeName: "Review248"))
        QuickAddDraftStore.save(draft, card: card, to: AppGroup.notes, storeName: "Review248")
        XCTAssertEqual(QuickAddDraftStore.load(from: AppGroup.defaults, storeName: "Review248")?.cardID, card)
        QuickAddDraftStore.clear(from: AppGroup.defaults, storeName: "Review248")
        XCTAssertNil(QuickAddDraftStore.load(from: AppGroup.notes, storeName: "Review248"))
    }
}
