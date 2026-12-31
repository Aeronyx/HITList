import XCTest
@testable import HITListCore

/// Review 247a (round 45): a description that two write in at once.
final class Review247Tests: XCTestCase {
    func testWhatTwoWroteStandsTogether() {
        let opened = "Bring:\n- towels\n- tent\n\nCall the desk"
        func merged(_ edited: String, _ stored: String) -> String { TaskNotes.merged(edited, with: stored, from: opened) }
        // One of them did nothing: the other's, to the byte.
        XCTAssertEqual(merged("Bring:\r\n* towels", opened), "Bring:\r\n* towels")
        XCTAssertEqual(merged(opened, "all\r\nnew\n"), "all\r\nnew\n")
        // A line each, in the middle and at the end, at the same place and at different ones.
        XCTAssertEqual(merged(opened + "\nby Friday", opened.replacingOccurrences(of: "- tent", with: "- tent\n- lamp")),
                       "Bring:\n- towels\n- tent\n- lamp\n\nCall the desk\nby Friday")
        XCTAssertEqual(merged(opened + "\nby Friday", opened + "\nand ask"), opened + "\nby Friday\nand ask")
        XCTAssertEqual(merged(opened + "\nby Friday", opened + "\nby Friday"), opened + "\nby Friday")
        // A line changed here and another there, one taken out here, one changed by both.
        XCTAssertEqual(merged("Bring:\n- two towels\n- tent\n\nCall the desk", "Bring:\n- towels\n- the tent\n\nCall the desk"),
                       "Bring:\n- two towels\n- the tent\n\nCall the desk")
        XCTAssertEqual(merged("Bring:\n- tent\n\nCall the desk", opened + "!"), "Bring:\n- tent\n\nCall the desk!")
        XCTAssertEqual(merged("Bring:\n- two towels\n- tent\n\nCall the desk", "Bring:\n- red towels\n- tent\n\nCall the desk"),
                       "Bring:\n- two towels\n- red towels\n- tent\n\nCall the desk")
        // Claude wrote it anew while a line was typed; it was emptied while a line was typed.
        XCTAssertEqual(merged(opened + "\nby Friday", "1. Towels\n2. Tent"), "1. Towels\n2. Tent\nby Friday")
        XCTAssertEqual(merged("", opened + "\nand ask"), "and ask")
        XCTAssertEqual(TaskNotes.merged("mine", with: "theirs", from: ""), "mine\ntheirs")
        XCTAssertEqual(TaskNotes.merged("a\r\nb\r\nc", with: "a\r\nb\r\nd", from: "a\r\nb"), "a\r\nb\r\nc\r\nd")
    }

    /// Whatever two do to a text: every line either wrote is there, none that either took out alone is, and what neither touched stands in its order.
    func testNoLineOfEitherIsLost() {
        var dice = NotesDice(247)
        for _ in NotesDice.rounds(2_000) {
            func text() -> [String] { (0..<Int.random(in: 0...7, using: &dice)).map { _ in ["a", "b", "- c", "", "1. d", "e"].randomElement(using: &dice)! } }
            var count = 0
            func changed(_ lines: [String], _ who: String) -> [String] {
                var lines = lines
                for _ in 0..<Int.random(in: 0...3, using: &dice) {
                    count += 1
                    let new = "\(who)\(count)"
                    switch Int.random(in: 0..<3, using: &dice) {
                    case 0: lines.insert(new, at: Int.random(in: 0...lines.count, using: &dice))
                    case 1: if !lines.isEmpty { lines[Int.random(in: 0..<lines.count, using: &dice)] = new }
                    default: if !lines.isEmpty { lines.remove(at: Int.random(in: 0..<lines.count, using: &dice)) }
                    }
                }
                return lines
            }
            let opened = text(), mine = changed(opened, "mine"), theirs = changed(opened, "theirs")
            let merged = TaskNotes.merged(mine.joined(separator: "\n"), with: theirs.joined(separator: "\n"), from: opened.joined(separator: "\n"))
            let lines = merged.components(separatedBy: "\n"), what = "\(opened) by me \(mine) by them \(theirs) made \(lines)"
            for (new, who) in [(mine, "mine"), (theirs, "theirs")] {
                XCTAssertEqual(lines.filter { $0.hasPrefix(who) }, new.filter { $0.hasPrefix(who) }, what)
            }
            for old in Set(opened) where !old.isEmpty {
                func count(_ lines: [String]) -> Int { lines.filter { $0 == old }.count }
                // What one took out is out, and once where both did.
                XCTAssertGreaterThanOrEqual(count(lines), count(mine) + count(theirs) - count(opened), "\(old): " + what)
                XCTAssertLessThanOrEqual(count(lines), min(count(mine), count(theirs)), "\(old): " + what)
            }
        }
    }
}
