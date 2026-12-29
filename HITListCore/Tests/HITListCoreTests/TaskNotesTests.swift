import XCTest
@testable import HITListCore

/// Round 44, brief 231: a stored description for whoever only shows it.
final class TaskNotesTests: XCTestCase {
    func testPlainWords() {
        let table: [(String, String)] = [
            ("**Call** the *bank* about <u>it</u>", "Call the bank about it"),
            ("- a\n- b\n  1. c", "• a\n• b\n    1. c"),
            ("• Oat\n• Soy", "• Oat\n• Soy"),
            ("See [the plan](https://a.example/x)", "See the plan"),
            ("file\\_name", "file_name"),
            ("# Heading\n**x**\r\nend", "# Heading\nx\r\nend"),
            ("```\n**code**\n```", "```\n**code**\n```"),
        ]
        for (markdown, plain) in table { XCTAssertEqual(TaskNotes.plain(markdown), plain) }
    }

    func testAddressesBehindLinks() {
        let text = "Read [the **plan**](https://a.example/x) and https://b.example\n- [here](c.example)"
        XCTAssertEqual(TaskNotes.plain(text), "Read the plan and https://b.example\n• here")
        XCTAssertEqual(TaskNotes.plain(text, addresses: .beside), "Read the plan (https://a.example/x) and https://b.example\n• here (c.example)")
        XCTAssertEqual(TaskNotes.plain(text, addresses: .marked), "Read [the plan](https://a.example/x) and https://b.example\n• [here](c.example)")
        XCTAssertEqual(TaskNotes.searchable(text), "Read the plan and https://b.example\n• here\nhttps://a.example/x\nc.example")
        XCTAssertEqual(TaskNotes.searchable("5*3"), "5*3")
    }

    func testTheFirstLinesForACard() {
        func lines(_ markdown: String, _ count: Int = 3) -> [String] {
            TaskNotes.lines(of: markdown, atMost: count).map { String(repeating: ">", count: $0.level) + ($0.marker.map { $0 + " " } ?? "") + look($0.words) }
        }
        XCTAssertEqual(lines("\n**Plan**\n\n1. a\n    - b *c*\n2. d"), ["{b|Plan}", "", "1. a", ">• b {i|c}"])
        XCTAssertEqual(lines("one\n\n\n"), ["one"])
        XCTAssertEqual(lines(" \n"), [])
        XCTAssertEqual(lines(String(repeating: "word ", count: 5_000)).first?.count, 1_200)
        // A block of code that goes on after the last line is one; ticks that nothing ends are not.
        XCTAssertEqual(lines("a\n```\n__b__\nc\n```\n**d**"), ["a", "```", "{c|__b__}"])
        XCTAssertEqual(lines("a\n```\n__b__\n```\n**d**"), ["a", "```", "{c|__b__}"])
        XCTAssertEqual(lines("a\r\n````\r\n__b__\r\n```\r\n````"), ["a", "````", "{c|__b__}"])
        XCTAssertEqual(lines("a\n```\n__b__\nc\n**d**"), ["a", "```", "{b|b}"])
        XCTAssertEqual(lines("```\na\n```\n__b__\nc\n```\nd\n```", 4), ["```", "{c|a}", "```", "{b|b}"])
    }

    /// Spotlight's fingerprint is made of it: a description without marks keeps its very bytes, or everything would be indexed again.
    func testTextWithoutMarksIsGivenBackAsItIs() {
        for text in ["", "Two nights", "a\r\nb\rc\n", "5*3*2 and snake_case", "\\\\server\\x", "-", "a - b", "2026. A year", "#1", "[ ] a", "e\u{301}\u{E9}", "\u{2022}x",
                     "https://a.example/a_b*c", "  set in  \n", "10% <- 5", "1.", "\u{2029}x"] {
            XCTAssertEqual(Array(TaskNotes.plain(text).utf8), Array(text.utf8), text.debugDescription)
        }
        XCTAssertFalse(TaskNotes.mayHoldMarks("An ordinary note, of 3 lines - or so.\nCall at 10:30\r\n\n(ask for A. B.)"))
    }

    func testTheFirstLine() {
        let table: [(String, String?)] = [
            ("one\ntwo", "one"),
            ("\n  \n  one  \ntwo", "one"),
            ("**Bold** start\nmore", "Bold start"),
            ("- milk\n- eggs", "milk"),
            ("1. [ ] first", "[ ] first"),
            ("- \n- eggs", "eggs"),
            ("---\nafter the rule", "after the rule"),
            ("```swift\nlet a = 1\n```", "let a = 1"),
            ("```\n  - __a__\n```", "- __a__"),
            ("```\n\n```\n**a**", "a"),
            ("````\n```\n````", "```"),
            ("```\n__a__", "a"),
            ("```\n---\n```\n__a__", "a"),
            ("---", "---"),
            ("one\u{2028}two", "one"),
            ("# Heading", "# Heading"),
            ("", nil),
            ("\n \r\n", nil),
            ("- ", nil),
        ]
        for (markdown, line) in table { XCTAssertEqual(TaskNotes.firstLine(of: markdown), line, markdown.debugDescription) }
        // As the row had it, for a description without marks.
        for text in ["Two nights", "  a\nb", "a\r\nb", "-", "5*3*2"] { XCTAssertEqual(TaskNotes.firstLine(of: text), TaskLimits.firstLine(of: text)) }
    }

    func testALongFirstLineIsCutBetweenCharacters() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        let line = TaskNotes.firstLine(of: String(repeating: family, count: 400))!
        XCTAssertTrue(line.allSatisfy { String($0) == family }, "a family torn apart")
        XCTAssertLessThan(line.utf16.count, 601)
    }

    func testWhatIsSaved() {
        let table: [(String, String, String)] = [
            ("text", "text", ""),
            ("text \n\n", "text", " \n\n"),
            ("- a\n- ", "- a", "\n- "),
            ("- a\n- b\n    - \n", "- a\n- b", "\n    - \n"),
            ("1. a\n2. ", "1. a", "\n2. "),
            ("- ", "", "- "),
            ("a\n-", "a\n-", ""),
            ("a\n- b\n\n- \n1. ", "a\n- b", "\n\n- \n1. "),
            ("", "", ""),
            (" \n", "", " \n"),
            ("\n\n  text", "text", ""),
            // What sets a list in stays: the lines under it are measured from it.
            ("\n  - a\n  - b", "  - a\n  - b", ""),
        ]
        for (markdown, kept, tail) in table {
            let parts = TaskNotes.savedParts(markdown)
            XCTAssertEqual(parts.kept, kept, markdown.debugDescription)
            XCTAssertEqual(parts.tail, tail, markdown.debugDescription)
            XCTAssertEqual(TaskNotes.savedParts(kept).kept, kept, "saved once, saved for good")
        }
    }

    func testNothingShownChangesByBeingSaved() {
        var dice = NotesDice(4)
        for _ in NotesDice.rounds(5_000) {
            let text = dice.text()
            let (kept, tail) = TaskNotes.savedParts(text)
            XCTAssertTrue(text.hasSuffix(tail) || tail.isEmpty)
            let before = NotesText(markdown: text).text, after = NotesText(markdown: kept).text
            // A block of code that ended in the blank lines is none without them.
            guard !kept.contains("`") else { continue }
            XCTAssertTrue(before.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(after.trimmingCharacters(in: .whitespacesAndNewlines)),
                          "\(text.debugDescription) shows \(before.debugDescription), saved \(after.debugDescription)")
        }
    }

    /// Every row of a list asks for its first line.
    func testTheFirstLineOfALongDescriptionCostsNoMore() {
        let short = "**Call** the bank about the *card*, and ask for a new one. Then write it down here, so that it is found next year.\n"
        let long = String(repeating: short, count: 100_000 / short.count + 1)
        let oneLine = String(repeating: "**word** ", count: 100_000 / 9)
        // Processor time: beside nine other test processes the clock on the wall says nothing.
        func cost(_ text: String) -> Double {
            (0..<7).map { _ in
                let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                for _ in 0..<300 { _ = TaskNotes.firstLine(of: text) }
                return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began)
            }.min()!
        }
        let least = cost(short)
        // The long text is 860 times the short one, and 14 times the 60 lines below: read whole it would cost that much more.
        XCTAssertLessThan(cost(long), least * 6)
        // Code is looked through for its end only so far.
        XCTAssertLessThan(cost("```\n" + long), cost("```\n" + String(repeating: short, count: 60)) * 6)
        // As much of it as a row could show, not all of it.
        XCTAssertLessThan(cost(oneLine), least * 20)
    }
}
