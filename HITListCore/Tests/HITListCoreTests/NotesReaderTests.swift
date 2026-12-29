import XCTest
@testable import HITListCore

/// `notes` as a line of a table: "{b|bold}", "{bi|both}", "{u|under}", "{s|struck}", "{c|code}", "{words}(address)", a tab as "→".
func look(_ notes: NotesText) -> String {
    let units = Array(notes.text.utf16)
    var out = "", at = 0
    func words(_ range: Range<Int>) -> String {
        String(decoding: units[range], as: UTF16.self).replacingOccurrences(of: "\t", with: "→")
    }
    for span in notes.spans {
        out += words(at..<span.range.location)
        let names: [(NotesStyle, String)] = [(.bold, "b"), (.italic, "i"), (.underline, "u"), (.strikethrough, "s"), (.code, "c")]
        let name = names.filter { span.style.contains($0.0) }.map(\.1).joined()
        at = NSMaxRange(span.range)
        out += "{" + (name.isEmpty ? "" : name + "|") + words(span.range.location..<at) + "}" + (span.link.map { "(\($0))" } ?? "")
    }
    return out + words(at..<units.count)
}

/// Round 44, brief 231: what a stored description shows.
final class NotesReaderTests: XCTestCase {
    private func assertReads(_ table: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (markdown, expected) in table {
            XCTAssertEqual(look(NotesText(markdown: markdown)), expected, "reading \(markdown.debugDescription)", file: file, line: line)
        }
    }

    func testStyles() {
        assertReads([
            ("**bold** words", "{b|bold} words"),
            ("__bold__ words", "{b|bold} words"),
            ("*slanted* words", "{i|slanted} words"),
            ("_slanted_ words", "{i|slanted} words"),
            ("<u>under</u> words", "{u|under} words"),
            ("~~struck~~ words", "{s|struck} words"),
            ("`code` words", "{c|code} words"),
            ("<b>b</b> <strong>b</strong> <i>i</i> <em>i</em> <s>s</s> <del>s</del> <U>u</U>",
             "{b|b} {b|b} {i|i} {i|i} {s|s} {s|s} {u|u}"),
            ("***both***", "{bi|both}"),
            ("**bold *and slanted* bold**", "{b|bold }{bi|and slanted}{b| bold}"),
            ("*slanted **and bold** slanted*", "{i|slanted }{bi|and bold}{i| slanted}"),
            ("***both** slanted*", "{bi|both}{i| slanted}"),
            ("***both* bold**", "{bi|both}{b| bold}"),
            ("a**bold**b*slanted*c", "a{b|bold}b{i|slanted}c"),
            ("**<u>~~all~~</u>**", "{bus|all}"),
            ("**`code`** in bold", "{bc|code} in bold"),
            ("`**no marks** in code`", "{c|**no marks** in code}"),
            ("`` a ` tick ``", "{c|a ` tick}"),
            ("_snake_case_", "{i|snake_case}"),
            ("*a*b*c*", "{i|a}b{i|c}"),
            ("**a**\n**b**", "{b|a}\n{b|b}"),
        ])
    }

    func testWhatIsNoMarkdownIsWords() {
        let texts = [
            "5*3*2", "5 * 3 * 2 = 30", "snake_case_name and __init", "a_b_c_", "\\\\server\\share", "C:\\x\\y", "C:\\Users\\me", "-", "a\n-\nb", "*", "+",
            "1.", "2026. A year", "1.5 litres", "3.14", "#1", "# Heading", "## Another", "> A quote", "| a | b |\n|---|---|\n| 1 | 2 |",
            "---", "***", "* * *", "- - -", "___", "**", "****", "** no **", "**open", "open**", "*open", "~~open", "~one~", "~~~three~~~", "`open", "``",
            "[ ] box", "[x] done", "[1]", "arr[i](x)", "[words] (https)", "[](x.y)", "<u>open", "open</u>", "<br>", "<div>x</div>", "a < b > c", "```",
            "```swift", "http:// nothing", "a://b", "12:30//13:00", "line one\nline two\n\nline four", "   set in", "\ttabbed", "Tabs\tinside",
            "\u{1F600} * \u{1F600}", "e\u{301}_x_e\u{301}", "", "\n", "\n\n", " ", "don`t", "5 '*' 6", "**bold\nbold**",
            "1234 Main St.", "10) ", "10)", "it's 7*8, 9*", "\u{2022}", "\u{2022}Oat", "-5 degrees", "+1 555 0100", "*.txt", "--flag", "1.a",
        ]
        for text in texts where text != "10) " {
            let read = NotesText(markdown: text)
            XCTAssertEqual(read.text, text)
            XCTAssertEqual(read.spans, [], text.debugDescription)
        }
    }

    func testBackslashes() {
        assertReads([
            ("\\*not slanted\\*", "*not slanted*"),
            ("\\**slanted*", "*{i|slanted}"),
            ("snake\\_case\\_name", "snake_case_name"),
            ("\\\\*slanted*", "\\{i|slanted}"),
            ("\\\\\\*", "\\*"),
            ("\\\\", "\\\\"),
            ("\\- no item", "- no item"),
            ("  \\- no item", "  - no item"),
            ("2026\\. A year", "2026. A year"),
            ("1\\. no item", "1. no item"),
            ("1\\) no item", "1) no item"),
            ("a 1\\. b", "a 1\\. b"),
            ("\\# no heading", "# no heading"),
            ("a \\# b", "a \\# b"),
            ("\\<u>x\\</u>", "<u>x</u>"),
            ("\\`x\\`", "`x`"),
            ("`a\\`", "{c|a\\}"),
            ("\\[a](https://b.example)", "[a]({https://b.example}(https://b.example))"),
        ])
    }

    func testLinks() {
        assertReads([
            ("[words](https://a.example)", "{words}(https://a.example)"),
            ("See [the **plan**](https://a.example/plan_b), then", "See {the }(https://a.example/plan_b){b|plan}(https://a.example/plan_b), then"),
            ("**[words](https://a.example)**", "{b|words}(https://a.example)"),
            ("[a](<https://a.example/x y>)", "{a}(https://a.example/x y)"),
            ("[wiki](https://a.example/x_(y))", "{wiki}(https://a.example/x_(y))"),
            ("[wiki](https://a.example/x\\(y)", "{wiki}(https://a.example/x(y)"),
            ("[write](mailto:a@b.example)", "{write}(mailto:a@b.example)"),
            ("[file](notes.md) and [part](#two)", "{file}(notes.md) and {part}(#two)"),
            ("[a [b] c](https://a.example)", "{a [b] c}(https://a.example)"),
            ("[a [b](https://b.example) c](https://a.example)", "[a {b}(https://b.example) c]({https://a.example}(https://a.example))"),
            ("[title](https://a.example \"no\")", "[title]({https://a.example}(https://a.example) \"no\")"),
            ("*a [b* c](https://a.example)", "*a {b* c}(https://a.example)"),
            ("https://a.example/a_b_c?d=*e*", "{https://a.example/a_b_c?d=*e}(https://a.example/a_b_c?d=*e)*"),
            ("Go to https://a.example.", "Go to {https://a.example}(https://a.example)."),
            ("(https://a.example/x)", "({https://a.example/x}(https://a.example/x))"),
            ("https://a.example/x_(y), z", "{https://a.example/x_(y)}(https://a.example/x_(y)), z"),
            ("**https://a.example**", "{b|https://a.example}(https://a.example)"),
            ("**At https://a.example**, now", "{b|At }{b|https://a.example}(https://a.example), now"),
            ("<https://a.example/x>", "{https://a.example/x}(https://a.example/x)"),
            ("HTTP://A.example", "{HTTP://A.example}(HTTP://A.example)"),
            ("https://a.example/foo\\_bar", "{https://a.example/foo_bar}(https://a.example/foo_bar)"),
            ("[https://a.example/x](https://a.example/x)", "{https://a.example/x}(https://a.example/x)"),
            ("xhttps://a.example", "xhttps://a.example"),
            // Brackets with an end are its own, as parentheses are.
            ("https://a.example/x[1][b]/y.", "{https://a.example/x[1][b]/y}(https://a.example/x[1][b]/y)."),
            ("https://a.example/x\\[\\]=4", "{https://a.example/x[]=4}(https://a.example/x[]=4)"),
            ("[see https://a.example/x[1]]", "[see {https://a.example/x[1]}(https://a.example/x[1])]"),
            ("[https://a.example/x[1]](https://b.example)", "{https://a.example/x[1]}(https://b.example)"),
            ("https://a.example/x[the plan](https://b.example)", "{https://a.example/x}(https://a.example/x){the plan}(https://b.example)"),
            ("https://a.example/x[1", "{https://a.example/x}(https://a.example/x)[1"),
            ("https://a.example/x[plan](https://b.example)", "{https://a.example/x}(https://a.example/x){plan}(https://b.example)"),
            ("[https://a.example/x\\[1](https://b.example)", "{https://a.example/x[1}(https://b.example)"),
            ("`https://a.example`", "{c|https://a.example}"),
        ])
    }

    func testLists() {
        assertReads([
            ("- a\n* b\n+ c\n• d\n•\te", "•→a\n•→b\n•→c\n•→d\n•→e"),
            ("1. a\n2. b\n3) c", "1.→a\n2.→b\n3.→c"),
            ("-   three spaces\n1.  two", "•→three spaces\n1.→two"),
            ("- ", "•→"),
            ("1. ", "1.→"),
            // Two, three or four spaces, or a tab, to a level.
            ("- a\n  - b\n    - c\n  - d\n- e", "•→a\n→•→b\n→→•→c\n→•→d\n•→e"),
            ("- a\n    - b\n        - c\n    - d", "•→a\n→•→b\n→→•→c\n→•→d"),
            ("- a\n\t- b\n\t\t- c", "•→a\n→•→b\n→→•→c"),
            ("1. a\n   - b\n   - c\n2. d", "1.→a\n→•→b\n→•→c\n2.→d"),
            ("- a\n - b", "•→a\n•→b"),
            // The first is always on the first level, and no line goes down more than one at once.
            ("    - a\n    - b", "•→a\n•→b"),
            ("- a\n            - b", "•→a\n→•→b"),
            ("- 0\n  - 1\n    - 2\n      - 3\n        - 4\n          - 5\n        - 4\n- 0",
             "•→0\n→•→1\n→→•→2\n→→→•→3\n→→→→•→4\n→→→→•→5\n→→→→•→4\n•→0"),
            // A blank line, a line set in and words right under an item belong to the list, as Markdown has it; any other line ends it.
            ("- a\n\n  - b", "•→a\n\n→•→b"),
            ("- a\n  more\n  - b", "•→a\n  more\n→•→b"),
            ("- a\nmore\n  - b", "•→a\nmore\n→•→b"),
            ("- a\nmore\nand more\n  - b\n- c", "•→a\nmore\nand more\n→•→b\n•→c"),
            ("- a\n\nmore\n  - b", "•→a\n\nmore\n•→b"),
            ("- a\n\n  more\nand more\n  - b", "•→a\n\n  more\nand more\n→•→b"),
            ("- a\n\n```\nx\n```\n  - b", "•→a\n\n```\n{c|x}\n```\n•→b"),
            ("- a\n\n  ```\n  x\n\n  ```\n  - b", "•→a\n\n  ```\n{c|  x}\n\n  ```\n→•→b"),
            ("Shopping:\n- milk\n- **eggs**", "Shopping:\n•→milk\n•→{b|eggs}"),
            ("- [ ] open\n- [x] done", "•→[ ] open\n•→[x] done"),
            ("- a\r\n- b\r\n\r\nc", "•→a\n•→b\n\nc"),
        ])
    }

    func testNumbers() {
        assertReads([
            // Markdown counts "1. 1. 1." through; every other number is the one written.
            ("1. a\n1. b\n1. c", "1.→a\n2.→b\n3.→c"),
            ("1. a\n1. b\n2. c", "1.→a\n2.→b\n3.→c"),
            ("10. Oct\n25. Dec", "10.→Oct\n25.→Dec"),
            ("3. c\n2. b\n1. a", "3.→c\n2.→b\n1.→a"),
            ("1. a\n\n2. b\n\n3. c", "1.→a\n\n2.→b\n\n3.→c"),
            ("1. a\n\n1. b", "1.→a\n\n1.→b"),
            ("1. a\ntext\n1. b", "1.→a\ntext\n1.→b"),
            ("1. a\n   1. x\n   1. y\n1. b\n   1. z", "1.→a\n→1.→x\n→2.→y\n2.→b\n→1.→z"),
            ("999. a\n999. b\n1000. c", "999.→a\n999.→b\n1000. c"),
        ])
    }

    func testCodeBetweenFencesIsVerbatim() {
        assertReads([
            ("```swift\nlet a = b * c * d\n- **x**\n```\n- item", "```swift\n{c|let a = b * c * d}\n{c|- **x**}\n```\n•→item"),
            ("```\n1.\tx\n```", "```\n{c|1.→x}\n```"),
            ("- a\n  ```\n  code\n  ```\n  - b", "•→a\n  ```\n{c|  code}\n  ```\n→•→b"),
            ("```\n- not ended", "```\n•→not ended"),
            ("````\n```\nx\n````", "````\n{c|```}\n{c|x}\n````"),
            ("```one line```", "{c|one line}"),
        ])
        // The marker of a line of code is no marker.
        XCTAssertNil(NotesShown(NotesText(markdown: "```\n1.\tx\n```")).lines[1].marker)
    }

    /// What Todoist's editor and Claude put into a description.
    func testWhatTodoistAndClaudeWrite() {
        assertReads([
            ("**Summary**\n\nThe trip has *three* parts:\n\n1. **Book** the flight\n   - Window seat\n   - No later than 9:00\n2. Pack\n\nSee [the list](https://a.example/list).",
             "{b|Summary}\n\nThe trip has {i|three} parts:\n\n1.→{b|Book} the flight\n→•→Window seat\n→•→No later than 9:00\n2.→Pack\n\nSee {the list}(https://a.example/list)."),
            ("## Plan\n- **Monday:** call\n- **Tuesday:** write", "## Plan\n•→{b|Monday:} call\n•→{b|Tuesday:} write"),
            ("*   Milk\n*   Eggs\n    *   Brown", "•→Milk\n•→Eggs\n→•→Brown"),
            ("Run `scripts/test.sh core` first", "Run {c|scripts/test.sh core} first"),
            ("| When | What |\n|---|---|\n| **Mon** | Call |", "| When | What |\n|---|---|\n| {b|Mon} | Call |"),
            ("file\\_name\\_two \\[draft\\]", "file_name_two [draft]"),
            ("### Steps\n1. Install it:\n   ```bash\n   brew install x_y\n   ```\n2. Run **`x`**\n\n> Note: *slow*",
             "### Steps\n1.→Install it:\n   ```bash\n{c|   brew install x_y}\n   ```\n2.→Run {bc|x}\n\n> Note: {i|slow}"),
            ("- [ ] **Milk** (2 L)\n- [x] ~~Eggs~~", "•→[ ] {b|Milk} (2 L)\n•→[x] {s|Eggs}"),
            ("[**Q3 plan**](https://docs.example/d/1_a-B/edit#h=x) — due *Fri*",
             "{b|Q3 plan}(https://docs.example/d/1_a-B/edit#h=x) — due {i|Fri}"),
            ("1. **One**\n\n   More about it.\n\n2. **Two**\n   * a\n   * b", "1.→{b|One}\n\n   More about it.\n\n2.→{b|Two}\n→•→a\n→•→b"),
            ("Budget: $5*2 + 10% ~ $20, see a_b.c@x.example", "Budget: $5*2 + 10% ~ $20, see a_b.c@x.example"),
            ("First line  \nsecond\n\n---\n\n_Added by_ __Ana__", "First line  \nsecond\n\n---\n\n{i|Added by} {b|Ana}"),
            ("Oat\n• Oat\n• Soy", "Oat\n•→Oat\n•→Soy"),
        ])
    }

    func testOffsetsAreThoseOfTheTextViews() {
        let read = NotesText(markdown: "\u{1F1E8}\u{1F1ED} **\u{1F600}e\u{301}** x")
        XCTAssertEqual(read.spans, [NotesSpan(range: NSRange(location: 5, length: 4), style: .bold)])
        XCTAssertEqual((read.text as NSString).substring(with: read.spans[0].range), "\u{1F600}e\u{301}")
    }

    /// A line of nothing but marks, 20,000 long, is still read in one pass.
    func testMarksWithoutEndAreReadInOnePass() {
        let pieces = ["*", "**a", "_a", "[", "[a](b", "[a](b.c", "`", "`a``", "<", "<u>", "</u>", "~~a", "\\", "\\*", "*a_b", "https://", "](", "<https://a", "a*b**c",
                      "```\n", "- ", "1. a\n", "    - a\n", "* *", "**a** "]
        for piece in pieces {
            let text = String(repeating: piece, count: 20_000 / piece.count)
            let clock = ContinuousClock()
            let took = clock.measure { _ = NotesText(markdown: text).text.count }
            XCTAssertLessThan(took, .seconds(2), "\(piece.debugDescription) took \(took)")
        }
    }
}
