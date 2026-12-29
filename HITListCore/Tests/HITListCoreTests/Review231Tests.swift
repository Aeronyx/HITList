import XCTest
@testable import HITListCore

/// Review 231: what was found of descriptions that are read, shown and written as Markdown.
final class Review231Tests: XCTestCase {
    /// Review Inbox reads as many lines as its card holds. A block of code that goes on further has no end there, and its stars and
    /// underscores were read as marks: a command that is another one than what is stored.
    func testCodeLongerThanTheCardIsStillCode() {
        let code = "Run this:\n```\n" + (1...12).map { "cp build_*.log old_*.log __\($0)__" }.joined(separator: "\n") + "\n```"
        XCTAssertEqual(TaskNotes.lines(of: code, atMost: 9)[2].words.text, "cp build_*.log old_*.log __1__")
        XCTAssertEqual(TaskNotes.lines(of: code, atMost: 20)[2].words.text, "cp build_*.log old_*.log __1__", "where all of it is read")
    }

    /// The row of a description that begins with a block of code: search and the editor show its letters, the row took some away.
    func testARowShowsCodeAsItIs() {
        let code = "```\n__init__.py\n```"
        XCTAssertTrue(TaskNotes.plain(code).contains("__init__.py"))
        XCTAssertEqual(TaskNotes.firstLine(of: code), "__init__.py")
    }

    /// Browsers copy such an address as it stands. The link ended at the bracket and opened another page.
    func testAnAddressWithBracketsIsOneLink() {
        let address = "https://a.example/tasks?ids[]=4&ids[]=5"
        XCTAssertEqual(NotesText(markdown: "See \(address) today").spans.map(\.link), [address])
    }

    /// Bold over the lines above a block that is set in, up to its ```: the block's code got ticks of its own when it was stored.
    func testAStyleBesideABlockOfCodeAddsNoLetters() throws {
        let stored = "Run:\n   ```\n   make all\n   ```\nDone"
        let notes = NotesText(markdown: stored)
        let ticks = (notes.text as NSString).range(of: "```").location
        let edit = try XCTUnwrap(NotesEditing.toggle(NotesStyle.bold, in: notes, selection: NSRange(location: 0, length: ticks)))
        let after = notes.applying(edit)
        let written = after.markdown(over: stored)
        XCTAssertEqual(NotesText(markdown: written).text, after.text, "wrote \(written.debugDescription)")
    }

    /// A sentence typed on the blank line between a numbered item and the bullets under it, which is how Claude spaces a list. The editor
    /// goes on showing three bullets on one level; opened again, the first stands a level higher and the other two are under it.
    func testASentenceUnderAnItemLeavesItsBulletsSiblings() {
        let stored = "1. **Flights**\n\n   - Window seat\n   - No later than 9:00\n   - Aisle for Ana\n2. **Hotel**"
        let notes = NotesText(markdown: stored)
        let blank = NSRange(location: (notes.text as NSString).range(of: "\n\n").location + 1, length: 0)
        let typed = notes.replacing(blank, with: NotesText(text: "Book by Friday"))
        let written = typed.markdown(over: stored)
        let levels = NotesShown(NotesText(markdown: written)).lines[2...4].map(\.marker?.level)
        XCTAssertEqual(Set(levels).count, 1, "wrote \(written.debugDescription)")
        XCTAssertEqual(NotesText(markdown: written).text, typed.text, "what is stored is not what the editor shows")
    }
}
