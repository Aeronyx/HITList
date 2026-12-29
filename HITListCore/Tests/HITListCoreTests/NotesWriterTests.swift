import XCTest
@testable import HITListCore

/// The same numbers every run.
struct NotesDice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// How many random texts a test tries: `few` each time, thirty times as many with HITLIST_NOTES_LONG=1, after a change to the rules.
    static func rounds(_ few: Int) -> Range<Int> {
        0..<(ProcessInfo.processInfo.environment["HITLIST_NOTES_LONG"] == "1" ? few * 30 : few)
    }

    static let pieces = ["*", "**", "***", "_", "__", "~~", "~", "`", "``", "```", "[", "]", "](", "(", ")", "<u>", "</u>", "<b>", "</b>", "<", ">", "\\", "\\\\", "- ", "* ",
                         "+ ", "\u{2022} ", "\u{2022}\t", "1. ", "2. ", "1) ", "10. ", "-", "1.", "#", "> ", "|", " ", "  ", "    ", "\t", "\n", "\n", "\n", "\r\n", "\r", "a", "b",
                         "word", "5", "3", "https://a.example/x", "http://", "[a](b.c)", ".", ",", "\u{1F600}", "e\u{301}", "\u{A0}", "\u{2029}", "\u{2028}", "```\n", "---"]

    mutating func text(_ most: Int = 14) -> String {
        (0..<Int.random(in: 0...most, using: &self)).map { _ in Self.pieces.randomElement(using: &self)! }.joined()
    }

    /// `offset`, or the place after the emoji it is in.
    func whole(_ offset: Int, in text: String) -> Int {
        let units = Array(text.utf16)
        return offset < units.count && UTF16.isTrailSurrogate(units[offset]) ? offset + 1 : offset
    }

    /// A description as a text view could hold it: lines with and without markers, and spans anywhere, over markers and line ends too.
    /// Without tabs among the words none of them looks like a marker once what is before it goes.
    mutating func notes(withTabs: Bool = true) -> NotesText {
        var lines: [String] = []
        for _ in 0..<Int.random(in: 1...5, using: &self) {
            var line = ""
            if Bool.random(using: &self) {
                line = String(repeating: "\t", count: Int.random(in: 0...4, using: &self))
                    + (Bool.random(using: &self) ? "\u{2022}\t" : "\(Int.random(in: 1...12, using: &self)).\t")
            }
            lines.append(line + text(6).components(separatedBy: withTabs ? .newlines : .newlines.union(.init(charactersIn: "\t"))).joined())
        }
        let text = lines.joined(separator: "\n")
        let length = text.utf16.count
        var spans: [NotesSpan] = [], at = 0
        while at < length, spans.count < 6 {
            at = whole(at + Int.random(in: 0...5, using: &self), in: text)
            let end = whole(min(length, at + Int.random(in: 1...6, using: &self)), in: text)
            guard at < end else { break }
            let link = Int.random(in: 0..<5, using: &self) == 0 ? ["https://a.example/x", "b.c", "https://a.example/(", "a b.c", "c:\\x"].randomElement(using: &self) : nil
            spans.append(NotesSpan(range: NSRange(location: at, length: end - at), style: NotesStyle(rawValue: Int.random(in: 0..<32, using: &self)), link: link))
            at = end
        }
        // A line of code from its first unit to its last is one between two ```, and its marker none: no view styles a marker.
        Array(text.utf16).eachLine { line, _ in
            for i in spans.indices where spans[i].style.contains(.code) && spans[i].range.location <= line.lowerBound {
                if spans[i].range.upperBound >= line.upperBound { spans[i].style.remove(.code) }
            }
        }
        return NotesText(text: text, spans: spans)
    }
}

/// Round 44, brief 231: what is stored of an edited description.
final class NotesWriterTests: XCTestCase {
    private func write(_ text: String, _ spans: [(String, NotesStyle)] = [], link: (String, String)? = nil, over original: String = "") -> String {
        var all = spans.map { NotesSpan(range: (text as NSString).range(of: $0.0), style: $0.1) }
        if let link { all.append(NotesSpan(range: (text as NSString).range(of: link.0), link: link.1)) }
        return NotesText(text: text, spans: all).markdown(over: original)
    }

    func testStylesAreWrittenInTheirMarks() {
        XCTAssertEqual(write("a bold word", [("bold", .bold)]), "a **bold** word")
        XCTAssertEqual(write("a word", [("a", .italic)]), "*a* word")
        XCTAssertEqual(write("a word", [("word", .underline)]), "a <u>word</u>")
        XCTAssertEqual(write("a word", [("word", .strikethrough)]), "a ~~word~~")
        XCTAssertEqual(write("a word", [("word", .code)]), "a `word`")
        XCTAssertEqual(write("a word", [("word", [.bold, .italic])]), "a ***word***")
        XCTAssertEqual(write("a word", [("word", [.bold, .underline])]), "a **<u>word</u>**")
        XCTAssertEqual(write("a `tick", [("`tick", .code)]), "a `` `tick ``")
        XCTAssertEqual(write("words", link: ("words", "https://a.example/x_(y)")), "[words](https://a.example/x_(y))")
        XCTAssertEqual(write("words", link: ("words", "https://a.example/x y")), "[words](<https://a.example/x y>)")
        XCTAssertEqual(write("https://a.example", link: ("https://a.example", "https://a.example")), "https://a.example")
        // Overlapping styles nest.
        XCTAssertEqual(NotesText(text: "one two three", spans: [
            NotesSpan(range: NSRange(location: 0, length: 4), style: .bold), NotesSpan(range: NSRange(location: 4, length: 3), style: [.bold, .italic]),
        ]).markdown(over: ""), "**one *two*** three")
    }

    /// "Spaces at a run's ends go outside its marks": `**word **` is no bold anywhere.
    func testSpacesStayOutsideTheMarks() {
        XCTAssertEqual(write("a bold word", [(" bold ", .bold)]), "a **bold** word")
        XCTAssertEqual(write("a bold word", [("bold ", .underline)]), "a <u>bold</u> word")
        XCTAssertEqual(write("a  b", [("  ", .bold)]), "a  b")
    }

    func testMarksBesideMarksBecomeTags() {
        // Bold that begins right where italic ends: "*a***b**" says something else.
        let notes = NotesText(text: "ab", spans: [NotesSpan(range: NSRange(location: 0, length: 1), style: .italic),
                                                  NotesSpan(range: NSRange(location: 1, length: 1), style: .bold)])
        let written = notes.markdown(over: "")
        XCTAssertEqual(NotesText(markdown: written), notes, written)
    }

    func testListsAreWrittenAsMarkdown() {
        XCTAssertEqual(write("\u{2022}\ta\n\t\u{2022}\tb\n\t\t1.\tc\n\u{2022}\td"), "- a\n    - b\n        1. c\n- d")
        XCTAssertEqual(write("1.\ta\n2.\tb\n\t1.\tc"), "1. a\n2. b\n    1. c")
        XCTAssertEqual(write("\u{2022}\t"), "- ")
    }

    func testOnlyWhatWouldBeAMarkGetsABackslash() {
        let plain = ["5*3*2", "snake_case", "C:\\x and \\\\server", "a * b", "2026. A year", "-", "[ ] box", "# Heading", "f[i](x)", "a < b", "Save 5% - 10%", "1.5"]
        for text in plain { XCTAssertEqual(write(text), text) }
        XCTAssertEqual(write("*stars*"), "\\*stars\\*")
        XCTAssertEqual(write("- a dash"), "\\- a dash")
        XCTAssertEqual(write("1. a number"), "1\\. a number")
        XCTAssertEqual(write("a `tick` b"), "a \\`tick\\` b")
        XCTAssertEqual(write("<u>x</u>"), "\\<u>x\\</u>")
        XCTAssertEqual(write("[a](https://b.example)"), "[a\\](https://b.example)")
        XCTAssertEqual(write("\\*"), "\\\\\\*")
    }

    func testOpeningAndClosingWritesNothing() {
        var dice = NotesDice(1)
        for _ in NotesDice.rounds(20_000) {
            let text = dice.text()
            XCTAssertEqual(Array(NotesText(markdown: text).markdown(over: text).utf8), Array(text.utf8), text.debugDescription)
        }
    }

    private let trip = """
        # Trip
        Intro with *stars* and __bold__.

        * first
          + second
          + third, __bold__
        * fourth

        1. one
        1. two
        1. three

        5) five
        6) six\r
        A | table
        |---|

        ```
        - code
        ```
        \tindented\t
        • dot
          • dot dot
        See <b>this</b> [link](<a b.c>) \\*here\\*
        \\- no item
        """

    /// Every line but the one that is typed in keeps its own bytes.
    func testAnotherLineKeepsItsBytes() {
        let shown = NotesText(markdown: trip)
        let stored = trip.components(separatedBy: "\n")
        let lines = shown.text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, stored.count)
        for index in lines.indices where !lines[index].isEmpty && !lines[index].hasPrefix("```") {
            // A letter more at the end of the line.
            let end = lines[...index].joined(separator: "\n").utf16.count
            var changed = shown
            changed.text = (shown.text as NSString).replacingCharacters(in: NSRange(location: end, length: 0), with: "X")
            changed.spans = shown.spans.map {
                var span = $0
                if span.range.location >= end { span.range.location += 1 }
                return span
            }
            let written = changed.markdown(over: trip).components(separatedBy: "\n")
            XCTAssertEqual(written.count, stored.count)
            // In "1. 1. 1." the others get the numbers they are shown with.
            for other in written.indices where other != index && !(9...11).contains(other) {
                XCTAssertEqual(written[other], stored[other], "line \(other) as line \(index) was typed in")
            }
        }
    }

    func testANumberedListThatChangedIsNumberedAsShown() {
        let stored = "1. __a__\n1. b\n1. c\n\n1. other\n1. list"
        var shown = NotesText(markdown: stored)
        XCTAssertEqual(shown.text, "1.\ta\n2.\tb\n3.\tc\n\n1.\tother\n2.\tlist")
        shown.text = shown.text.replacingOccurrences(of: "\tb\n3.\tc", with: "\tb\n3.\tnew\n4.\tc")
        XCTAssertEqual(shown.markdown(over: stored), "1. __a__\n2. b\n3. new\n4. c\n\n1. other\n1. list")
    }

    func testALineTakesTheIndentationAndTheMarkOfItsNeighbours() {
        let stored = "* a\n  * b\n  * c\n* d"
        var shown = NotesText(markdown: stored)
        shown.text = "\u{2022}\ta\n\t\u{2022}\tb\n\t\u{2022}\tnew\n\t\u{2022}\tc\n\u{2022}\td\n\u{2022}\tlast"
        XCTAssertEqual(shown.markdown(over: stored), "* a\n  * b\n  * new\n  * c\n* d\n* last")
        // The first line of a list that is set in, and the first of a level.
        XCTAssertEqual(NotesText(text: "\u{2022}\tA\n\u{2022}\tb").markdown(over: "  - a\n  - b"), "  - A\n  - b")
        XCTAssertEqual(NotesText(text: "\u{2022}\ta\n\t\u{2022}\tB\n\t\u{2022}\tc").markdown(over: "- a\n   - b\n   - c"), "- a\n   - B\n   - c")
    }

    /// An item loses the one it was under, by a change no rule was asked about (an input method, another program): those beside it stay
    /// beside it, and none of their bytes change.
    func testItemsWithoutTheOneAboveStayBesideEachOther() {
        let stored = "1. a\n\n\n   - b\n   - c\n      - d\n   - e\n2. f"
        var shown = NotesText(markdown: stored)
        XCTAssertEqual(shown.text, "1.\ta\n\n\n\t\u{2022}\tb\n\t\u{2022}\tc\n\t\t\u{2022}\td\n\t\u{2022}\te\n2.\tf")
        shown.text = shown.text.replacingOccurrences(of: "\n\n\n", with: "\n\nwords\n")
        let written = shown.markdown(over: stored)
        XCTAssertEqual(written, "1. a\n\nwords\n   - b\n   - c\n      - d\n   - e\n2. f")
        XCTAssertEqual(NotesText(markdown: written).text, "1.\ta\n\nwords\n\u{2022}\tb\n\u{2022}\tc\n\t\u{2022}\td\n\u{2022}\te\n2.\tf")
        // Written for the first time.
        XCTAssertEqual(write("\t\u{2022}\ta\n\t\u{2022}\tb\n\t\t\u{2022}\tc\n\u{2022}\td"), "- a\n- b\n    - c\n- d")
    }

    func testAnItemThatMovesKeepsItsWordsAsTheyWere() {
        let stored = "- __a__\n- b <b>c</b>\n- d"
        var shown = NotesText(markdown: stored)
        shown.text = shown.text.replacingOccurrences(of: "\n\u{2022}\tb", with: "\n\t\u{2022}\tb")
        shown.spans[1].range.location += 1
        XCTAssertEqual(shown.markdown(over: stored), "- __a__\n    - b <b>c</b>\n- d")
    }

    func testLineEndsStayWhatTheyWere() {
        XCTAssertEqual(NotesText(text: "a\nnew\nb").markdown(over: "a\r\nb"), "a\r\nnew\r\nb")
        XCTAssertEqual(NotesText(text: "a\nb\nc").markdown(over: "a\nb"), "a\nb\nc")
    }

    func testCodeStaysCode() {
        let stored = "```swift\nlet a = 1\n- b\n```\nEnd"
        var shown = NotesText(markdown: stored)
        shown.text += "!"
        XCTAssertEqual(shown.markdown(over: stored), stored + "!")
        // A line more in the block, which nobody styled.
        shown.text = "```swift\nlet a = 1\nlet *b* = 2\n- b\n```\nEnd"
        shown.spans = [NotesSpan(range: NSRange(location: 9, length: 9), style: .code), NotesSpan(range: NSRange(location: 31, length: 3), style: .code)]
        XCTAssertEqual(shown.markdown(over: stored), "```swift\nlet a = 1\nlet *b* = 2\n- b\n```\nEnd")
        // A style on nothing but blanks makes no words of a block.
        let set = "a\n  ```  \n  b\n  ```"
        var bold = NotesText(markdown: set)
        for blanks in [NSRange(location: 2, length: 2), NSRange(location: 7, length: 2)] {
            bold.spans = [NotesSpan(range: NSRange(location: 0, length: 1), style: .bold), NotesSpan(range: blanks, style: [.bold, .underline]),
                          NotesSpan(range: NSRange(location: 10, length: 3), style: .code)]
            XCTAssertEqual(bold.markdown(over: set), "**a**\n  ```  \n  b\n  ```")
        }
        // Ticks round lines that are more than letters are only ticks.
        let list = NotesText(text: "```\n\u{2022}\ta\n```")
        XCTAssertEqual(NotesText(markdown: list.markdown(over: "")), list)
    }

    /// At every key the editor asks for what to store. In a build that is not optimized this takes about 10 ms, in the app under one; the
    /// limit is for a busy Mac, and for a rule that would look through the whole text for each line of it.
    func testAKeyInALongDescription() {
        let paragraph = trip + "\nPlain words of an ordinary paragraph that goes on for a while, without a mark in it anywhere, as most do.\n"
        let stored = String(repeating: paragraph, count: 20_000 / paragraph.utf16.count + 1)
        let shown = NotesText(markdown: stored)
        let typed = shown.replacing(NSRange(location: shown.text.utf16.count / 2, length: 0), with: NotesText(text: "x"))
        let took = (0..<5).map { _ in ContinuousClock().measure { _ = typed.markdown(over: stored) } }.min()!
        XCTAssertLessThan(took, .milliseconds(150))
        XCTAssertGreaterThan(stored.utf16.count, 20_000)
    }

    /// What is written shows the same when it is opened again, whatever was stored before.
    func testWhatIsWrittenReadsBackTheSame() {
        var dice = NotesDice(2)
        for round in NotesDice.rounds(3_000) {
            let stored = dice.text()
            var notes = dice.notes()
            if round % 3 == 0 {
                // Typed into what was stored, as a person does.
                notes = NotesText(markdown: stored)
                let length = notes.text.utf16.count
                let at = Int.random(in: 0...length, using: &dice)
                let piece = dice.text(2).components(separatedBy: .newlines).joined()
                let text = notes.text as NSString
                if text.rangeOfComposedCharacterSequences(for: NSRange(location: at, length: 0)).location == at {
                    notes.text = text.replacingCharacters(in: NSRange(location: at, length: 0), with: piece)
                    notes.spans = notes.spans.compactMap { span in
                        var span = span
                        if span.range.location >= at { span.range.location += piece.utf16.count } else if NSMaxRange(span.range) > at {
                            span.range.length += piece.utf16.count
                        }
                        return span
                    }
                }
            }
            let written = notes.markdown(over: stored)
            assertSame(NotesText(markdown: written), notes, "\(look(notes).debugDescription) over \(stored.debugDescription) wrote \(written.debugDescription)")
            // And once more: what was read back is written as it stands.
            XCTAssertEqual(NotesText(markdown: written).markdown(over: written), written)
        }
    }

    /// The same letters in the same lists and styles, but for what Markdown cannot say: a blank at an item's start or at the ends of what is
    /// bold, a level without an item above to be under, two items in a row with one number, an address that is no link. Lines of plain
    /// letters between ``` are code when they are read.
    private func assertSame(_ read: NotesText, _ meant: NotesText, _ message: @autoclosure () -> String) {
        let a = NotesShown(read), b = NotesShown(meant)
        guard a.lines.count == b.lines.count else { return XCTFail("other lines: \(message())") }
        // The shown levels of the item before and of those it is under: an item is as deep as it has parents, so brothers stay brothers.
        var parents: [Int] = [], isInItem = false
        for (x, y) in zip(a.lines, b.lines) {
            func blanks(_ shown: NotesShown, _ line: NotesShown.Line) -> Int {
                line.marker == nil ? 0 : shown.units[line.wordRange].prefix(while: NotesUnit.isBlank).count
            }
            let words = Array(b.units[y.wordRange].dropFirst(blanks(b, y)))
            // "1\.\t" reads as the marker it looks like.
            XCTAssertEqual(x.marker == nil, y.marker == nil, message())
            XCTAssertEqual(Array(a.units[x.wordRange].dropFirst(blanks(a, x))), words, message())
            if let marker = y.marker {
                parents.removeAll { $0 >= marker.level }
                XCTAssertEqual(x.marker?.level, parents.count, message())
                XCTAssertEqual(x.marker?.number == nil, marker.number == nil, message())
                parents.append(marker.level)
                isInItem = true
            } else {
                if let first = words.first, !NotesUnit.isBlank(first), !isInItem { parents = [] }
                isInItem = !parents.isEmpty && !words.allSatisfy(NotesUnit.isBlank)
            }
            let inRead = styles(a, x, skipping: blanks(a, x)), inMeant = styles(b, y, skipping: blanks(b, y))
            guard inRead.count == words.count, inMeant.count == words.count else { return XCTFail(message()) }
            for i in words.indices where !NotesUnit.isSpace(words[i]) {
                if inRead[i].style != inMeant[i].style {
                    XCTAssertEqual(inRead[i].style, .code, message())
                    XCTAssertEqual(inMeant[i].style, [], message())
                }
                if let link = inMeant[i].link, NotesInline.isAddress(Array(link.utf16)) { XCTAssertEqual(inRead[i].link, link, message()) }
            }
        }
    }

    private func styles(_ shown: NotesShown, _ line: NotesShown.Line, skipping: Int) -> [(style: NotesStyle, link: String?)] {
        var out = [(style: NotesStyle, link: String?)](repeating: ([], nil), count: line.wordRange.count)
        for span in shown.spans[line.spans] {
            for i in span.range.lowerBound..<span.range.upperBound { out[i - line.words] = (span.style, span.link) }
        }
        return Array(out.dropFirst(skipping))
    }
}
