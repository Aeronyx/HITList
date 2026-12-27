import XCTest
@testable import HITListCore

/// Brief 220: the words of a title an edit covers without changing them, and highlights switched off that stay off
/// through the keyboard's own corrections.
final class EditedWordsTests: XCTestCase {
    private func same(_ old: String, _ new: String) -> [String] {
        let a = Array(old.utf8), b = Array(new.utf8)
        var prefix = 0
        while prefix < min(a.count, b.count), a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(a.count, b.count) - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        return EditedWords.unchanged(from: a, to: b, prefix: prefix, suffix: suffix)
            .map { String(decoding: b[$0.new], as: UTF8.self) }
    }

    func testTheKeyboardsOwnCorrections() {
        XCTAssertEqual(same("Dinner friday", "Dinner Friday "), ["Friday"], "a capital as the space is typed")
        XCTAssertEqual(same("Dinner friday", "Dinner Friday, "), ["Friday"], "and as a comma is")
        XCTAssertEqual(same("cafe today x", "Café today xy"), ["Café", "today"], "two places at once: the words between stay")
        XCTAssertEqual(same("teh report friday", "the report Friday "), ["report", "Friday"])
    }

    /// The keyboard parts two words, or puts another in place of the last one, and gives the word before it its capital, all in
    /// one change: more new words than old ones, and yet the old ones are the ones that were there.
    func testTheLastWordPartedOrPutRight() {
        XCTAssertEqual(same("Lunch friday withana", "Lunch Friday with Ana "), ["Friday"], "every letter was there")
        XCTAssertEqual(same("friday withana", "Friday with Ana "), ["Friday"], "with nothing before it either")
        XCTAssertEqual(same("Lunch friday wihtana", "Lunch Friday with Ana "), ["Friday"], "only the last word is another")
        XCTAssertEqual(same("Call mom tomorrow aboutthe", "Call Mom Tomorrow about the "), ["Mom", "Tomorrow"])
    }

    /// Pasted or typed over the old one, a title is new, though a word of the old one is in it, and though both begin alike.
    func testATitleOverAnotherIsNew() {
        XCTAssertEqual(same("Call mom tomorrow", "Dentist tomorrow at 5"), [])
        XCTAssertEqual(same("Party friday", "Buy cake friday p2"), [])
        XCTAssertEqual(same("Call mom tomorrow", "Call Sam tomorrow at 5"), [], "they share their first word")
        XCTAssertEqual(same("Call Ana friday about rent", "Call Ana Friday at 5pm rent"), [], "a day pasted with its time")
        XCTAssertEqual(same("friday", "Dentist friday at 5"), [], "nothing before the change: the day was typed over")
    }

    func testTypingIsTyping() {
        XCTAssertEqual(same("Call mom", "Call mom today"), [], "a word added")
        XCTAssertEqual(same("today", "today today"), [], "the second one is typed, the first did not change")
        XCTAssertEqual(same("Pay rent frid", "Pay rent Friday "), [], "a word finished from the suggestion bar")
        XCTAssertEqual(same("Pay rent friday", "Pay rent fridxay"), [])
        XCTAssertEqual(same("Call mom today", ""), [])
        XCTAssertEqual(same("Pay rent !30mb", "Pay rent !30m"), [])
    }

    /// "friday" kept as text by a tap stays text when the keyboard capitalizes it; retyped, it is forgotten as before.
    func testAPhraseSwitchedOffStaysOffThroughACapital() {
        let text = "Dinner friday"
        let token = QuickAddParser().parse(text).tokens[0]
        let off = Set([QuickAddDisabledPhrase(token, in: text)!])
        let after = QuickAddDisabledPhrase.carried(off, from: text, to: "Dinner Friday ")
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(QuickAddParser().parse("Dinner Friday ", switchedOff: after).title, "Dinner Friday")
        XCTAssertNil(QuickAddParser().parse("Dinner Friday ", switchedOff: after).dueDate)

        let two = "Lunch next friday with Ana"
        let phrase = Set(QuickAddParser().parse(two).tokens.compactMap { QuickAddDisabledPhrase($0, in: two) })
        XCTAssertFalse(phrase.isEmpty)
        let moved = QuickAddDisabledPhrase.carried(phrase, from: two, to: "Late lunch next Friday with Anna")
        XCTAssertEqual(moved.count, phrase.count, "a rewrite of the line leaves it off")
        XCTAssertNil(QuickAddParser().parse("Late lunch next Friday with Anna", switchedOff: moved).dueDate)

        XCTAssertEqual(QuickAddDisabledPhrase.carried(off, from: text, to: "Dinner frida"), [], "a letter taken out of it")
        XCTAssertEqual(QuickAddDisabledPhrase.carried(off, from: text, to: "Dinner frixday"), [])
    }

    /// A phrase kept as text stays text when a comma, a stop or a bracket is typed beside it, or taken away again.
    func testPunctuationBesideAPhraseSwitchedOffDoesNotBringItBack() {
        let parser = QuickAddParser()
        var text = "Dinner friday"
        var off = Set([QuickAddDisabledPhrase(parser.parse(text).tokens[0], in: text)!])
        for next in ["Dinner friday,", "Dinner friday, ", "Dinner friday, Ana", "Dinner friday Ana", "Dinner friday. Ana", "Dinner friday Ana"] {
            off = QuickAddDisabledPhrase.carried(off, from: text, to: next)
            text = next
            XCTAssertNil(parser.parse(text, switchedOff: off).dueDate, text)
            XCTAssertEqual(parser.parse(text, switchedOff: off).title, text.trimmingCharacters(in: .whitespaces), text)
        }
        // Switched off with its comma, then the comma goes.
        text = "Dinner friday, Ana"
        off = [QuickAddDisabledPhrase(parser.parse(text).tokens[0], in: text)!]
        off = QuickAddDisabledPhrase.carried(off, from: text, to: "Dinner friday Ana")
        XCTAssertNil(parser.parse("Dinner friday Ana", switchedOff: off).dueDate)
        // A reminder's own "!" is no punctuation.
        let reminder = QuickAddDisabledPhrase(key: QuickAddTokenKey(kind: .reminder, text: "!30mb"), start: 4, length: 5)
        XCTAssertEqual(reminder.core, reminder)
    }

    /// Whatever the two texts, what comes back is in order, inside both, and the same words.
    func testItNeverNamesAWordThatChanged() {
        var seed: UInt64 = 0x51CE_D1E5
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        let vocabulary = ["call", "Call", "friday", "Friday", "mom", "é", "e", "p1", "#Work", "today,", "today", "5pm", "a"]
        for _ in 0..<4000 {
            func line() -> String { (0..<random(7)).map { _ in vocabulary[random(vocabulary.count)] }.joined(separator: random(5) == 0 ? "  " : " ") }
            let old = line(), new = random(3) == 0 ? old + " " + line() : line()
            let a = Array(old.utf8), b = Array(new.utf8)
            var prefix = 0
            while prefix < min(a.count, b.count), a[prefix] == b[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < min(a.count, b.count) - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
            var lastOld = 0, lastNew = 0
            for pair in EditedWords.unchanged(from: a, to: b, prefix: prefix, suffix: suffix) {
                XCTAssertGreaterThanOrEqual(pair.old.lowerBound, lastOld)
                XCTAssertGreaterThanOrEqual(pair.new.lowerBound, lastNew)
                lastOld = pair.old.upperBound
                lastNew = pair.new.upperBound
                let before = String(decoding: a[pair.old], as: UTF8.self), after = String(decoding: b[pair.new], as: UTF8.self)
                XCTAssertEqual(before.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil),
                               after.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), "\(old) → \(new)")
            }
        }
    }
}
