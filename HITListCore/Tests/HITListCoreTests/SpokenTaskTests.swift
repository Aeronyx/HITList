import XCTest
@testable import HITListCore

/// What a capture said to the Stream ring (or a phrase Siri heard) becomes before the quick-add parser reads it
/// (brief 176).
final class SpokenTaskTests: XCTestCase {
    func testASentenceBecomesTheCardsWords() {
        XCTAssertEqual(SpokenTask.text(from: "Call the dentist tomorrow at 9am p2."), "Call the dentist tomorrow at 9am p2")
        XCTAssertEqual(SpokenTask.text(from: "  buy milk!  "), "Buy milk")
        XCTAssertEqual(SpokenTask.text(from: "Ask Sam about the trip?"), "Ask Sam about the trip?", "a question keeps its mark")
        XCTAssertEqual(SpokenTask.text(from: "Wait..."), "Wait..", "one trailing mark only")
        XCTAssertEqual(SpokenTask.text(from: "iPhone case for Sam."), "iPhone case for Sam", "a word with capitals of its own")
        XCTAssertEqual(SpokenTask.text(from: "3 eggs"), "3 eggs")
        XCTAssertEqual(SpokenTask.text(from: "élan vital"), "Élan vital")
    }

    func testOneLeadingWordForTheListIsDropped() {
        let cases = [
            "Task: call mom": "Call mom",
            "task, call mom": "Call mom",
            "Task - call mom": "Call mom",
            "Task – call mom": "Call mom",
            "To do: buy milk": "Buy milk",
            "To-do: buy milk": "Buy milk",
            "Todo, buy milk": "Buy milk",
            "New task: water the plants friday": "Water the plants friday",
            "Add: bread #Errands": "Bread #Errands",
            "HITList: book flights p1": "Book flights p1",
            "Hit list, book flights": "Book flights",
            "Hitlist - book flights": "Book flights",
            "Task : spaced out": "Spaced out",
        ]
        for (capture, expected) in cases {
            XCTAssertEqual(SpokenTask.text(from: capture), expected, capture)
        }
    }

    func testWordsThatOnlyLookLikeALeadStay() {
        XCTAssertEqual(SpokenTask.text(from: "Add milk to the list"), "Add milk to the list", "no mark after it")
        XCTAssertEqual(SpokenTask.text(from: "Add-on for the car"), "Add-on for the car", "a hyphen inside a word")
        XCTAssertEqual(SpokenTask.text(from: "Tasks: sort them"), "Tasks: sort them")
        XCTAssertEqual(SpokenTask.text(from: "Address: 1 Main St"), "Address: 1 Main St")
        XCTAssertEqual(SpokenTask.text(from: "Task call mom"), "Task call mom", "without the rule, a mark is needed")
        XCTAssertEqual(SpokenTask.text(from: "Task: to do: twice"), "To do: twice", "one lead only")
    }

    // MARK: Brief 189: Siri's answer to "What's the task?" (round 1 of its review)

    /// Siri knows HITList as "Tars" too, and a person used to the ring answers "What's the task?" with its habit: "Tars,
    /// call the dentist tomorrow at four". The word is dropped only when a mark follows it.
    func testSiriAnswersDropTheRingWordBeforeAMark() {
        let cases = [
            "Tars, call the dentist tomorrow at four": "Call the dentist tomorrow at four",
            "TARS: buy milk": "Buy milk",
            "Tars; buy milk": "Buy milk",
            "Tars,buy milk": "Buy milk",
            "Tars. Pick up the kids at one thirty.": "Pick up the kids at one thirty",
            "Tars! buy milk": "Buy milk",
            "Tars - buy milk": "Tars - buy milk", // a space before the dash: 0.9.21's reading
            "Tars- buy milk": "Buy milk",
            "Tars– buy milk": "Buy milk",
            "Tars— buy milk": "Buy milk",
            "Tars—": "Tars—", // nothing after the mark: 0.9.21's reading
            "T.A.R.S. buy milk": "Buy milk", // "t.a.r.s" with its own last dot as the mark
            "T.A.R.S, buy milk": "Buy milk",
            "Tarz, buy milk": "Buy milk",
            "Tar’s, buy milk": "Buy milk",
            "Tar's: buy milk": "Buy milk",
            "Hey Tars, buy milk": "Buy milk",
            "Hi Tars, call mom": "Call mom",
            "OK, Tars, call mom": "Call mom",
            "Okay, Tars, buy milk": "Buy milk",
            "Hey! Tars, buy milk": "Buy milk",
            "Tars, Task: buy milk": "Task: buy milk",
            "  Tars, buy milk": "Buy milk",
        ]
        for (answer, expected) in cases {
            XCTAssertEqual(SpokenTask.text(fromSiri: answer), expected, answer)
        }
    }

    /// One lead only, as `text(from:)` pins it: after the ring word nothing more is dropped.
    func testSiriAnswersDropOneLeadOnly() {
        XCTAssertEqual(SpokenTask.text(fromSiri: "Tars, to do: buy milk"), "To do: buy milk")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Tars, add: call mom"), "Add: call mom")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Tars, tars: twice"), "Tars: twice")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Tars, new task: book flights p1"), "New task: book flights p1")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Tars, Task: buy milk"), "Task: buy milk")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Task, to do: buy milk"), "To do: buy milk", "0.9.21's one lead")
    }

    /// The same road serves typed Shortcuts, Spotlight and the Action button, and real titles start with these words
    /// (the review's corpus: about a hundred lost their first word to "no mark needed"). With no "Tars" and mark the
    /// answer reads exactly as 0.9.21 read it (`text(from:)`). A leading "Task" is 0.9.21's own lead word, marked or not:
    /// Siri no longer knows the app by it (George, 2026-12-02).
    func testSiriAnswersWithNoMarkReadAs0921() {
        let kept = [
            "Task force agenda", "Task list review", "Task 2 due Friday", "Task Rabbit cleaner booking",
            "Task lamp for the desk", "Task-switching article to read", "Task switching article to read",
            "Task-buy milk", "Task–force notes", "Task !30m stretch", "Tars !30m stretch", "Task #2 review",
            "Tars costume for Halloween", "TARS model kit order", "Tars and Case Lego set", "Tars 2 the sequel",
            "Tars2 build log", "Task3: notes", "Tars-buy milk", "Tars ,", "T.A.R.S buy milk",
            "Tars call the dentist tomorrow at four", "Task buy milk", "Tars tomorrow call mom", "Hey Tars buy milk",
            "Hi Task force members email", "OK Task list review", "Hey! Tars buy milk", "Hi five", "Okay the budget",
            "Tasks for the week", "Taskbar fix on the Mac", "Task's notes", "Tarsier documentary", "Stars on the ceiling",
            "Call Tars back", "Hitars, buy milk", "OKTars, buy milk", "Heytars: buy milk",
            "Task: buy milk", "Task, call mom at 5", "task. call mom.", "Task; email Sam", "Okay Task, buy milk",
            "Task. Force agenda", "Task! water the plants", "Task, to do: buy milk", "Hey Task, buy milk",
            // Jarvis is not one of Siri's names for HITList: never dropped, marked or not.
            "Jarvis birthday present", "Jarvis to the vet Friday at 3", "Jarvis walk at 6pm", "Jarvis Street parking permit",
            "Jarvis, water the plants friday", "Hey, Jarvis, water the plants", "Jarvis. Birthday present", "Jarvis",
        ]
        for answer in kept {
            XCTAssertEqual(SpokenTask.text(fromSiri: answer), SpokenTask.text(from: answer), answer)
        }
        XCTAssertEqual(SpokenTask.text(fromSiri: "Task force agenda"), "Task force agenda")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Jarvis, water the plants friday"), "Jarvis, water the plants friday")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Task: buy milk"), "Buy milk", "0.9.21's own lead, as before")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Task; email Sam"), "Task; email Sam", "as 0.9.21: not its lead mark")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Okay Task, buy milk"), "Okay Task, buy milk")
        XCTAssertEqual(SpokenTask.text(fromSiri: "Hit list, book flights"), "Book flights", "0.9.21's own lead, as before")
    }

    /// A ring word alone, with or without its mark, is what 0.9.21 made of it: "Task" and "Tars" are tasks called so,
    /// "Task:" (0.9.21's lead, nothing after) adds nothing.
    func testASiriAnswerOfOnlyTheWordReadsAs0921() {
        let pinned: [String: String?] = [
            "Tars": "Tars", "Tars.": "Tars", "Tars,": "Tars,", "Task": "Task", "Task.": "Task", "Task:": nil,
            "Hey Tars,": "Hey Tars,", "T.A.R.S.": "T.A.R.S", "Tars!": "Tars",
        ]
        for (answer, expected) in pinned {
            XCTAssertEqual(SpokenTask.text(fromSiri: answer), expected, "“\(answer)”")
            XCTAssertEqual(SpokenTask.text(fromSiri: answer), SpokenTask.text(from: answer), "“\(answer)”")
        }
    }

    /// The capital goes on after the parser has taken its words out: "Tars, tomorrow call mom" is "Call mom".
    func testATitleIsCapitalisedAfterTheParser() {
        XCTAssertEqual(SpokenTask.capitalized("call mom"), "Call mom")
        XCTAssertEqual(SpokenTask.capitalized("iPhone case"), "iPhone case", "a word with capitals of its own")
        XCTAssertEqual(SpokenTask.capitalized("eBay listing"), "eBay listing")
        XCTAssertEqual(SpokenTask.capitalized("Call mom"), "Call mom")
        XCTAssertEqual(SpokenTask.capitalized("3 eggs"), "3 eggs")
        XCTAssertEqual(SpokenTask.capitalized(""), "")
        XCTAssertEqual(SpokenTask.capitalized("élan"), "Élan")
        // A capital that is more than one letter would change the word: left as said.
        XCTAssertEqual(SpokenTask.capitalized("ßtraße aufräumen"), "ßtraße aufräumen")
        XCTAssertEqual(SpokenTask.capitalized("ﬁx sink"), "ﬁx sink")
    }

    /// The review's corpus through the whole Siri road (ring word, parser, capital), at both times of day it read them:
    /// each improvement keeps reading, and each title the first rule lost keeps its words.
    func testSiriAnswersThroughTheParserAtBothTimesOfDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MM-dd HH:mm"
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9, minute: 15)))
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 22, minute: 40)))

        // The answer, its title, and its due date at 09:15 and at 22:40 ("-" for none; a day alone has no time).
        let rows: [(String, String, String, String)] = [
            ("Tars, call the dentist tomorrow at four", "Call the dentist", "Thu 12-03 16:00", "Thu 12-03 16:00"),
            ("Task: buy milk", "Buy milk", "-", "-"),
            ("TARS: pay rent Friday", "Pay rent", "Fri 12-04", "Fri 12-04"),
            ("Okay, Tars, buy milk", "Buy milk", "-", "-"),
            ("Tars. Pick up the kids at one thirty.", "Pick up the kids", "Wed 12-02 13:30", "Thu 12-03 13:30"),
            ("Tars, tomorrow call mom", "Call mom", "Thu 12-03", "Thu 12-03"),
            ("TARS, every Monday take out the trash", "Take out the trash", "Mon 12-07", "Mon 12-07"),
            ("Tars, task force agenda", "Task force agenda", "-", "-"),
            ("Task force agenda", "Task force agenda", "-", "-"),
            ("Task list review tomorrow", "Task list review", "Thu 12-03", "Thu 12-03"),
            ("Task 2 due Friday", "Task 2 due", "Fri 12-04", "Fri 12-04"),
            ("Task Rabbit cleaner booking", "Task Rabbit cleaner booking", "-", "-"),
            ("Tars costume for Halloween", "Tars costume for Halloween", "-", "-"),
            ("Jarvis to the vet Friday at 3", "Jarvis to the vet", "Fri 12-04 15:00", "Fri 12-04 15:00"),
            ("Jarvis walk at 6pm", "Jarvis walk", "Wed 12-02 18:00", "Thu 12-03 18:00"),
            ("Jarvis birthday present", "Jarvis birthday present", "-", "-"),
            ("Tars call the dentist tomorrow at four", "Tars call the dentist", "Thu 12-03 16:00", "Thu 12-03 16:00"),
        ]
        for (answer, title, dueMorning, dueNight) in rows {
            for (now, due) in [(morning, dueMorning), (night, dueNight)] {
                let spoken = try XCTUnwrap(SpokenTask.text(fromSiri: answer), answer)
                let parsed = QuickAddParser(now: now, calendar: calendar, knownProjects: ["Home", "Work"], knownLabels: [],
                                            weekStart: 2).parse(spoken)
                XCTAssertEqual(SpokenTask.capitalized(parsed.title), title, answer)
                let read = parsed.dueDate.map { parsed.hasDueTime ? formatter.string(from: $0)
                                                                  : String(formatter.string(from: $0).prefix(9)) } ?? "-"
                XCTAssertEqual(read, due, "\(answer) at \(formatter.string(from: now))")
            }
        }

        // "!30m" is a reminder, not a mark: the word and the reminder stay.
        let stretch = QuickAddParser(now: morning, calendar: calendar, knownProjects: [], knownLabels: [], weekStart: 2)
            .parse(try XCTUnwrap(SpokenTask.text(fromSiri: "Task !30m stretch")))
        XCTAssertEqual(stretch.title, "Task stretch")
        XCTAssertEqual(stretch.reminderDate.map(formatter.string(from:)), "Wed 12-02 09:45")
    }

    func testNothingLeftIsNil() {
        for capture in ["", "   ", ".", "!", "Task:", "Todo - ", "Task: ."] {
            XCTAssertNil(SpokenTask.text(from: capture), "“\(capture)”")
        }
    }

    func testTheStartsWithTaskRule() {
        XCTAssertTrue(SpokenTask.startsWithTask("Task: call mom"))
        XCTAssertTrue(SpokenTask.startsWithTask("task, call mom"))
        XCTAssertTrue(SpokenTask.startsWithTask("Task. Call mom."))
        XCTAssertTrue(SpokenTask.startsWithTask("Task call mom"))
        XCTAssertTrue(SpokenTask.startsWithTask("  TASK — call mom"))
        XCTAssertFalse(SpokenTask.startsWithTask("Tasks for today"))
        XCTAssertFalse(SpokenTask.startsWithTask("Taskbar is broken"))
        XCTAssertFalse(SpokenTask.startsWithTask("Task's done"))
        XCTAssertFalse(SpokenTask.startsWithTask("Remember where I parked"))
        XCTAssertFalse(SpokenTask.startsWithTask("New task: buy milk"), "the switch says “Task”")

        XCTAssertEqual(SpokenTask.text(from: "Task. Call the dentist tomorrow at 9am.", onlyStartingWithTask: true),
                       "Call the dentist tomorrow at 9am")
        XCTAssertEqual(SpokenTask.text(from: "Task call mom", onlyStartingWithTask: true), "Call mom")
        XCTAssertEqual(SpokenTask.text(from: "task: buy milk!", onlyStartingWithTask: true), "Buy milk")
        XCTAssertNil(SpokenTask.text(from: "Remember where I parked", onlyStartingWithTask: true), "left in Stream")
        XCTAssertNil(SpokenTask.text(from: "Task", onlyStartingWithTask: true), "nothing left")
        XCTAssertEqual(SpokenTask.text(from: "Remember where I parked", onlyStartingWithTask: false), "Remember where I parked")
    }
}
