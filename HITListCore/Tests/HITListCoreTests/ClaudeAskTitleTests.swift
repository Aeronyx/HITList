import XCTest
@testable import HITListCore

/// Brief 216, second round: a request that names a task changes that very task or nothing. What counts as the same title,
/// what was done within the hour, and what is only offered.
final class ClaudeAskTitleTests: XCTestCase {
    private let now = Fixed.now

    private func tasks(_ titles: [String]) -> [ClaudeAskMeaning.Candidate] {
        titles.enumerated().map { .init(id: "\($0.offset)", title: $0.element) }
    }

    private func meaning(_ asked: String, open: [String], lately: [ClaudeAskMeaning.Candidate] = [], writes: [ClaudeAskWrite] = [],
                         gone: Set<String> = [], completed: [String] = []) -> ClaudeAskMeaning {
        ClaudeAskMeaning.of(asked, open: tasks(open), lately: lately, writes: writes, isSeen: { !gone.contains($0.id) }) { tasks(completed) }
    }

    // MARK: The same title

    func testATitleIsTheSameWhateverItsCapitalsSpacesAndEndMarks() {
        for asked in ["Buy milk", "buy  MILK", " Buy milk.", "“Buy milk”", "Buy milk!", "Buy\u{00A0}milk", "Buy\u{200B} milk"] {
            XCTAssertEqual(meaning(asked, open: ["Call Sam", "Buy milk"]), .one(1), asked)
        }
        XCTAssertEqual(meaning("Really", open: ["¿Really?"]), .one(0))
        XCTAssertEqual(meaning("???", open: ["???"]), .one(0), "a title of nothing but marks is all of them")
    }

    /// Everything else counts. Each pair is two tasks; asked for the one, the other is at most offered.
    func testEmojiSymbolsAccentsAndEveryWordCount() {
        for (asked, other) in [("📞 Mom", "🎁 Mom"), ("Study C#", "Study C++"), ("Study C", "Study C#"), ("Pay $50", "Pay €50"), ("My taxes", "Taxes"),
                               ("The dentist", "Dentist"), ("Résumé", "Resume"), ("Sam’s change", "Sams change"), ("Buy milk (2)", "Buy milk (3)"),
                               ("Plan B+", "Plan B"), ("50% off", "50 off"), ("Buy oat milk", "Buy oat-milk"), ("the task Buy milk", "Buy milk")] {
            for (one, two) in [(asked, other), (other, asked)] {
                switch meaning(one, open: [two]) {
                case .near([0]), .none: break
                case let wrong: XCTFail("“\(one)” was taken for “\(two)”: \(wrong)")
                }
            }
        }
    }

    /// Two tasks that differ in a mark at the end are told apart by it, done or not.
    func testAMarkAtTheEndTellsTwoTasksApart() {
        XCTAssertEqual(meaning("Mom!", open: ["Mom?", "Mom!"]), .one(1))
        XCTAssertEqual(meaning("Mom", open: ["Mom?", "Mom!"]), .choose([0, 1]))
        XCTAssertEqual(meaning("Mom!", open: ["Mom?"], completed: ["Mom!"]), .done(0))
    }

    /// What a reply cut short is not the whole title, though another task may have just that much for its own.
    func testATitleCutShortIsNotTheTitle() {
        for asked in ["Buy milk…", "Buy milk..."] {
            XCTAssertEqual(meaning(asked, open: ["Buy milk", "Buy milk and eggs"]), .near([0, 1]), asked)
        }
        XCTAssertEqual(meaning("Wait…", open: ["Wait..."]), .one(0), "but for one that ends so")
    }

    func testOneTitleOnSeveralTasksIsNeverSettledHere() {
        XCTAssertEqual(meaning("Buy milk", open: ["Buy milk", "Call Sam", "buy milk"]), .choose([0, 2]))
    }

    // MARK: Done already

    func testATitleThatIsDoneIsDone() {
        XCTAssertEqual(meaning("Buy milk", open: ["Call Sam", "Buy oat milk"], completed: ["Old", "Buy milk", "Buy milk"]), .done(1))
        XCTAssertEqual(meaning("Buy milk", open: ["Buy milk"], completed: ["Buy milk"]), .one(0), "done last week, and here again")
    }

    /// Done within the hour, by anyone, with another open one of the same title: which is meant is asked, not guessed.
    func testDoneWithinTheHourNeverFallsThroughToAnotherOfItsTitle() {
        let lately = [ClaudeAskMeaning.Candidate(id: "x", title: "Buy milk")]
        XCTAssertEqual(meaning("buy milk", open: ["Buy milk"], lately: lately), .choose([0]))
        XCTAssertEqual(meaning("Buy milk", open: ["Buy milk"], lately: [.init(id: "x", title: "Call Sam")]), .one(0))
        XCTAssertEqual(meaning("Buy milk", open: ["Buy milk"], lately: [.init(id: "0", title: "Buy milk")]), .one(0), "itself, put back by Undo")
    }

    /// What this action did itself: the same for a task it renamed, whose old title is on nothing any more.
    func testWhatWasDoneFromHereWithinTheHourIsToldSo() {
        for kind in [ClaudeAskWrite.Kind.done, .moved, .renamed] {
            let write = ClaudeAskWrite(kind, id: "x", title: "Drive to Boston", due: nil, at: now)
            XCTAssertEqual(meaning("drive to boston.", open: ["Drive"], writes: [write]), .changed(write))
            XCTAssertEqual(meaning("Drive to Boston", open: ["Drive to Boston"], writes: [write]), .choose([0]))
            XCTAssertEqual(meaning("Drive", open: ["Drive"], writes: [write]), .one(0))
        }
        // A repeating task is still there, and is the one that is meant.
        let again = ClaudeAskWrite(.done, id: "0", title: "Water the fern", due: "2026-11-04", at: now)
        XCTAssertEqual(meaning("Water the fern", open: ["Water the fern"], writes: [again]), .one(0))
    }

    /// Hidden or deleted since, a task answers for nothing: it is as one that never was, near titles and done ones included.
    /// Only another open task of its title is not taken for it.
    func testATaskGoneSinceIsAsOneThatNeverWas() {
        for kind in [ClaudeAskWrite.Kind.done, .moved, .renamed] {
            let write = ClaudeAskWrite(kind, id: "x", title: "Buy the ring", due: nil, at: now)
            XCTAssertEqual(meaning("Buy the ring", open: ["Call Sam"], writes: [write], gone: ["x"]), .none)
            XCTAssertEqual(meaning("Buy the ring", open: ["Buy the ring for the curtain"], writes: [write], gone: ["x"]), .near([0]))
            XCTAssertEqual(meaning("Buy the ring", open: [], writes: [write], gone: ["x"], completed: ["Buy the ring"]), .done(0))
            XCTAssertEqual(meaning("Buy the ring", open: ["Buy the ring"], writes: [write], gone: ["x"]), .choose([0]))
        }
        // One that is seen still answers, whatever was done to one that is gone.
        let seen = ClaudeAskWrite(.done, id: "s", title: "Buy the ring", due: nil, at: now), gone = ClaudeAskWrite(.done, id: "x", title: "Buy the ring", due: nil, at: now)
        XCTAssertEqual(meaning("Buy the ring", open: [], writes: [seen, gone], gone: ["x"]), .changed(seen))
    }

    func testAWriteIsKeptForAnHourByNumbersAndNotWords() throws {
        let write = ClaudeAskWrite(.done, id: "x", title: "Counsellor notes", due: nil, at: now)
        XCTAssertFalse(write.isLate(at: now.addingTimeInterval(3_600)))
        XCTAssertTrue(write.isLate(at: now.addingTimeInterval(3_601)))
        XCTAssertFalse(write.isLate(at: now.addingTimeInterval(-60)), "a clock set back")
        let stored = try JSONEncoder().encode([write])
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).localizedCaseInsensitiveContains("counsellor"))
        XCTAssertEqual(try JSONDecoder().decode([ClaudeAskWrite].self, from: stored), [write])
        let later = ClaudeAskWrite(.moved, id: "y", title: "Buy milk", due: nil, at: now.addingTimeInterval(3_700))
        XCTAssertEqual(ClaudeAskWrite.adding(later, to: [write], at: later.at), [later])
    }

    // MARK: Likenesses

    func testALikeTitleIsOfferedAndNeverTaken() {
        let titles = ["Call the dentist", "Buy milk", "Dentist appointment", "Milk the cow", "Read"]
        XCTAssertEqual(meaning("dentist", open: titles), .near([0, 2]))
        XCTAssertEqual(meaning("buy milk and eggs", open: titles), .near([1]), "the title inside the words")
        XCTAssertEqual(meaning("plumber", open: titles), .none)
        XCTAssertEqual(meaning("the", open: titles), .none, "a word like “the” is no likeness")
        XCTAssertEqual(meaning("", open: titles), .none)
        XCTAssertEqual(meaning("dentist", open: (1...9).map { "Dentist visit \($0)" }), .near([0, 1, 2, 3, 4]), "a few, not all")
    }

    /// Claude has seen a title as a reply writes it: that form is offered, first, and taken for none.
    func testATitleAsAReplyShowsItIsOffered() {
        XCTAssertEqual(meaning("Pack for 26 Dec 2026", open: ["Pack", "Pack for 2026-12-26"]), .near([1, 0]))
        XCTAssertEqual(meaning("Mom’s 60’th birthday", open: ["Call Mom", "Mom’s 60th birthday"]), .near([1]), "as it is beside a code")
        XCTAssertEqual(meaning("Pay invoice (number)", open: ["Pay", "Pay invoice 1043", "Pay invoice 1044"]), .near([1, 2, 0]))
        let long = String(repeating: "Read the long report ", count: 12)
        XCTAssertEqual(meaning(ClaudeAskMask.plain(long, atMost: ClaudeAskReply.titleLengths[0]), open: ["Eat", long]), .near([1]))
    }
}
