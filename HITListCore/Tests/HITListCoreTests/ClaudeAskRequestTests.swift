import XCTest
@testable import HITListCore

/// Brief 216: what "Ask HITList" makes of a request in plain words. The person reads those words on Claude Duet's card
/// before they allow the run, so they are words and not a code; and since they may be anything, whatever is not clearly
/// a change changes nothing.
final class ClaudeAskRequestTests: XCTestCase {
    private func ask(_ text: String?) -> ClaudeAskRequest {
        ClaudeAskRequest(text, now: Fixed.now, calendar: Fixed.calendar)
    }

    private func target(_ title: String) -> ClaudeAskTarget { ClaudeAskTarget(title) }

    // MARK: Help and lists

    func testNothingOrHelpIsHelp() {
        for text in [nil, "", "  \n ", "help", "Help?", "?", "what can I ask?", "What can you do"] {
            XCTAssertEqual(ask(text), .help, text ?? "nil")
        }
        XCTAssertEqual(ask("list my tasks"), .help, "no day and no filter: what can be asked, with today's list")
        XCTAssertEqual(ask("What's on my HITList?"), .help)
    }

    func testTheFourListsInPlainWords() {
        let said: [(ClaudeAskList, [String])] = [
            (.today, ["today", "Today?", "TODAY", "show today", "list today", "what's on my list today?", "What’s due today",
                      "today's tasks", "Today’s tasks", "show me my tasks for today", "how many tasks do I have today?",
                      "please list today"]),
            (.overdue, ["overdue", "what's overdue?", "anything overdue?", "show overdue tasks", "do I have any overdue tasks?"]),
            (.inbox, ["inbox", "my inbox", "what's in my inbox?", "show me the inbox"]),
            (.upcoming, ["upcoming", "upcoming tasks", "what's upcoming?", "What's coming up?"]),
        ]
        for (list, texts) in said {
            for text in texts { XCTAssertEqual(ask(text), .list(list), text) }
        }
    }

    func testAnyFilterTheConnectorTakesIsAList() {
        for filter in ["p1 & #Work", "#Work", "@errand", "7 days", "tomorrow", "no date", "this week", "completed",
                       "(today | overdue) & p1", "#\"Home Reno\" & p2", "search: dentist", "today, p1", "done & #Work"] {
            XCTAssertEqual(ask(filter), .list(.filter(filter)), filter)
        }
        XCTAssertEqual(ask("show p1 & #Work"), .list(.filter("p1 & #Work")))
        XCTAssertEqual(ask("what's due this week?"), .list(.filter("this week")))
        XCTAssertEqual(ask("what do I have due tomorrow"), .list(.filter("tomorrow")))
        XCTAssertEqual(ask("what's due jan 3"), .list(.filter("jan 3")))
        XCTAssertEqual(ask("tasks in #Work"), .list(.filter("#Work")))
        XCTAssertEqual(ask("show my p1 tasks"), .list(.filter("p1")))
        XCTAssertEqual(ask("p1 tasks due today"), .list(.filter("p1 & today")), "several terms in one sentence")
        XCTAssertEqual(ask("p1 tasks in #Work this week"), .list(.filter("p1 & #Work & this week")))
        XCTAssertEqual(ask("Give me my tasks for today and tomorrow"), .list(.filter("today | tomorrow")))
        XCTAssertEqual(ask("show overdue and p1 tasks"), .list(.filter("overdue | p1")))
        XCTAssertEqual(ask("Hi! What do I need to do today?"), .list(.today))
        for text in ["what about today and", "tasks for tom", "tasks for today or milk"] {
            XCTAssertEqual(ask(text), .words(text), "\(text): no guess at half a sentence")
        }
        for text in ["all", "all tasks", "everything", "list all my tasks", "open tasks", "show all open tasks"] {
            XCTAssertEqual(ask(text), .list(.filter("all")), text)
        }
    }

    /// Marks of the filter language that don't parse are a filter with a mistake in it, for the reply to say so.
    func testAFilterWithAMistakeInItIsStillAFilter() {
        for filter in ["p1 & ", "#Home Reno", "(today | overdue", "today & sometime"] {
            XCTAssertEqual(ask(filter), .list(.filter(filter.trimmingCharacters(in: .whitespaces))), filter)
        }
    }

    func testMore() {
        for text in ["more", "More?", "show more", "the rest", "next page", "more please"] {
            XCTAssertEqual(ask(text), .more, text)
        }
    }

    func testFind() {
        for text in ["find dentist", "Find: dentist", "search dentist", "search for the dentist", "look for “dentist”",
                     "find tasks about the dentist", "list dentist"] {
            XCTAssertEqual(ask(text), .find("dentist"), text)
        }
        XCTAssertEqual(ask("find buy oat milk"), .find("buy oat milk"))
        XCTAssertEqual(ask("\"dentist\""), .find("dentist"), "words in quotes are looked for")
        XCTAssertEqual(ask("“today”"), .list(.today), "and a request in quotes is the request")
        XCTAssertEqual(ask("Is \"Buy oat milk\" done yet?"), .find("Buy oat milk"), "a sentence about a title")
        XCTAssertEqual(ask("find the"), .find("the"), "never emptied by the words it leaves out")
        XCTAssertEqual(ask("find"), .incomplete(.find))
    }

    // MARK: Changes

    func testAdd() {
        let plain = ClaudeAskRequest.add(text: "Buy milk tomorrow 5pm #Home", description: nil)
        for text in ["add Buy milk tomorrow 5pm #Home", "Add: Buy milk tomorrow 5pm #Home",
                     "add a task: Buy milk tomorrow 5pm #Home", "please add Buy milk tomorrow 5pm #Home",
                     "add “Buy milk tomorrow 5pm #Home”", "new task: Buy milk tomorrow 5pm #Home",
                     "create a task called Buy milk tomorrow 5pm #Home", "Add a new task to Buy milk tomorrow 5pm #Home",
                     "add to my list: Buy milk tomorrow 5pm #Home", "Add a task to HITList: Buy milk tomorrow 5pm #Home",
                     "add an item to my to-do list: Buy milk tomorrow 5pm #Home", "add Buy milk due tomorrow 5pm #Home",
                     "add Buy milk, due tomorrow 5pm #Home"] {
            XCTAssertEqual(ask(text), plain, text)
        }
        // Quick add takes a title in quotes as it stands, without them.
        for text in ["Add task \"Buy milk\" due tomorrow", "create a task: \"Buy milk\" tomorrow", "add \"Buy milk\" tomorrow"] {
            XCTAssertEqual(ask(text), .add(text: "\"Buy milk\" tomorrow", description: nil), text)
        }
        XCTAssertEqual(ask("add \"Buy milk\" to my list"), .add(text: "Buy milk", description: nil))
        XCTAssertEqual(ask("add Report due by Fri 5pm"), .add(text: "Report Fri 5pm", description: nil))
        XCTAssertEqual(ask("add Essay due 3/14"), .add(text: "Essay 3/14", description: nil))
        for text in ["Pay the bill that is due", "Check what is due in full", "See if the parcel due may be late", "Pay the 40 due 1200 people",
                     "Read what is due this week"] {
            XCTAssertEqual(ask("add " + text), .add(text: text, description: nil), "no date after it: the title's own word")
        }
        XCTAssertEqual(ask("add Task force agenda"), .add(text: "Task force agenda", description: nil),
                       "a title may start with the word")
        XCTAssertEqual(ask("add Add a lamp to the hall"), .add(text: "Add a lamp to the hall", description: nil))
        XCTAssertEqual(ask("Remind me to call mom at 5"), .add(text: "Remind me to call mom at 5", description: nil),
                       "quick add reads the whole of it")
        XCTAssertEqual(ask("add"), .incomplete(.add))
        XCTAssertEqual(ask("add a task"), .incomplete(.add))
    }

    /// The first line is the card's title line and the rest its description, as on the card; a list of several is not
    /// one task with a strange description.
    func testAddOnSeveralLines() {
        XCTAssertEqual(ask("add Buy milk tomorrow\n2 cartons\noat"),
                       .add(text: "Buy milk tomorrow", description: "2 cartons\noat"))
        XCTAssertEqual(ask("add:\nBuy milk"), .add(text: "Buy milk", description: nil))
        XCTAssertEqual(ask("add\n- Buy milk\n- Buy eggs"), .severalAtOnce(.add))
        XCTAssertEqual(ask("add 1. Buy milk\n2. Buy eggs"), .severalAtOnce(.add))
    }

    func testDone() {
        for text in ["done Buy milk", "Done: Buy milk", "complete Buy milk", "finish Buy milk", "check off Buy milk",
                     "tick off Buy milk", "mark Buy milk as done", "mark Buy milk done", "mark Buy milk as complete",
                     "Mark as done Buy milk", "done \"Buy milk\"", "done ‘Buy milk’", "please complete Buy milk"] {
            XCTAssertEqual(ask(text), .done(target("Buy milk")), text)
        }
        for text in ["done", "complete", "mark as done"] { XCTAssertEqual(ask(text), .incomplete(.done), text) }
        XCTAssertEqual(ask("done Go to bank"), .done(target("Go to bank")))
        for text in ["done 1, 2 and 3", "done 1 and 2", "mark 1, 2 as done", "complete #1 & #2"] {
            XCTAssertEqual(ask(text), .severalAtOnce(.done), text)
        }
        XCTAssertEqual(ask("show 1, 2"), .severalAtOnce(.show))
    }

    func testShow() {
        for text in ["show Buy milk", "Show: Buy milk", "show me Buy milk", "open Buy milk", "details of Buy milk",
                     "tell me about Buy milk"] {
            XCTAssertEqual(ask(text), .show(target("Buy milk")), text)
        }
        XCTAssertEqual(ask("show"), .incomplete(.show))
    }

    func testMoveSplitsAtItsTo() {
        XCTAssertEqual(ask("move Buy milk to friday 5pm"),
                       .move([ClaudeAskChange(target: target("Buy milk"), value: "friday 5pm")]))
        XCTAssertEqual(ask("Reschedule Buy milk to no date"),
                       .move([ClaudeAskChange(target: target("Buy milk"), value: "no date")]))
        // A title may hold a "to" of its own: every reading, the longest title first.
        XCTAssertEqual(ask("move Drive to Boston to friday"),
                       .move([ClaudeAskChange(target: target("Drive to Boston"), value: "friday"),
                              ClaudeAskChange(target: target("Drive"), value: "Boston to friday")]))
        for text in ["move", "move Buy milk", "move Buy milk to", "move to friday"] {
            XCTAssertEqual(ask(text), .incomplete(.move), text)
        }
    }

    func testRenameSplitsAtItsTo() {
        XCTAssertEqual(ask("rename Buy milk to Buy oat milk"),
                       .rename([ClaudeAskChange(target: target("Buy milk"), value: "Buy oat milk")]))
        XCTAssertEqual(ask("rename \"Buy milk\" to \"Buy oat milk\""),
                       .rename([ClaudeAskChange(target: target("Buy milk"), value: "Buy oat milk")]))
        XCTAssertEqual(ask("rename Buy milk"), .incomplete(.rename))
    }

    func testDeletingAndUndoingAreRefused() {
        for text in ["delete Buy milk", "Remove Buy milk", "undo", "reopen Buy milk", "uncomplete Buy milk", "trash 2"] {
            XCTAssertEqual(ask(text), .refused, text)
        }
    }

    // MARK: Titles and numbers

    func testANumberIsTheLastListsNumber() {
        for text in ["2", "2.", "#2", "number 2", "No. 2", "task 2", "item 2"] {
            XCTAssertEqual(ClaudeAskTarget(text).number, 2, text)
        }
        XCTAssertTrue(ClaudeAskTarget("2").isOnlyANumber)
        XCTAssertFalse(ClaudeAskTarget("task 2").isOnlyANumber, "a title may be “Task 2”")
        for text in ["Buy 2 eggs", "2 eggs", "1984", "0", "Apollo 13", "2nd"] {
            XCTAssertNil(ClaudeAskTarget(text).number, text)
        }
    }

    func testATitleIsReadWithAndWithoutTheWordsAroundIt() {
        XCTAssertEqual(ClaudeAskTarget("the dentist task").titles, ["the dentist task", "dentist"])
        XCTAssertEqual(ClaudeAskTarget("task: “Buy milk”").titles, ["task: “Buy milk”", "Buy milk"])
        XCTAssertEqual(ClaudeAskTarget("Buy milk").titles, ["Buy milk"])
        XCTAssertEqual(ClaudeAskTarget("‘Buy milk’").titles, ["Buy milk"])
    }

    // MARK: Anything else

    /// Free words are looked for and change nothing, whatever they say.
    func testFreeWordsAreOnlyLookedFor() {
        for text in ["dentist", "Buy milk", "buy milk tomorrow", "completed Buy milk", "I bought the milk", "Check in",
                     "tom", "good morning"] {
            XCTAssertEqual(ask(text), .words(text), text)
        }
    }

    /// The longest request Duet passes on, and worse, is read in a moment.
    func testALongRequestIsQuick() {
        let start = Date()
        for piece in ["today ", "move this to that ", "p1 and ", "done ", "\"a\" to ", "next 7 days or "] {
            _ = ask(String(repeating: piece, count: 2_000 / piece.count))
            _ = ask("show " + String(repeating: piece, count: 2_000 / piece.count))
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }

    func testWhatIsLookedForIsCleaned() {
        XCTAssertEqual(ask("\u{200B}today\u{FEFF}"), .list(.today), "characters that draw nothing")
        XCTAssertEqual(ask("done\u{00A0}Buy milk"), .done(target("Buy milk")))
        XCTAssertEqual(ask("HITList: today"), .list(.today))
        XCTAssertEqual(ask("Ask HITList: today"), .list(.today))
    }

    // MARK: Matching titles

    func testATitleMatchesWhateverItsCaseAccentsAndMarks() {
        let titles = ["Buy milk", "Café réservation", "Don’t forget: water!", "Read (link)", "C++", "C#"]
        XCTAssertEqual(ClaudeAskMatch.of(["buy  MILK"], among: titles), .one(0))
        XCTAssertEqual(ClaudeAskMatch.of(["cafe reservation"], among: titles), .one(1))
        XCTAssertEqual(ClaudeAskMatch.of(["Don't forget: water!"], among: titles), .one(2))
        XCTAssertEqual(ClaudeAskMatch.of(["dont forget water"], among: titles), .one(2))
        XCTAssertEqual(ClaudeAskMatch.of(["read (link)"], among: titles), .one(3))
        XCTAssertEqual(ClaudeAskMatch.of(["c#"], among: titles), .one(5), "exactly it, before the marks are left out")
        XCTAssertEqual(ClaudeAskMatch.of(["the dentist task", "buy milk"], among: titles), .one(0), "the second reading")
    }

    func testOneTitleOnSeveralTasksIsNeverGuessed() {
        XCTAssertEqual(ClaudeAskMatch.of(["Buy milk"], among: ["Buy milk", "Call Sam", "buy milk"]), .several([0, 2]))
    }

    func testALikeTitleIsOfferedAndNeverTaken() {
        let titles = ["Call the dentist", "Buy milk", "Dentist appointment", "Milk the cow", "Read"]
        XCTAssertEqual(ClaudeAskMatch.of(["dentist"], among: titles), .near([0, 2]))
        XCTAssertEqual(ClaudeAskMatch.of(["buy milk and eggs"], among: titles), .near([1]), "the title inside the words")
        XCTAssertEqual(ClaudeAskMatch.of(["plumber"], among: titles), .none)
        XCTAssertEqual(ClaudeAskMatch.of(["the"], among: titles), .none, "a word like “the” is no likeness")
        XCTAssertEqual(ClaudeAskMatch.of(["x"], among: []), .none)
        let many = (1...9).map { "Dentist visit \($0)" }
        XCTAssertEqual(ClaudeAskMatch.of(["dentist"], among: many), .near([0, 1, 2, 3, 4]), "a few, not all")
    }
}
