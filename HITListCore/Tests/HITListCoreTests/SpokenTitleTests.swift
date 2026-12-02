import XCTest
@testable import HITListCore

/// A spoken title begins with a capital once quick add has taken its words out (brief 195): the ring's road gives the
/// parser the text with the title's first letter a capital (`capitalizingTitle(in:)`), and nothing else about the reading
/// changes.
final class SpokenTitleTests: XCTestCase {
    func parser() -> QuickAddParser {
        QuickAddParser(now: Fixed.now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    func testTheTitleBeginsWithACapital() {
        let p = parser()
        for (said, title) in [("Tomorrow call mom", "Call mom"), ("Tomorrow at four call the dentist", "Call the dentist"),
                              ("Tomorrow - call Sam", "Call Sam"), ("P1 fix the leak", "Fix the leak"),
                              ("Tomorrow \"tomorrow\" agenda", "Tomorrow agenda"), ("Four o'clock dentist tomorrow", "Dentist"),
                              ("Every day at nine take vitamins", "Take vitamins"), ("#Work tomorrow email Sam", "Email Sam"),
                              ("December twentieth call mom", "Call mom"), ("Two weeks from now follow up", "Follow up")] {
            let text = p.capitalizingTitle(in: said)
            XCTAssertEqual(p.parse(text).title, title, said)
        }
    }

    /// Left as said: a title with a capital already, a first word with capitals of its own, no title at all.
    func testWhatIsLeftAsSaid() {
        let p = parser()
        for said in ["Call mom tomorrow", "Tomorrow iPhone case", "Tomorrow eBay listing", "p1 tomorrow", "Tomorrow",
                     "Remind me to call mom", "tomorrow 9am", "Tomorrow 123 main st"] {
            XCTAssertEqual(p.capitalizingTitle(in: said), said, said)
        }
    }

    /// Only the title's first letter changes: the day, time, priority, repeat, reminder and highlights are the same.
    func testNothingElseChanges() {
        let p = parser()
        for said in ["Tomorrow call mom", "Tomorrow at four call the dentist p1", "Every day at nine take vitamins",
                     "Friday remind me 30 minutes before call Sam at 5pm", "Tomorrow, then call mom", "Tonight at 12 sleep",
                     "Next mon @errand buy stamps", "In 2 hours check the oven", "Tomorrow five guys dinner"] {
            let text = p.capitalizingTitle(in: said)
            var said = p.parse(said), capital = p.parse(text)
            XCTAssertEqual(capital.title.first?.isUppercase, true, text)
            capital.title = said.title
            said.tokens = said.tokens.map { var t = $0; t.text = t.text.lowercased(); return t }
            capital.tokens = capital.tokens.map { var t = $0; t.text = t.text.lowercased(); return t }
            XCTAssertEqual(capital, said, text)
        }
    }
}
