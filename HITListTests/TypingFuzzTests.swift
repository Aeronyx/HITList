import HITListCore
import SwiftData
import XCTest
@testable import HITList

/// Edits nobody thought of, thousands of them, in the three drafts a title is typed into: the editor's, quick add's and a
/// switch's. Every key goes through their books (`EditedWords`, `carried`, `History`), and a place out of range there would close
/// the app under the person's fingers. The same edits every run; `TEST_RUNNER_HITLIST_FUZZ=200` for a long one.
@MainActor
final class TypingFuzzTests: XCTestCase {
    private struct Chance: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let titles = [
        "Dinner Friday", "Pay rent tomorrow 5pm p1", "Weekly review", "", "Call mom", "Café à 9h demain é", "👨‍👩‍👧 Picnic sunday 🎂 3pm", "Take meds 9pm",
        "Every day is a gift", "next friday, next friday", "a", "買5個牛奶 tomorrow", "Read \"Dune\" #Work @home !30mb", "e\u{301}te\u{301} monday", "x tomorrow y tomorrow z",
    ]
    private static let pieces = [
        "a", "e", " ", "  ", ",", ".", ":", "!", "#", "@", "\"", "“", "”", "\n", "\t", "é", "e\u{301}", "🎂", "👨‍👩‍👧", "今", "tomorrow", " tomorrow ", "Friday", "friday", "5pm", " at 5pm",
        " every 2 weeks", "p1", " !30mb", " #Work", " @home,", "Dinner Friday", "wihtana", "with Ana", "9", "1", "\u{200D}", "ß", "İ", "ﬁ",
    ]

    /// One edit as a keyboard, a paste, a correction or another device makes it.
    private func edited(_ text: String, _ chance: inout Chance) -> String {
        var text = text
        let at = { (c: inout Chance) in text.index(text.startIndex, offsetBy: Int.random(in: 0...text.count, using: &c)) }
        switch Int.random(in: 0..<12, using: &chance) {
        case 0..<5: text.insert(contentsOf: Self.pieces.randomElement(using: &chance)!, at: at(&chance))
        case 5..<7: if !text.isEmpty { text.removeLast() }
        case 7:
            let a = at(&chance), b = at(&chance)
            text.removeSubrange(min(a, b)..<max(a, b))
        case 8:
            let a = at(&chance), b = at(&chance)
            text.replaceSubrange(min(a, b)..<max(a, b), with: Self.pieces.randomElement(using: &chance)!)
        case 9: text = Bool.random(using: &chance) ? text.capitalized : text.lowercased()
        case 10: text = text.split(separator: " ").map { String($0) + (Bool.random(using: &chance) ? "," : "") }.joined(separator: " ")
        default: text = Self.titles.randomElement(using: &chance)!
        }
        return String(text.prefix(160))
    }

    func testNoEditEverLeavesTheBooksOutOfRange() throws {
        let runs = ProcessInfo.processInfo.environment["HITLIST_FUZZ"].flatMap(Int.init) ?? 10
        let container = ModelContainerFactory.preview(), context = container.mainContext
        defer { withExtendedLifetime(container) {} }
        let parser = QuickAddParser(knownProjects: ["Work", "Home Repairs"], knownLabels: ["home", "errand"], weekStart: 2)
        var chance = Chance(state: 41), edits = 0
        for run in 0..<runs {
            for title in Self.titles {
                let task = TaskItem(title: title)
                task.recurrence = nil
                context.insert(task)
                var editor = TaskEditorDraft(task: task), quick = QuickAddDraft(context: .inbox, text: title), flip = SwitchDraft(task, parser: parser)
                editor.guessesUndo = run % 2 == 1
                XCTAssertTrue(editor.parsed(parser, for: task, .final).tokens.isEmpty, "a stored title is words: \(title)")
                XCTAssertTrue(flip.reading(parser).tokens.isEmpty, "and a switch's: \(title)")
                var seen = [title]
                for step in 0..<40 {
                    let undo = UndoManager()
                    let isBack = Int.random(in: 0..<6, using: &chance) == 0
                    let next = isBack ? seen.randomElement(using: &chance)! : edited(editor.title, &chance)
                    // Undo says so in the editor; elsewhere the title is simply there again.
                    if isBack, Bool.random(using: &chance) {
                        undo.registerUndo(withTarget: self) { _ in MainActor.assumeIsolated { TitleUndo.telling(undo) { editor.title = next } } }
                        undo.undo()
                    } else {
                        editor.title = next
                    }
                    quick.text = next
                    flip.text = next
                    seen.append(next)
                    edits += 1
                    let length = next.utf8.count
                    var end = 0
                    for span in editor.untouched {
                        XCTAssertTrue(span.lowerBound >= end && span.upperBound <= length, "\(span) in \(length) of “\(next)” (run \(run), step \(step))")
                        end = span.upperBound
                    }
                    if isBack, next == title, editor.title == title, TitleUndo.way == nil { _ = editor.parsed(parser, for: task, .final) }
                    let read = editor.parsed(parser, for: task, step % 3 == 0 ? .live : .final), line = quick.result(parser), name = flip.reading(parser)
                    XCTAssertLessThanOrEqual(read.title.utf8.count, length + 8)
                    if let token = read.tokens.randomElement(using: &chance) {
                        if Bool.random(using: &chance) { editor.disable(token) } else { editor.switchBackOn(token) }
                    }
                    if let token = line.tokens.randomElement(using: &chance), Bool.random(using: &chance) { quick.disable(token) }
                    if let token = name.tokens.randomElement(using: &chance) {
                        if Bool.random(using: &chance) { flip.switchOff(token) } else { flip.switchOn(token) }
                    }
                    if step % 9 == 0 { editor.removeTyped([.date, .label], parser, for: task) }
                }
            }
        }
        print("typing fuzz: \(edits) edits")
    }

    /// "é" in one character and in two is the same text to Swift and a byte longer: found by 420,000 edits, once.
    func testAnAccentSpelledAnotherWayKeepsTheBooksRight() {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        defer { withExtendedLifetime(container) {} }
        let parser = QuickAddParser(weekStart: 2), short = "\u{E9}t\u{E9} monday", long = "e\u{301}te\u{301} monday"
        XCTAssertEqual(short, long)
        for (from, to) in [(short, long), (long, short)] {
            let task = TaskItem(title: from)
            context.insert(task)
            var editor = TaskEditorDraft(task: task)
            editor.title = to
            XCTAssertEqual(editor.untouched.last?.upperBound, to.utf8.count)
            editor.title = to + " with Ana"
            XCTAssertTrue(editor.parsed(parser, for: task, .final).tokens.isEmpty, "the stored day is still a word")
        }
    }

    /// An editor somebody types plain words into, before and after the stored date, never sets that date, whatever the place.
    func testPlainTypingNeverWakesAStoredDate() {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        defer { withExtendedLifetime(container) {} }
        let parser = QuickAddParser(weekStart: 2)
        var chance = Chance(state: 1226)
        for title in ["Dinner Friday", "Pay rent tomorrow", "Party next friday", "Take meds 9pm", "Weekly review", "Call Sam at 5pm"] {
            for _ in 0..<30 {
                let task = TaskItem(title: title)
                context.insert(task)
                var editor = TaskEditorDraft(task: task)
                for word in ["with Ana", "bring wine", "ask Sam", "and Zoë", "quietly"].shuffled(using: &chance).prefix(3) {
                    let atTheEnd = Bool.random(using: &chance)
                    // Letter by letter, as it is typed: before the title with the space after it already there, or behind it.
                    let whole = editor.title
                    for length in 1...word.count {
                        let typed = String(word.prefix(length))
                        editor.title = atTheEnd ? whole + " " + typed : typed + " " + whole
                        XCTAssertTrue(editor.parsed(parser, for: task, .final).tokens.isEmpty, "“\(editor.title)” from “\(title)” lit \(editor.parsed(parser, for: task, .final).tokens.map(\.text))")
                    }
                }
            }
        }
    }
}
