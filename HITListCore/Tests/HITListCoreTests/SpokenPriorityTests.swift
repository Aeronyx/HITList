import XCTest
@testable import HITListCore

/// A priority said aloud (brief 195): "p one" to "p four" read as "p1" to "p4" do, where "priority one" is read (where
/// the words end: the end of the text, a mark, a dash or another phrase), and nowhere else. "priority one" was read
/// already (brief 175). "p 1" in digits is typed, not said, and stays as 0.9.21 reads it.
final class SpokenPriorityTests: XCTestCase {
    static let moments = [(7, 0), (13, 0), (18, 30), (23, 50)].map { Fixed.date(2026, 12, 31, $0.0, $0.1) }

    func parser(_ now: Date = Fixed.now) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    func testTheListNamesEveryLevel() {
        XCTAssertEqual(QuickAddParser.priorityLevelWords, ["one": 1, "two": 2, "three": 3, "four": 4])
        XCTAssertEqual(QuickAddParser.priorityLeads, ["priority", "p"])
        for (word, level) in QuickAddParser.priorityLevelWords {
            XCTAssertEqual(QuickAddParser.spokenPriority(["p", word], at: 0), Priority(rawValue: level), word)
            XCTAssertEqual(QuickAddParser.spokenPriority(["P", word.capitalized], at: 0), Priority(rawValue: level), word)
            // A mark after it, as after "p1" ("p1," is a word in 0.9.21): not read. "priority one," is, as since brief 175.
            XCTAssertNil(QuickAddParser.spokenPriority(["p", word + ","], at: 0), word)
            XCTAssertNil(QuickAddParser.spokenPriority(["p.", word], at: 0), word)
            XCTAssertEqual(QuickAddParser.spokenPriority(["priority", word + ","], at: 0), Priority(rawValue: level), word)
            XCTAssertEqual(QuickAddParser.spokenPriority(["priority", word], at: 0), Priority(rawValue: level), word)
            XCTAssertEqual(QuickAddParser.spokenPriority(["priority", "\(level)"], at: 0), Priority(rawValue: level), word)
            XCTAssertNil(QuickAddParser.spokenPriority(["p", "\(level)"], at: 0), "\"p \(level)\" is typed, not said")
        }
        for word in ["five", "zero", "none", "1st", "won"] {
            XCTAssertNil(QuickAddParser.spokenPriority(["p", word], at: 0), word)
        }
    }

    /// Where "p one" stands, the reading equals that of "p1" in its place.
    func testTheWordsReadAsTheirDigits() {
        let sentences = ["Fix the leak {p}", "Fix the leak {p} tomorrow", "Fix the leak tomorrow at four {p}",
                         "Fix the leak {p}, then paint", "Fix the leak {p} - urgent", "Fix the leak {p} #Work @errand",
                         "Fix the leak {p} every day", "Fix the leak {p} !15m", "Fix the leak {p} remind me in an hour",
                         "Fix the leak {p} December twentieth"]
        for now in Self.moments {
            let p = parser(now)
            for sentence in sentences {
                for (word, level) in QuickAddParser.priorityLevelWords {
                    for lead in ["p", "P"] {
                        let said = sentence.replacingOccurrences(of: "{p}", with: "\(lead) \(word)")
                        let typed = sentence.replacingOccurrences(of: "{p}", with: "p\(level)")
                        let typedReading = p.parse(typed)
                        // Where neither is read ("p1, then"), each stays in the title as written.
                        let title = typedReading.title.replacingOccurrences(of: "p\(level)", with: "\(lead) \(word)")
                        SpokenHourTests().assertSameReading(p.parse(said), typedReading, title: title, said: said, typed: typed,
                                                            now: now)
                    }
                }
            }
        }
    }

    func testTheRingsLine() {
        let r = parser().parse(SpokenTask.text(from: "Task, fix the leak tomorrow p one.") ?? "")
        XCTAssertEqual(r.title, "Fix the leak")
        XCTAssertEqual(r.priority, .p1)
        XCTAssertEqual(r.tokens.map(\.text), ["tomorrow", "p one"])
        // "priority one" was read already.
        let said = parser().parse(SpokenTask.text(from: "Task, call the plumber priority one.") ?? "")
        XCTAssertEqual(said.title, "Call the plumber")
        XCTAssertEqual(said.priority, .p1)
    }

    /// Where the words go on as a name or a count, they are title words: "p one hundred test", "the P one bug".
    func testWhereItIsANameItStays() {
        for line in ["p one hundred test", "Fix the p one bug", "Buy the P one bug spray", "Rate it p five", "Vitamin p two pills",
                     "P one call mom", "Call mom p 1", "Pick the p three model"] {
            let r = parser().parse(line)
            XCTAssertEqual(r.priority, .p4, line)
            XCTAssertEqual(r.title, line, line)
        }
    }

    /// A tap on "p one" makes it plain words again.
    func testATapGivesTheWordsBack() throws {
        let text = "Fix the leak p two"
        let p = parser()
        let token = try XCTUnwrap(p.parse(text).tokens.first)
        XCTAssertEqual(token.text, "p two")
        let r = p.parse(text, switchedOff: [try XCTUnwrap(QuickAddDisabledPhrase(token, in: text))])
        XCTAssertEqual(r.title, "Fix the leak p two")
        XCTAssertEqual(r.priority, .p4)
    }
}
