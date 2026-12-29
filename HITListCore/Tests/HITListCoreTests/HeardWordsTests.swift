import XCTest
@testable import HITListCore

/// Brief 237 (round 44): what a transcriber writes, as quick add reads it. The left sides are what Apple's two transcribers wrote for
/// recordings of these sentences on macOS 27.2.
final class HeardWordsTests: XCTestCase {
    private func parser() -> QuickAddParser {
        QuickAddParser(now: Fixed.now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    func testClocksAreReadable() {
        for (heard, readable) in [("Meet Anna at 5.30 p.m.", "Meet Anna at 5:30 pm"), ("Meet Anna at 5:30 PM", "Meet Anna at 5:30 PM"),
                                  ("Movie tonight at 745 p.m.", "Movie tonight at 7:45 pm"), ("Meet Anna tomorrow at 530 p.m.", "Meet Anna tomorrow at 5:30 pm"),
                                  ("Standup every weekday at 9.15 AM.", "Standup every weekday at 9:15 AM."),
                                  ("Buy milk tomorrow at 4 p.m.", "Buy milk tomorrow at 4 pm"), ("Call at 10.05", "Call at 10:05"),
                                  ("Call at 10.05.", "Call at 10:05."), ("Water the plants at 9 a. m. on Friday", "Water the plants at 9 am on Friday"),
                                  ("At 1130 am dentist", "At 11:30 am dentist"), ("Train at 17.45 tomorrow", "Train at 17:45 tomorrow")] {
            XCTAssertEqual(QuickAddParser.clocksReadable(in: heard), readable)
        }
    }

    func testWhatIsNoClockStays() {
        for words in ["Pay 5.30 to Sam", "Update to version 9.15", "Lunch at 745 Main Street", "Buy 2.50 meters of rope", "Sell at 9.301",
                      "Interest at 4.25% or less", "Call A.P. Miller", "Buy 930 stamps", "Set it at 10.75"] {
            XCTAssertEqual(QuickAddParser.clocksReadable(in: words), words)
        }
    }

    func testThePauseLeavesNoStopInTheTitle() {
        let p = parser()
        for (heard, title) in [("Buy milk. Tomorrow at 4 pm", "Buy milk"), ("Buy milk. Tomorrow at 4 pm. Priority one", "Buy milk"),
                               ("Call Dr. Lee. Tomorrow", "Call Dr. Lee"), ("Tomorrow at 4 pm. Buy milk", "Buy milk")] {
            let text = p.droppingPause(in: heard)
            var said = p.parse(heard), read = p.parse(text)
            XCTAssertEqual(read.title, title, heard)
            said.title = ""; read.title = ""
            said.tokens = []; read.tokens = []
            XCTAssertEqual(read, said, "the day, the time and the priority are the same: \(heard)")
        }
    }

    func testAStopOfTheTitlesOwnStays() {
        let p = parser()
        for words in ["Buy milk. And eggs", "Buy milk. And eggs tomorrow", "Wait... tomorrow", "Buy milk", "Buy milk tomorrow", "", "."] {
            XCTAssertEqual(p.droppingPause(in: words), words)
        }
    }
}
