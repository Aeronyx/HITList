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

    /// The list a request is, however it was asked for.
    private func list(_ text: String) -> ClaudeAskList? {
        guard case .list(let list, _) = ask(text) else { return nil }
        return list
    }

    private func added(_ text: String) -> String? {
        guard case .add(let text, nil) = ask(text) else { return nil }
        return text
    }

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
            for text in texts { XCTAssertEqual(self.list(text), list, text) }
        }
    }

    func testAnyFilterTheConnectorTakesIsAList() {
        for filter in ["p1 & #Work", "#Work", "@errand", "7 days", "tomorrow", "no date", "this week", "completed",
                       "(today | overdue) & p1", "#\"Home Reno\" & p2", "search: dentist", "today, p1", "done & #Work"] {
            XCTAssertEqual(ask(filter), .list(.filter(filter)), filter)
        }
        for (text, filter) in [
            ("show p1 & #Work", "p1 & #Work"), ("what's due this week?", "this week"), ("what do I have due tomorrow", "tomorrow"),
            ("what's due jan 3", "jan 3"), ("tasks in #Work", "#Work"), ("show my p1 tasks", "p1"), ("p1 tasks due today", "p1 & today"),
            ("p1 tasks in #Work this week", "p1 & #Work & this week"), ("Give me my tasks for today and tomorrow", "today | tomorrow"),
            ("show overdue and p1 tasks", "overdue | p1"), ("p1?", "p1"), ("tasks in #Work?", "#Work"),
            ("tasks due before friday", "due before: friday"), ("what's due after tomorrow?", "due after: tomorrow"),
            ("find tasks without a date", "no date"), ("undated tasks", "no date"), ("show repeating tasks", "recurring"),
            ("finished tasks in #Work", "completed & #Work"),
            ("show tasks from friday to sunday", "friday..sunday"), ("what's due monday through friday?", "monday..friday"),
            ("p1 tasks between today and jan 3", "p1 & today..jan 3"), ("tasks not in #Work", "!(#Work)"),
            ("p1 tasks except #Work", "p1 & !(#Work)"), ("find tasks not due today", "!(today)"), ("tasks without @errand", "!(@errand)"),
        ] {
            XCTAssertEqual(list(text), .filter(filter), text)
        }
        XCTAssertEqual(list("Hi! What do I need to do today?"), .today)
        for text in ["what about today and", "tasks for tom", "tasks for today or milk"] {
            XCTAssertEqual(ask(text), .words(text), "\(text): no guess at half a sentence")
        }
        for text in ["all", "all tasks", "everything", "list all my tasks", "open tasks", "show all open tasks"] {
            XCTAssertEqual(list(text), .filter("all"), text)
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
        for text in ["Is \"Buy oat milk\" done yet?", "is Buy oat milk done?", "Is Buy oat milk finished already"] {
            XCTAssertEqual(ask(text), .find("Buy oat milk"), "\(text): a sentence about a title")
        }
        XCTAssertEqual(ClaudeAskRequest.lookedFor(in: "do I have anything about the passport?"), "passport")
        for text in ["find passport?", "find tasks containing passport", "search for tasks with the word passport", "find “passport”?",
                     "find anything about passport"] {
            XCTAssertEqual(ask(text), .find("passport"), text)
        }
        XCTAssertEqual(ask("find Pay invoice (number)"), .find("Pay invoice"), "a mask is in no title")
        XCTAssertEqual(ask("find the"), .find("the"), "never emptied by the words it leaves out")
        XCTAssertEqual(ask("find"), .incomplete(.find))
    }

    /// What "list" finds, "find", "search" and "show" find too; and the words are kept, to be looked for when the list is
    /// empty: a title may say "overdue".
    func testFindAndShowReadAListAsListDoes() {
        for (words, list) in [("overdue tasks", ClaudeAskList.overdue), ("overdue", .overdue), ("tasks due tomorrow", .filter("tomorrow")),
                              ("p1 tasks", .filter("p1")), ("tasks in #Flat", .filter("#Flat")), ("today's tasks", .today), ("my inbox", .inbox),
                              ("tasks due today?", .today), ("@errand tasks", .filter("@errand"))] {
            for verb in ["find", "search for", "show", "show me", "list"] {
                let request = ask("\(verb) \(words)")
                XCTAssertEqual(request, .list(list, orWords: ClaudeAskRequest.lookedFor(in: words)), "\(verb) \(words)")
            }
        }
        XCTAssertEqual(ask("find \"overdue\""), .find("overdue"), "in quotes they are only words")
        XCTAssertEqual(ask("show tasks about passport"), .show(target("tasks about passport")), "no list: the app looks for the words")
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
        // Quick add takes a title in quotes as it stands, without them, and wants the straight ones.
        for text in ["Add task \"Buy milk\" due tomorrow", "create a task: \"Buy milk\" tomorrow", "add \"Buy milk\" tomorrow",
                     "add “Buy milk” tomorrow", "add ‘Buy milk’ by tomorrow", "add «Buy milk» tomorrow", "add \"Buy milk\" to my list tomorrow"] {
            XCTAssertEqual(added(text), "\"Buy milk\" tomorrow", text)
        }
        for text in ["Pay the bill that is due", "Check what is due in full", "See if the parcel due may be late", "Pay the 40 due 1200 people",
                     "Read what is due this week", "Get tickets for tomorrow's show", "Drop by tomorrow", "Stop by at 5pm", "Reply to #1042",
                     "Ask what is on my list", "Send the invoice to Sam", "Read “Emma” tomorrow", "Search for monday lunch spots",
                     "Teach Sam to say please", "The report is due tomorrow", "Ask what's due friday", "Task force agenda", "task force agenda",
                     "Plan for 2027", "Meet by the river friday"] {
            XCTAssertEqual(added("add " + text), text, "the title's own words")
        }
        XCTAssertEqual(ask("add Task force agenda"), .add(text: "Task force agenda", description: nil),
                       "a title may start with the word")
        XCTAssertEqual(ask("add Add a lamp to the hall"), .add(text: "Add a lamp to the hall", description: nil))
        XCTAssertEqual(ask("Remind me to call mom at 5"), .add(text: "Remind me to call mom at 5", description: nil),
                       "quick add reads the whole of it")
        XCTAssertEqual(ask("add"), .incomplete(.add))
        XCTAssertEqual(ask("add a task"), .incomplete(.add))
    }

    /// The words that say where a task goes, or that a date follows, are the request's and not the title's.
    func testTheWordsAroundATitleAreNotAdded() {
        for (text, typed) in [
            ("add Buy milk to my list", "Buy milk"), ("add Buy milk to my to-do list", "Buy milk"), ("add Buy milk to the list.", "Buy milk"),
            ("Can you add Buy milk to HITList", "Buy milk"), ("add Buy milk to my list tomorrow 5pm", "Buy milk tomorrow 5pm"),
            ("add Buy milk tomorrow to my list", "Buy milk tomorrow"), ("add “Buy milk” to my list", "\"Buy milk\""),
            ("add Buy milk to #Home", "Buy milk #Home"), ("add Buy milk in the #Home group", "Buy milk #Home"),
            ("add Buy milk to #\"Home Reno\" tomorrow", "Buy milk #\"Home Reno\" tomorrow"), ("add Buy milk #Home, tomorrow", "Buy milk #Home tomorrow"),
            ("add Buy milk in the #Home group tomorrow", "Buy milk #Home tomorrow"), ("add Fix the #Home project plan", "Fix the #Home project plan"),
            ("add Buy milk with the label @errand", "Buy milk @errand"), ("add Buy milk due tomorrow", "Buy milk tomorrow"),
            ("add Report due by Fri 5pm", "Report Fri 5pm"), ("add Essay due 3/14", "Essay 3/14"),
            ("add Finish the report by friday", "Finish the report friday"), ("add Lunch for tomorrow 1pm p2", "Lunch tomorrow 1pm p2"),
            ("add Buy milk to my list by friday", "Buy milk friday"), ("add \"Talk to Sam\" to my list by friday", "\"Talk to Sam\" friday"),
            ("add for tomorrow Buy milk", "tomorrow Buy milk"), ("add task Buy milk", "Buy milk"), ("add a new task Buy milk friday", "Buy milk friday"),
            ("add Pick up Leo by 5pm for dinner", "Pick up Leo 5pm for dinner"), ("add Buy milk, please", "Buy milk"), ("add Buy milk please.", "Buy milk"),
        ] {
            XCTAssertEqual(added(text), typed, text)
        }
        XCTAssertEqual(added("add Add Sam to the guest list"), "Add Sam to the guest list", "another list")
        XCTAssertEqual(added("add Reply to my list of questions"), "Reply to my list of questions", "words come after it")
    }

    /// "Can you …?" is the request it holds, for every verb, and the question mark is the question's.
    func testAPoliteQuestionIsTheRequestItHolds() {
        for (polite, plain) in [
            ("Can you remind me to call Sam tomorrow at 5pm?", "remind me to call Sam tomorrow at 5pm"), ("Could you add Buy milk tomorrow?", "add Buy milk tomorrow"),
            ("Can you add Buy milk to my list?", "add Buy milk"), ("Can you please add Buy milk, please?", "add Buy milk"),
            ("Can you rename \"Buy milk\" to \"Buy oat milk\"?", "rename \"Buy milk\" to \"Buy oat milk\""), ("Would you move Buy milk to friday ?", "move Buy milk to friday"),
            ("Will you mark Buy milk as done?", "done Buy milk"), ("Could you show me Buy milk?", "show Buy milk"), ("Can I see today's tasks?", "today"),
            ("Hey, can you find passport?!", "find passport"), ("“Can you add Buy milk tomorrow?”", "add Buy milk tomorrow"), ("Can you do anything about it?", "do anything about it"),
        ] {
            switch (ask(polite), ask(plain)) {
            case (.words, .words): break
            case let (asked, meant): XCTAssertEqual(asked, meant, polite)
            }
        }
        XCTAssertEqual(ask("Can you add Buy milk?\nnote: oat?"), .add(text: "Buy milk", description: "oat"))
        // What is said around the mark to be polite is no part of the title or the date.
        for polite in ["Can you add Buy milk tomorrow? Thanks!", "Can you add Buy milk tomorrow, please? Thank you so much.", "Could you add Buy milk tomorrow? please"] {
            XCTAssertEqual(ask(polite), .add(text: "Buy milk tomorrow", description: nil), polite)
        }
        XCTAssertEqual(ask("Can you move Buy milk to friday, please? Thanks"), ask("move Buy milk to friday"))
        XCTAssertEqual(ask("Can you mark Buy milk done, please?"), ask("done Buy milk"))
        for title in ["Say thanks", "Teach Sam to say please", "Ask Sam: are you in? Thanks a bunch"] {
            XCTAssertEqual(ask("Can you add \(title)"), .add(text: title, description: nil), "with no mark at its end, it is the title's")
        }
        XCTAssertEqual(added("add What's for dinner?"), "What's for dinner?", "asked for as it is, the mark is the title's")
        XCTAssertEqual(ask("Can you add \"What's for dinner?\"?"), .add(text: "What's for dinner?", description: nil), "and in quotes")
        XCTAssertEqual(ask("move Buy milk to friday?"), ask("move Buy milk to friday"), "no date ends in one")
        XCTAssertEqual(ask("move Buy milk to 5 p.m."), .move([ClaudeAskChange(target: target("Buy milk"), value: "5 p.m.")]))
        // Whether one may is a question, and changes nothing.
        for text in ["Can I move Buy milk to friday?", "Could we rename Buy milk to Buy oat milk?", "May I add Buy milk?", "Can I mark Buy milk as done?", "Can we do Buy milk?"] {
            guard case .words = ask(text) else { XCTFail("\(text) → \(ask(text))"); continue }
        }
        for text in ["Can I see today's tasks?", "Can we have today's tasks?", "Could I see today?"] { XCTAssertEqual(ask(text), ask("today"), text) }
        for text in ["Can you remind me, did I call Sam?", "remind me did I call Sam", "Could you remind me what's due today?"] {
            if case .add = ask(text) { XCTFail("\(text) was read as a task") }
        }
        for text in ["remind me do the laundry", "remind me have a look at the gutters", "remind me can tomatoes"] {
            guard case .add = ask(text) else { XCTFail("\(text) → \(ask(text))"); continue }
        }
        // However many marks.
        let marks = String(repeating: "? ", count: 20_000)
        for text in ["Can you add Buy \(marks)milk", "Can you add Buy milk\(marks)", "Can you \(marks)", "Can you add Buy milk \(marks)thanks \(marks)"] {
            let start = SyncInvariantsTests.cpuSeconds()
            _ = ClaudeAskReader.addressed(text)
            XCTAssertLessThan(SyncInvariantsTests.cpuSeconds() - start, 2, String(text.prefix(24)))
        }
    }

    /// "Remind me" opens a task and a question, and a question is never added.
    func testAQuestionIsNeverAdded() {
        for text in ["remind me what's due today", "Remind me what I have to do today", "remind me what I have today?", "Remind me of my tasks for today",
                     "can you remind me which tasks are due today"] {
            XCTAssertEqual(list(text), .today, text)
        }
        XCTAssertEqual(ask("remind me what's on my list"), .help)
        for text in ["remind me when the dentist is", "remind me if I paid the rent", "remind me, did I call Sam?", "remind me who has the keys"] {
            if case .add = ask(text) { XCTFail("\(text) was read as a task") }
        }
        for text in ["remind me", "remind me to", "remind me tomorrow", "Remind me at 5pm"] { XCTAssertEqual(ask(text), .incomplete(.add), "\(text): of what?") }
        for text in ["remind me to ask what's for dinner", "remind me to call Sam?", "Remind me about the dentist tomorrow"] {
            XCTAssertNotNil(added(text), text)
        }
    }

    /// One request to a call. A second line is a description only when it says that it is one; anything else on it would be
    /// lost in a title or a description nobody asked for, so it is asked for by itself.
    func testSeveralLinesAreOneAtATimeButForADescription() {
        for (text, verb) in [("add Buy milk\nBuy eggs", ClaudeAskVerb.add), ("add\nBuy milk\nBuy eggs", .add), ("add Buy milk\nadd Buy eggs", .add),
                             ("add\n- Buy milk\n- Buy eggs", .add), ("add:\nBuy milk", .add), ("add Buy milk\nnote: oat\nadd Buy eggs", .add),
                             ("add Buy milk\nnote: oat\nBuy eggs", .add), ("done Buy milk\ndone Buy eggs", .done),
                             ("rename Buy milk to Buy oat milk\nrename Call Sam to Call Samuel", .rename), ("move 1 to friday\nnote: early", .move),
                             ("show 1\nshow 2", .show)] {
            XCTAssertEqual(ask(text), .severalAtOnce(verb), text)
        }
        XCTAssertEqual(ask("today\noverdue"), .severalAtOnce(nil))
        for text in ["add Buy milk tomorrow\nnote: 2 cartons", "add Buy milk tomorrow\n\nDescription: 2 cartons", "add Buy milk tomorrow\nNotes:\n2 cartons"] {
            XCTAssertEqual(ask(text), .add(text: "Buy milk tomorrow", description: "2 cartons"), text)
        }
        XCTAssertEqual(ask("add Pack\ndescription:\n- passport\n- tickets"), .add(text: "Pack", description: "- passport\n- tickets"))
        XCTAssertEqual(ask("add Buy milk\nnote:"), .add(text: "Buy milk", description: nil))
        XCTAssertEqual(ask("Hi!\n\nadd Buy milk\n"), .add(text: "Buy milk", description: nil), "a greeting is no request")
    }

    func testDone() {
        for text in ["done Buy milk", "Done: Buy milk", "complete Buy milk", "finish Buy milk", "check off Buy milk",
                     "tick off Buy milk", "mark Buy milk as done", "mark Buy milk done", "mark Buy milk as complete",
                     "Mark as done Buy milk", "done \"Buy milk\"", "done ‘Buy milk’", "please complete Buy milk"] {
            XCTAssertEqual(ask(text), .done(target("Buy milk")), text)
        }
        XCTAssertEqual(ask("Mark Buy milk as done."), .done(target("Buy milk")))
        for text in ["done", "complete", "mark as done"] { XCTAssertEqual(ask(text), .incomplete(.done), text) }
        XCTAssertEqual(ask("done Go to bank"), .done(target("Go to bank")))
        for text in ["done 1, 2 and 3", "done 1 and 2", "mark 1, 2 as done", "complete #1 & #2"] {
            XCTAssertEqual(ask(text), .severalAtOnce(.done), text)
        }
        XCTAssertEqual(ask("show 1, 2"), .severalAtOnce(.show))
        XCTAssertEqual(ask("done \"Buy milk\" and \"Buy eggs\""), .severalAtOnce(.done))
        XCTAssertEqual(ask("add “Buy milk”, “Buy eggs” and “Buy bread”"), .severalAtOnce(.add))
    }

    func testShow() {
        for text in ["show Buy milk", "Show: Buy milk", "show me Buy milk", "open Buy milk", "details of Buy milk",
                     "tell me about Buy milk"] {
            XCTAssertEqual(ask(text), .show(target("Buy milk")), text)
        }
        XCTAssertEqual(ask("show"), .incomplete(.show))
        for text in ["show #1", "show 1", "#1", "1"] {
            guard case .show(let target) = ask(text) else { XCTFail(text); continue }
            XCTAssertTrue(target.isOnlyANumber && target.number == 1, "\(text): the first of the list, as for “done”, and no Group")
        }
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
        for text in ["rename Buy milk", "rename Buy milk to \"\"", "rename \"Buy milk\" to “”", "rename Buy milk to '"] {
            XCTAssertEqual(ask(text), .incomplete(.rename), text)
        }
        // Quotes around either say where the one ends and the other begins; with none, every way is given.
        let salem = [ClaudeAskChange(target: target("Drive to Boston"), value: "Drive to Salem")]
        for text in ["rename \"Drive to Boston\" to \"Drive to Salem\"", "rename “Drive to Boston” to Drive to Salem", "rename Drive to Boston to \"Drive to Salem\"",
                     "rename ‘Drive to Boston’ to “Drive to Salem”."] {
            XCTAssertEqual(ask(text), .rename(salem), text)
        }
        guard case .rename(let ways) = ask("rename Drive to Boston to Drive to Salem") else { return XCTFail("no rename") }
        XCTAssertEqual(ways.map(\.target.title), ["Drive to Boston to Drive", "Drive to Boston", "Drive"])
    }

    func testDeletingAndUndoingAreRefused() {
        for text in ["delete Buy milk", "Remove Buy milk", "undo", "reopen Buy milk", "uncomplete Buy milk", "trash 2", "mark Buy milk as not done",
                     "Mark Buy milk not complete.", "mark 2 as undone"] {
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

    /// In quotes it is a title, whatever it says; and the words around a title in quotes are not the title's.
    func testQuotesSayThatItIsATitle() {
        for text in ["\"5\"", "“5”", "'5'", "the task \"5\"", "“5”."] {
            XCTAssertEqual(ClaudeAskTarget(text).title, "5", text)
            XCTAssertNil(ClaudeAskTarget(text).number, text)
        }
        for text in ["task: “Buy milk”", "the task called \"Buy milk\"", "\"Buy milk\" task", "‘Buy milk’", "Buy milk"] {
            XCTAssertEqual(ClaudeAskTarget(text).title, "Buy milk", text)
        }
        // With no quotes to say so, they may be the title's.
        XCTAssertEqual(ClaudeAskTarget("the dentist task").title, "the dentist task")
        XCTAssertEqual(ClaudeAskTarget("my taxes").title, "my taxes")
        XCTAssertEqual(ClaudeAskTarget("Read “Emma”").title, "Read “Emma”")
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
        let start = SyncInvariantsTests.cpuSeconds()
        for piece in ["today ", "move this to that ", "p1 and ", "done ", "\"a\" to ", "next 7 days or "] {
            _ = ask(String(repeating: piece, count: 2_000 / piece.count))
            _ = ask("show " + String(repeating: piece, count: 2_000 / piece.count))
        }
        XCTAssertLessThan(SyncInvariantsTests.cpuSeconds() - start, 20)
    }

    func testWhatIsLookedForIsCleaned() {
        XCTAssertEqual(ask("\u{200B}today\u{FEFF}"), .list(.today), "characters that draw nothing")
        XCTAssertEqual(ask("done\u{00A0}Buy milk"), .done(target("Buy milk")))
        XCTAssertEqual(ask("HITList: today"), .list(.today))
        XCTAssertEqual(ask("Ask HITList: today"), .list(.today))
    }
}
