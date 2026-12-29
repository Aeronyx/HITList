import XCTest
@testable import HITListCore

/// Round 44, brief 231: what the keys and buttons of a description do. A text is written as it is shown, "→" for a tab, "|" for the
/// caret, "‹" and "›" round a selection; styles as `look` writes them, bold as "{b|…}".
final class NotesEditingTests: XCTestCase {
    private typealias Edit = (NotesText, NSRange) -> NotesEdit?

    private func parse(_ marked: String) -> (notes: NotesText, selection: NSRange) {
        var text = "", spans: [NotesSpan] = [], from = 0, to: Int?
        var open: (at: Int, style: NotesStyle)?
        var rest = Substring(marked.replacingOccurrences(of: "→", with: "\t"))
        let styles: [Character: NotesStyle] = ["b": .bold, "i": .italic, "u": .underline, "s": .strikethrough, "c": .code]
        while let next = rest.popFirst() {
            switch next {
            case "|": from = text.utf16.count
            case "‹": from = text.utf16.count
            case "›": to = text.utf16.count
            case "{":
                let names = rest.prefix { $0 != "|" }
                rest = rest.dropFirst(names.count + 1)
                open = (text.utf16.count, names.reduce(into: []) { $0.formUnion(styles[$1]!) })
            case "}":
                if let start = open { spans.append(NotesSpan(range: NSRange(location: start.at, length: text.utf16.count - start.at), style: start.style)) }
                open = nil
            default: text.append(next)
            }
        }
        return (NotesText(text: text, spans: spans), NSRange(location: from, length: (to ?? from) - from))
    }

    private func show(_ notes: NotesText, _ selection: NSRange) -> String {
        let plain = look(notes)
        // The marks of the styles stand between: count the letters only.
        var out = "", at = 0, isName = false
        func place() {
            if selection.length == 0, at == selection.location { out += "|" }
            if selection.length > 0 { if at == selection.location { out += "‹" }; if at == selection.upperBound { out += "›" } }
        }
        place()
        for character in plain {
            out.append(character)
            if character == "{" { isName = true; continue }
            if isName { if character == "|" { isName = false }; continue }
            if character == "}" { continue }
            at += character.utf16.count
            place()
        }
        return outside(out)
    }

    /// A caret or a selection's edge at the end of a style is written after it.
    private func outside(_ text: String) -> String {
        ["|", "‹", "›"].reduce(text) { $0.replacingOccurrences(of: $1 + "}", with: "}" + $1) }
    }

    /// `before` and what `edit` makes of it; nil when it leaves the key to the text view.
    private func check(_ edit: Edit, _ table: [(String, String?)], file: StaticString = #filePath, line: UInt = #line) {
        for (before, after) in table {
            let (notes, selection) = parse(before)
            guard let made = edit(notes, selection) else {
                if after != nil { XCTFail("nothing for \(before.debugDescription)", file: file, line: line) }
                continue
            }
            XCTAssertEqual(show(notes.applying(made), made.selection), outside(after ?? "(nothing)"), "from \(before.debugDescription)", file: file, line: line)
            // The view and the next reading agree on the text it leaves, so no list is left that would look another way tomorrow.
            let left = notes.applying(made)
            XCTAssertEqual(NotesText(markdown: left.markdown(over: "")).text, left.text, before.debugDescription, file: file, line: line)
        }
    }

    // MARK: - Return

    func testReturn() {
        check({ NotesEditing.returnKey(in: $0, selection: $1) }, [
            ("plain| text", nil),
            ("|", nil),
            ("•→mi|lk", "•→mi\n•→|lk"),
            ("•→milk|", "•→milk\n•→|"),
            ("•→milk| and eggs", "•→milk\n•→|and eggs"),
            // At the words' start an empty item comes above.
            ("•→|milk", "•→\n•→|milk"),
            ("→•→a|\n•→b", "•→a\n•→|\n•→b"),
            ("•→a\n→•→b|\n•→c", "•→a\n→•→b\n→•→|\n•→c"),
            // Numbers go on, and those after it with them.
            ("1.→a|\n2.→b\n3.→c", "1.→a\n2.→|\n3.→b\n4.→c"),
            ("9.→a|", "9.→a\n10.→|"),
            ("1.→a|\n→1.→x\n→2.→y\n2.→b", "1.→a\n2.→|\n→1.→x\n→2.→y\n3.→b"),
            ("1.→a\n→1.→x|\n→2.→y\n2.→b", "1.→a\n→1.→x\n→2.→|\n→3.→y\n2.→b"),
            ("1.→a|\n\n2.→b\ntext\n3.→c", "1.→a\n2.→|\n\n3.→b\ntext\n4.→c"),
            // Not days of a month, nor another list.
            ("10.→Oct|\n25.→Dec", "10.→Oct\n11.→|\n25.→Dec"),
            ("1.→a|\ntext\n1.→b", "1.→a\n2.→|\ntext\n1.→b"),
        ])
        // The styles stay with their letters.
        let (notes, _) = parse("•→a {b|bold} b")
        let edit = NotesEditing.returnKey(in: notes, selection: NSRange(location: 6, length: 0))!
        XCTAssertEqual(look(notes.applying(edit)), "•→a {b|bo}\n•→{b|ld} b")
    }

    func testReturnOnAnEmptyItemLeavesTheList() {
        check({ NotesEditing.returnKey(in: $0, selection: $1) }, [
            ("•→a\n•→|", "•→a\n|"),
            ("•→a\n→•→b\n→•→|", "•→a\n→•→b\n•→|"),
            ("•→a\n→•→b\n→→•→|", "•→a\n→•→b\n→•→|"),
            ("1.→a\n→1.→b\n→2.→|\n2.→c", "1.→a\n→1.→b\n2.→|\n3.→c"),
            ("1.→a\n2.→|\n3.→b", "1.→a\n|\n2.→b"),
            // What was under it does not hang in the air.
            ("•→a\n•→|\n→•→b", "•→a\n|\n•→b"),
        ])
    }

    func testReturnOverASelection() {
        check({ NotesEditing.returnKey(in: $0, selection: $1) }, [
            ("•→mi‹l›k", "•→mi\n•→|k"),
            ("1.→a‹b\n2.→c›d\n3.→e", "1.→a\n2.→|d\n3.→e"),
            ("te‹xt\n•→mi›lk\n•→b", "te\n|lk\n•→b"),
            ("a ‹b› c", nil),
        ])
    }

    /// Words right under an item are its own, as Markdown has it, and what is under it stays where it is. A blank line between them ends
    /// the list there: what was under the item moves out, and stays beside each other.
    func testWordsBetweenAnItemAndThoseUnderIt() {
        check({ NotesEditing.typed("B", in: $0, selection: $1) }, [
            ("1.→a\n|\n→•→b\n→•→c", nil),
            ("1.→a\nword\n|\n→•→b\n→•→c", nil),
            ("1.→a\n\n|\n→•→b\n→→•→c\n→•→d\n2.→e", "1.→a\n\nB|\n•→b\n→•→c\n•→d\n2.→e"),
            ("1.→a\n\n12.|\n→•→b", "1.→a\n\n12.B|\n•→b"),
            ("1.→a\n\nword|\n•→b\n→•→c", nil),
            ("1.→a\n\n  |\n→•→b", nil),
            ("1.→a|\n\n→•→b", nil),
            ("a\n\n|\n•→b", nil),
            // A line of code at the margin ends it as any other does.
            ("1.→a\n  ```\n\n|\n  ```\n→•→b", "1.→a\n  ```\n\nB|\n  ```\n•→b"),
        ])
        // It may yet be an item.
        for mark in ["-", "*", "1"] { check({ NotesEditing.typed(mark, in: $0, selection: $1) }, [("1.→a\n\n|\n→•→b", nil)]) }
        check({ NotesEditing.typed(" ", in: $0, selection: $1) }, [
            ("1.→a\n\n-|\n→•→b", "1.→a\n\n•→|\n→•→b"),
            ("1.→a\n\n12|\n→•→b", "1.→a\n\n12 |\n•→b"),
        ])
        check({ NotesEditing.returnKey(in: $0, selection: $1) }, [
            ("•→a\n|word\n→•→b\n→•→c", "•→a\n\n|word\n•→b\n•→c"),
            ("•→a\nwo|rd\n→•→b", nil),
            ("•→a\nword|\n→•→b", nil),
        ])
        check({ NotesEditing.replacing($1, with: NotesText(text: "x\n\ny"), in: $0) }, [
            ("•→a\n|\n→•→b\n→•→c", "•→a\nx\n\ny|\n•→b\n•→c"),
            ("•→a\n|\n•→b\n→•→c", nil),
        ])
        // What goes takes nothing along that was beside it.
        check({ NotesEditing.replacing($1, with: NotesText(), in: $0) }, [
            ("te‹xt\n•→a›b\n→•→c\n→•→d", "te|b\n•→c\n•→d"),
            ("•→a\n→•→b‹\n→→•→c›\n→→→•→d\n→→→•→e", "•→a\n→•→b|\n→→•→d\n→→•→e"),
        ])
        check({ NotesEditing.tab(in: $0, selection: $1, outward: false) }, [
            ("•→a\nword\n•→b|", "•→a\nword\n→•→b|"),
            ("•→a\n•→b|\nword\n→•→c", "•→a\n→•→b|\nword\n→→•→c"),
        ])
    }

    // MARK: - Tab

    func testTab() {
        check({ NotesEditing.tab(in: $0, selection: $1, outward: false) }, [
            ("te|xt", nil),
            ("•→a\n•→b|", "•→a\n→•→b|"),
            ("•→a\n•→b|\n•→c", "•→a\n→•→b|\n•→c"),
            // The first of a list, and one that is under its neighbour already, stay; the key is used up.
            ("•→a|", "•→a|"),
            ("text\n•→a|", "text\n•→a|"),
            ("•→a\n→•→b|", "•→a\n→•→b|"),
            ("•→0\n→•→1\n→→•→2\n→→→•→3\n→→→→•→4\n→→→→•→5|", "•→0\n→•→1\n→→•→2\n→→→•→3\n→→→→•→4\n→→→→•→5|"),
            // What is under an item goes with it.
            ("•→a\n•→b|\n→•→c\n•→d", "•→a\n→•→b|\n→→•→c\n•→d"),
            ("1.→a\n2.→b|\n3.→c", "1.→a\n→1.→b|\n2.→c"),
            ("1.→a\n→1.→x\n2.→b|\n3.→c", "1.→a\n→1.→x\n→2.→b|\n2.→c"),
            ("1.→a\n‹2.→b\n3.→c›\n4.→d", "1.→a\n→1.→‹b\n→2.→c›\n2.→d"),
            ("•→a\n\n•→b|", "•→a\n\n→•→b|"),
        ])
    }

    func testShiftTab() {
        check({ NotesEditing.tab(in: $0, selection: $1, outward: true) }, [
            ("te|xt", nil),
            ("•→a\n→•→b|", "•→a\n•→b|"),
            ("•→a|", "•→a|"),
            ("•→a\n→•→b|\n→→•→c\n→•→d", "•→a\n•→b|\n→•→c\n→•→d"),
            ("1.→a\n→1.→x|\n→2.→y\n2.→b", "1.→a\n2.→x|\n→1.→y\n3.→b"),
            ("•→‹a\n→•→b›\n→•→c", "•→‹a\n•→b›\n→•→c"),
        ])
    }

    func testTabAndShiftTabAreEachOthersOpposite() {
        for text in ["•→a\n•→b|\n→•→c\n→→•→d\n•→e", "1.→a\n2.→b|\n→1.→x\n→2.→y\n3.→c", "•→a\n→•→b\n•→c|"] {
            let (notes, selection) = parse(text)
            let there = NotesEditing.tab(in: notes, selection: selection, outward: false)!
            let moved = notes.applying(there)
            let back = NotesEditing.tab(in: moved, selection: there.selection, outward: true)!
            XCTAssertEqual(show(moved.applying(back), back.selection), text)
        }
    }

    func testAKeyThatCanDoNothingIsUsedUp() {
        let (notes, selection) = parse("•→a|")
        for outward in [true, false] {
            let edit = NotesEditing.tab(in: notes, selection: selection, outward: outward)
            XCTAssertEqual(edit?.changesNothing, true)
            XCTAssertEqual(edit?.selection, selection)
        }
    }

    // MARK: - Backspace, and what goes by a selection

    func testBackspace() {
        check({ NotesEditing.backspace(in: $0, selection: $1) }, [
            ("te|xt", nil),
            ("•→a|", nil),
            ("•→a\n|text", nil),
            ("•→|a", "|a"),
            ("•→a\n→•→|b", "•→a\n•→|b"),
            ("1.→a\n2.→|b\n3.→c", "1.→a\n|b\n2.→c"),
            ("1.→|a\n2.→b", "|a\n1.→b"),
            ("•→|a\n→•→b\n→•→c", "|a\n•→b\n•→c"),
            ("a ‹b› c", nil),
            ("•→a‹b›c", nil),
            ("1.→a‹b\n2.→c›d\n3.→e", "1.→a|d\n2.→e"),
            ("1.→a‹\n2.→b\n›3.→c\n4.→d", "1.→a|c\n2.→d"),
            ("•→‹a\n•→b›", "•→|"),
            ("te‹xt\n1.→a›b\n2.→c", "te|b\n1.→c"),
            // The marker alone, as ⌘⌫ asks for it.
            ("1.→a\n‹2.→›b", "1.→a\n|b"),
        ])
    }

    func testForwardDeleteAtTheEndOfALineTakesTheMarkerToo() {
        check({ NotesEditing.replacing($1, with: NotesText(), in: $0) }, [
            ("1.→a‹\n›2.→b\n3.→c", "1.→a|b\n2.→c"),
            ("a‹\n›b", nil),
        ])
    }

    func testPasting() {
        let two = NotesText(text: "x\ny"), list = NotesText(markdown: "- x\n  - **y**"), numbers = NotesText(markdown: "1. x\n2. y")
        check({ NotesEditing.replacing($1, with: NotesText(text: "x"), in: $0) }, [("•→a|b", nil), ("a|", nil)])
        // Lines pasted into an item are items.
        check({ NotesEditing.replacing($1, with: two, in: $0) }, [
            ("•→a|b\n•→c", "•→ax\n•→y|b\n•→c"),
            ("1.→a|\n2.→c", "1.→ax\n2.→y|\n3.→c"),
            ("1.→|", "1.→x\n2.→y|"),
            ("a|b", nil),
        ])
        check({ NotesEditing.replacing($1, with: NotesText(text: "x\ny\n"), in: $0) }, [("•→|\n•→c", "•→x\n•→y|\n•→c")])
        check({ NotesEditing.replacing($1, with: list, in: $0) }, [
            ("|", "•→x\n→•→{b|y}|"),
            ("•→a\n→•→|", "•→a\n→•→x\n→→•→{b|y}|"),
            ("•→a |", "•→a x\n→•→{b|y}|"),
        ])
        check({ NotesEditing.replacing($1, with: numbers, in: $0) }, [
            ("1.→a\n2.→|\n3.→b", "1.→a\n2.→x\n3.→y|\n4.→b"),
            ("text\n|", "text\n1.→x\n2.→y|"),
        ])
    }

    // MARK: - What is typed

    func testTypedMarkersMakeLists() {
        check({ NotesEditing.typed(" ", in: $0, selection: $1) }, [
            ("-|", "•→|"),
            ("*|", "•→|"),
            ("+|", "•→|"),
            ("1.|", "1.→|"),
            ("1)|", "1.→|"),
            ("12.|", "12.→|"),
            ("-|milk", "•→|milk"),
            ("text\n-|\nmore", "text\n•→|\nmore"),
            ("•→a\n  -|", "•→a\n→•→|"),
            ("  -|", "•→|"),
            // Above a list it is the first of it.
            ("1.|\n1.→a\n2.→b", "1.→|\n2.→a\n3.→b"),
            ("1234.|", nil),
            ("a -|", nil),
            ("--|", nil),
            ("word|", nil),
            ("•→-|", nil),
            ("|", nil),
            ("```\n-|", nil),
        ])
    }

    func testTypedClosingMarksMakeStyles() {
        check({ NotesEditing.typed("*", in: $0, selection: $1) }, [
            ("*word|", "{i|word}|"),
            ("a **bold words*| b", "a {b|bold words}| b"),
            ("***both**|", "{bi|both}|"),
            ("**bold|", nil),
            ("•→**bold*|", "•→{b|bold}|"),
            ("(*word|", "({i|word}|"),
            ("5*3|", nil),
            ("2*milk, 3|", nil),
            ("* word|", nil),
            ("*word |", nil),
            ("*|", nil),
            ("**|", nil),
            ("*a **bold|", nil),
            ("*a **bold*|", "*a {b|bold}|"),
            ("word|", nil),
            ("*{c|x}|", "{ic|x}|"),
            ("*a {b|b}|", "{i|a }{bi|b}|"),
        ])
        check({ NotesEditing.typed("~", in: $0, selection: $1) }, [("~~old~|", "{s|old}|"), ("~~old|", nil), ("~old|", nil)])
        check({ NotesEditing.typed("`", in: $0, selection: $1) }, [("a `code|", "a {c|code}|"), ("don`t|", nil), ("``|", nil)])
        check({ NotesEditing.typed("a", in: $0, selection: $1) }, [("*word|", nil), ("1.→a‹b\n2.→c›d\n3.→e", "1.→aa|d\n2.→e")])
    }

    func testATypedLinkIsOne() {
        let notes = NotesText(text: "See [the plan](https://a.example/x")
        let edit = NotesEditing.typed(")", in: notes, selection: NSRange(location: notes.text.utf16.count, length: 0))!
        let after = notes.applying(edit)
        XCTAssertEqual(after.text, "See the plan")
        XCTAssertEqual(after.spans, [NotesSpan(range: NSRange(location: 4, length: 8), link: "https://a.example/x")])
        XCTAssertEqual(edit.selection, NSRange(location: 12, length: 0))
        for text in ["f[i](x", "(a", "[a] (b.c", "[](b.c"] {
            XCTAssertNil(NotesEditing.typed(")", in: NotesText(text: text), selection: NSRange(location: text.utf16.count, length: 0)))
        }
    }

    /// The words after a closing mark are as those before the opening one.
    func testWhatIsTypedAfterAClosingMarkIsPlain() {
        let (notes, selection) = parse("a **bold*|")
        XCTAssertEqual(NotesEditing.typed("*", in: notes, selection: selection)?.typing, [])
        let (inBold, there) = parse("{b|a }{b|*both}|")
        XCTAssertEqual(NotesEditing.typed("*", in: inBold, selection: there)?.typing, .bold)
    }

    /// A text view may let the character in first: Undo of the edit then gives back what was typed.
    func testAnEditAfterItsCharacterStandsThere() {
        for (text, character) in [("a **bold*| b", "*"), ("1.|\n1.→a\n2.→b", " "), ("text\n-|", " "), ("*{i|x}|", "*"), ("1.→‹a\n2.→b›\n3.→c", "a")] {
            let (notes, selection) = parse(text)
            let edit = NotesEditing.typed(character, in: notes, selection: selection)!
            let typed = notes.replacing(selection, with: NotesText(text: character))
            let after = NotesEditing.afterTyping(character, in: notes, selection: selection, edit)
            XCTAssertEqual(typed.applying(after), notes.applying(edit), text)
            XCTAssertEqual(after.selection, edit.selection)
        }
    }

    // MARK: - Buttons

    func testListButtons() {
        check({ NotesEditing.toggle(.bullet, in: $0, selection: $1) }, [
            ("|", "•→|"),
            ("mi|lk", "•→mi|lk"),
            ("•→mi|lk", "mi|lk"),
            ("1.→mi|lk\n2.→b", "•→mi|lk\n1.→b"),
            ("‹a\n\nb›\nc", "•→‹a\n\n•→b›\nc"),
            ("•→‹a\n→•→b›\n→•→c", "‹a\nb›\n•→c"),
            ("•→‹a\nb›", "•→‹a\n•→b›"),
            ("  wo|rd", "•→wo|rd"),
        ])
        check({ NotesEditing.toggle(.number, in: $0, selection: $1) }, [
            ("‹a\nb\nc›", "1.→‹a\n2.→b\n3.→c›"),
            ("•→a\n→•→b|", "•→a\n→1.→b|"),
            ("1.→a\nb|\n2.→c", "1.→a\n2.→b|\n3.→c"),
            ("1.→a\n\nb|", "1.→a\n\n1.→b|"),
            ("1.→a\n2.→b|\n3.→c", "1.→a\nb|\n2.→c"),
            ("‹•→a\n1.→b\n2.→c›", "1.→‹a\n2.→b\n3.→c›"),
        ])
    }

    func testStyleButtons() {
        check({ NotesEditing.toggle(.bold, in: $0, selection: $1) }, [
            ("a|b", nil),
            ("a ‹word› b", "a ‹{b|word›} b"),
            ("a ‹{b|word}› b", "a ‹word› b"),
            ("a ‹{b|wo}rd› b", "a ‹{b|word›} b"),
            ("a {i|‹word›} b", "a ‹{bi|word›} b"),
            ("a {b|b‹ig› word}", "a {b|b}‹ig›{b| word}"),
            // Markers and line ends have no style.
            ("•→‹a\n•→b›", "•→‹{b|a}\n•→{b|b›}"),
            ("•→‹{b|a}\n\n•→{b|b}›", "•→‹a\n\n•→b›"),
            ("a‹ ›b", nil),
        ])
    }

    // MARK: - The selection

    func testTheCaretStaysOutOfMarkers() {
        let (notes, _) = parse("ab\n•→cd\n→10.→ef")
        // Of "ab⏎•⇥cd⏎⇥10.⇥ef" the words begin at 0, 5 and 13.
        func clamped(_ location: Int, _ from: Int?) -> Int {
            NotesEditing.clamped(NSRange(location: location, length: 0), in: notes, from: from.map { NSRange(location: $0, length: 0) }).location
        }
        XCTAssertEqual([0, 1, 2, 5, 6, 7, 13, 15].map { clamped($0, nil) }, [0, 1, 2, 5, 6, 7, 13, 15])
        XCTAssertEqual([3, 4, 8, 9, 10, 11, 12].map { clamped($0, nil) }, [5, 5, 13, 13, 13, 13, 13])
        XCTAssertEqual(clamped(4, 5), 2, "← from the first letter")
        XCTAssertEqual(clamped(12, 13), 7)
        XCTAssertEqual(clamped(3, 2), 5, "→ from the end of the line above")
        XCTAssertEqual(clamped(3, 7), 5, "⌘←")
        let first = parse("•→ab").notes
        XCTAssertEqual(NotesEditing.clamped(NSRange(location: 1, length: 0), in: first, from: NSRange(location: 2, length: 0)).location, 2)
    }

    func testASelectionHoldsNoHalfMarker() {
        let (notes, _) = parse("ab\n•→cd\n•→ef")
        func clamped(_ from: Int, _ to: Int, was: NSRange? = nil) -> NSRange {
            NotesEditing.clamped(NSRange(location: from, length: to - from), in: notes, from: was)
        }
        // Three clicks on "cd" take its line and its end.
        XCTAssertEqual(clamped(3, 8), NSRange(location: 5, length: 2))
        XCTAssertEqual(clamped(0, 12), NSRange(location: 0, length: 12))
        XCTAssertEqual(clamped(1, 4), NSRange(location: 1, length: 4))
        // Shift-→ over a line's end, and Shift-← back.
        XCTAssertEqual(clamped(6, 8, was: NSRange(location: 6, length: 1)), NSRange(location: 6, length: 4))
        XCTAssertEqual(clamped(6, 9, was: NSRange(location: 6, length: 4)), NSRange(location: 6, length: 1))
    }

    func testStyleAndListAtAPlace() {
        func style(_ text: String) -> NotesStyle { let (notes, selection) = parse(text); return NotesEditing.style(at: selection, in: notes) }
        XCTAssertEqual(style("a {b|bold}| b"), .bold)
        XCTAssertEqual(style("a |{b|bold} b"), [])
        XCTAssertEqual(style("•→|{b|bold}"), .bold)
        XCTAssertEqual(style("{b|a}\n|b"), [])
        XCTAssertEqual(style("{b|a}\n|"), [])
        XCTAssertEqual(style("‹{b|a}\n•→{bi|b}›"), .bold)
        XCTAssertEqual(style("‹{b|a} b›"), [])
        XCTAssertEqual(style("‹{b|a} {b|b}›"), .bold)
        XCTAssertEqual(style("|"), [])
        func list(_ text: String) -> NotesList? { let (notes, selection) = parse(text); return NotesEditing.list(at: selection, in: notes) }
        XCTAssertEqual(list("•→a|"), .bullet)
        XCTAssertEqual(list("→3.→|a"), .number)
        XCTAssertNil(list("a|"))
        XCTAssertEqual(list("•→‹a\n\n•→b›"), .bullet)
        XCTAssertNil(list("•→‹a\n1.→b›"))
        XCTAssertNil(list("•→‹a\nb›"))
    }

    // MARK: - Anything at all

    /// A range a text view makes up by itself (a word deleted from an item's start, a drag, dictation) may begin and end anywhere, in a
    /// marker too: what stands outside it stays, and the lists are right after it.
    func testAnyRangeCanBeReplaced() {
        var dice = NotesDice(5)
        for _ in NotesDice.rounds(600) {
            let start = NotesText(markdown: dice.notes(withTabs: false).markdown(over: "")), length = start.text.utf16.count
            let from = dice.whole(Int.random(in: 0...length, using: &dice), in: start.text)
            let range = NSRange(location: from, length: dice.whole(Int.random(in: from...length, using: &dice), in: start.text) - from)
            let content = Bool.random(using: &dice) ? NotesText() : NotesText(markdown: dice.notes(withTabs: false).markdown(over: ""))
            guard let edit = NotesEditing.replacing(range, with: content, in: start) else { continue }
            let after = start.applying(edit), what = "\(show(start, range).debugDescription) with \(look(content).debugDescription) made \(look(after).debugDescription)"
            let shown = NotesShown(start), pasted = NotesShown(content)
            let kept = shown.lines.flatMap { line in line.wordRange.filter { !NSLocationInRange($0, range) }.map { shown.units[$0] } }.count
                + pasted.lines.reduce(0) { $0 + $1.wordRange.count }
            let left = NotesShown(after).lines.reduce(0) { $0 + $1.wordRange.count }
            // Blanks at the start of a line that becomes an item go.
            XCTAssertTrue(left <= kept && left >= kept - 40, "\(left) of \(kept): " + what)
            XCTAssertLessThan(edit.selection.upperBound, after.text.utf16.count + 1, what)
            XCTAssertEqual(NotesShown(NotesText(markdown: after.markdown(over: ""))).lines.map(\.marker), NotesShown(after).lines.map(\.marker), what)
        }
    }

    /// What a letter, Return and a deletion leave, by a rule or by the text view alone, is what is shown when it is opened again. But for the
    /// numbers: two lists stored as "1. 1." that meet, because the blank line between them goes, are counted through.
    func testWhatIsTypedReadsBackAsItIsShown() {
        var dice = NotesDice(6)
        func inLines(_ notes: NotesText) -> [String] {
            let shown = NotesShown(notes)
            return shown.lines.map { line in
                "\(line.marker.map { "\($0.level) \($0.kind) " } ?? "")" + String(decoding: shown.units[line.wordRange], as: UTF16.self)
            }
        }
        for _ in NotesDice.rounds(1_500) {
            var lines = ["a"]
            for _ in 0..<Int.random(in: 2...8, using: &dice) {
                lines.append(["", "", "word", "  set in", "- b", "- b", "  - c", "  - c", "    - d", "1. e", "   1. f", "```"].randomElement(using: &dice)!)
            }
            let stored = lines.joined(separator: "\n"), start = NotesText(markdown: stored), length = start.text.utf16.count
            let selection = NotesEditing.clamped(NSRange(location: Int.random(in: 0...length, using: &dice), length: 0), in: start, from: nil)
            let line = NotesLineAt(start, selection.location)!
            var keys: [(String, NSRange, NotesEdit?)] = [
                ("x", selection, NotesEditing.typed("x", in: start, selection: selection)),
                ("\n", selection, NotesEditing.returnKey(in: start, selection: selection)),
            ]
            if selection.location > line.wordsStart || (line.marker == nil && line.start > 0) {
                let letter = NSRange(location: selection.location - 1, length: 1)
                keys.append(("", letter, NotesEditing.replacing(letter, with: NotesText(), in: start)))
            }
            for (key, range, edit) in keys {
                let after = edit.map(start.applying) ?? start.replacing(range, with: NotesText(text: key))
                let read = NotesText(markdown: after.markdown(over: stored))
                XCTAssertEqual(inLines(read), inLines(after), "\(key.debugDescription) in \(show(start, range).debugDescription)")
            }
        }
    }

    /// Whatever is pressed wherever: no letter goes that was not selected, the edit is one stretch of the text, the selection is where a
    /// caret may be, and what is left reads back the same.
    func testNoKeyLosesALetter() {
        var dice = NotesDice(3)
        func letters(_ notes: NotesText) -> [UInt16] {
            NotesShown(notes).lines.flatMap { line in NotesShown(notes).units[line.wordRange].filter { !NotesUnit.isSpace($0) } }
        }
        for _ in NotesDice.rounds(600) {
            let start = NotesText(markdown: dice.notes(withTabs: false).markdown(over: ""))
            let length = start.text.utf16.count
            let from = dice.whole(Int.random(in: 0...length, using: &dice), in: start.text)
            let to = Bool.random(using: &dice) ? from : dice.whole(Int.random(in: from...length, using: &dice), in: start.text)
            let selection = NotesEditing.clamped(NSRange(location: from, length: to - from), in: start, from: nil)
            var gone = start.replacing(selection, with: NotesText())
            var edits: [(String, NotesEdit?)] = [
                ("Return", NotesEditing.returnKey(in: start, selection: selection)),
                ("Backspace", NotesEditing.backspace(in: start, selection: selection)),
                ("paste", NotesEditing.replacing(selection, with: NotesText(), in: start)),
            ]
            if selection.length > 0 {
                // The letters outside the selection, of whole lines.
                let shown = NotesShown(start)
                gone = NotesText(text: String(decoding: shown.lines.flatMap { line in
                    line.wordRange.filter { !NSLocationInRange($0, selection) }.map { shown.units[$0] } + [NotesUnit.newline]
                }, as: UTF16.self))
            }
            for (key, edit) in edits {
                guard let edit else { continue }
                XCTAssertEqual(letters(start.applying(edit)).count, letters(gone).count, "\(key) in \(show(start, selection).debugDescription)")
            }
            edits = [("Tab", NotesEditing.tab(in: start, selection: selection, outward: false)),
                     ("Shift-Tab", NotesEditing.tab(in: start, selection: selection, outward: true)),
                     ("bullets", NotesEditing.toggle(.bullet, in: start, selection: selection)),
                     ("numbers", NotesEditing.toggle(.number, in: start, selection: selection)),
                     ("bold", NotesEditing.toggle(.bold, in: start, selection: selection))]
            for (key, edit) in edits {
                guard let edit else { continue }
                let after = start.applying(edit)
                let what = "\(key) in \(show(start, selection).debugDescription) made \(show(after, edit.selection).debugDescription)"
                XCTAssertEqual(letters(after), letters(start), what)
                XCTAssertEqual(NotesEditing.clamped(edit.selection, in: after, from: nil), edit.selection, what)
                XCTAssertTrue(edit.range.upperBound <= length && edit.selection.upperBound <= after.text.utf16.count, what)
                let read = NotesText(markdown: after.markdown(over: ""))
                XCTAssertEqual(letters(read), letters(after), what)
                XCTAssertEqual(NotesShown(read).lines.map(\.marker), NotesShown(after).lines.map(\.marker), what)
            }
        }
    }
}
