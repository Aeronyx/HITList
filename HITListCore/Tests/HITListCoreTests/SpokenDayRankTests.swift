import XCTest
@testable import HITListCore

/// Ranks and names (brief 195, review round 1, finding 4). A rank noun after an ordinal keeps it a word, as "first thing"
/// does: "Finish the December first draft", "Help May third grade homework". And the months that are names too (April,
/// May, June, August) follow one rule for every ordinal: a date only after a word that says a day is coming, or where
/// the month or the ordinal opens the text or a sentence.
final class SpokenDayRankTests: XCTestCase {
    func parser() -> QuickAddParser { QuickAddParser(now: Fixed.date(2026, 10, 21, 9, 0), calendar: Fixed.calendar) }

    func testTheListNamesEveryRank() {
        XCTAssertEqual(QuickAddParser.rankNouns, [
            "thing", "things", "grade", "grades", "time", "times", "anniversary", "birthday", "floor", "draft", "half", "place",
            "round", "quarter", "inning", "class", "edition", "aid", "century", "street", "avenue", "person", "prize", "step",
            "chapter", "season", "episode", "period", "semester", "week", "year", "date", "choice", "lady", "base", "string",
            "team", "row", "seat", "gear", "wheel", "cousin", "generation", "degree", "amendment", "lieutenant", "mate",
            // Review round 2, finding 7, and their kind from the corpora.
            "opinion", "opinions", "hand", "party", "thoughts", "sense", "note", "notes", "hour", "hole", "reunion",
            "responder", "responders", "rate", "nature", "language", "act",
        ])
        XCTAssertNil(parser().parse("Remind me April second opinion").dueDate)
        XCTAssertEqual(parser().parse("Remind me April second opinion").title, "Remind me April second opinion")
        for rank in QuickAddParser.rankNouns {
            let line = "Finish the December first \(rank)"
            XCTAssertNil(parser().parse(line).dueDate, line)
        }
    }

    func testARankKeepsTheOrdinalAWord() {
        for line in ["Finish the December first draft", "Help May third grade homework", "March fourth floor protest",
                     "Buy gift for June tenth anniversary", "Call August fifth time this week",
                     "Plan the December second half schedule", "October twentieth century history essay",
                     "Call mom on December first thing tomorrow"] {
            let r = parser().parse(line)
            let ordinals = ["first", "second", "third", "fourth", "fifth", "tenth", "twentieth"]
            XCTAssertFalse(r.tokens.contains { token in ordinals.contains { token.text.lowercased().contains($0) } }, line)
        }
        // A mark ends the ordinal: "December first, draft the letter" is December 1.
        assertDate(parser().parse("December first, draft the letter").dueDate, 2026, 12, 1)
        // Not a rank: "December twentieth party" is December 20.
        assertDate(parser().parse("Holiday party December twentieth").dueDate, 2026, 12, 20)
    }

    /// One rule for April, May, June and August, whatever the ordinal: "Call mom June third" is no date, as "Call mom June
    /// second" was not; "on June third", "by May fifth" and "June third call the dentist" are.
    func testTheNameMonthsFollowOneRule() {
        let p = parser()
        for month in ["April", "May", "June", "August"] {
            for ordinal in ["first", "second", "third", "fifth", "twentieth", "thirtieth"] {
                let mid = "Call mom \(month) \(ordinal)"
                XCTAssertNil(p.parse(mid).dueDate, mid)
                for read in ["Call mom on \(month) \(ordinal)", "Pay taxes by \(month) \(ordinal)", "\(month) \(ordinal) call the dentist",
                             "Lunch. \(month) \(ordinal), call mom", "Call mom due \(month) \(ordinal)"] {
                    XCTAssertNotNil(p.parse(read).dueDate, read)
                }
            }
        }
        // "Remind me" says a day is coming too (the corpus: "Remind me June fourth to renew passport").
        assertDate(p.parse("Remind me June fourth to renew passport").dueDate, 2027, 6, 4)
        XCTAssertEqual(p.parse("Remind me June fourth to renew passport").title, "Renew passport")
        XCTAssertNil(p.parse("Have Sam remind June fourth").dueDate)
        // The other months read where they stand.
        assertDate(p.parse("Call mom December third").dueDate, 2026, 12, 3)
        assertDate(p.parse("Call mom March third").dueDate, 2027, 3, 3)
    }
}
