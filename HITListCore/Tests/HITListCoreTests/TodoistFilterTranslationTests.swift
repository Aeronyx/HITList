import XCTest
@testable import HITListCore

/// Brief 187, rule 10: the translation table in `TodoistFilterTranslation`, a test per row. Every translation is parsed
/// by `FilterQuery` (the translator checks it; these tests check what it says).
final class TodoistFilterTranslationTests: XCTestCase {
    let context = TodoistFilterTranslation.Context(
        projects: ["work": ["Work"], "admin": ["Work / Admin", "Home / Admin"], "home": ["Home"], "inbox": [nil],
                   "shopping list": ["Shopping list"]],
        projectTrees: ["work": ["Work", "Work / Admin", "Reports"], "home": ["Home", "Home / Admin"]],
        sectionLabels: ["meetings": "Meetings", "errands": "errands"],
        labels: ["email": "email", "waiting": "Waiting", "errands": "errands"],
        deadlinesWithoutDates: false)

    func translate(_ query: String, _ context: TodoistFilterTranslation.Context? = nil) -> TodoistFilterTranslation.Outcome {
        TodoistFilterTranslation.translate(query, context: context ?? self.context, calendar: Fixed.calendar, now: Fixed.now)
    }

    func assertTranslated(_ query: String, _ expected: String, _ context: TodoistFilterTranslation.Context? = nil,
                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(translate(query, context), .translated(expected), query, file: file, line: line)
        XCTAssertNoThrow(try FilterQuery(expected, calendar: Fixed.calendar, now: Fixed.now), file: file, line: line)
    }

    func assertNotBrought(_ query: String, _ context: TodoistFilterTranslation.Context? = nil, because fragment: String,
                          file: StaticString = #filePath, line: UInt = #line) {
        guard case .notBrought(let reason) = translate(query, context) else {
            return XCTFail("\(query) was translated: \(translate(query, context))", file: file, line: line)
        }
        XCTAssertTrue(reason.contains(fragment), "\(query): \(reason)", file: file, line: line)
    }

    // Row: & | ! ( )
    func testOperators() {
        assertTranslated("(today | overdue) & p1", "( today | overdue ) & p1")
        assertTranslated("!no date & !#Work", "! no date & ! #Work")
    }

    // Row: ,
    func testACommaIsSeveralListsAndIsNotBrought() {
        assertNotBrought("p1 & overdue, p4 & today", because: "several lists")
        assertNotBrought("date: yesterday, today", because: "several lists")
    }

    // Row: priorities
    func testPriorities() {
        assertTranslated("p1", "p1")
        assertTranslated("p4 | p2", "p4 | p2")
        assertTranslated("priority 1", "p1")
        assertTranslated("No priority", "p4")
    }

    // Row: #Project
    func testAProjectIsTheGroupItBecame() {
        assertTranslated("#Work & today", "#Work & today")
        assertTranslated("#Admin", "(#\"Work / Admin\" | #\"Home / Admin\")")
        assertTranslated("#Shopping\\ list", "#\"Shopping list\"")
        assertTranslated("# Work", "#Work", nil)
        assertNotBrought("#Gone", because: "not one being brought")
    }

    // Row: ##Project
    func testAProjectWithItsSubProjectsIsTheGroupsJoined() {
        assertTranslated("##Work & p1", "(#Work | #\"Work / Admin\" | #Reports) & p1")
        assertTranslated("##Home & !#Admin", "(#Home | #\"Home / Admin\") & ! (#\"Work / Admin\" | #\"Home / Admin\")")
    }

    // Row: #Inbox
    func testTheInbox() {
        assertTranslated("#Inbox & no date", "#Inbox & no date")
    }

    // Row: @label, %label
    func testLabels() {
        assertTranslated("today & %email", "today & @email")
        assertTranslated("@waiting | % email", "@Waiting | @email")
        assertTranslated("@someday", "@someday")
    }

    // Row: /Section
    func testASectionIsItsLabelWhenSectionsAreLabels() {
        assertTranslated("#Work & /Meetings", "#Work & @Meetings")
        assertNotBrought("/Errands", because: "a label has the name of its section")
        var notes = context
        notes.sectionLabels = nil
        assertNotBrought("/Meetings", notes, because: "sections are going into the notes")
        assertNotBrought("!/*", because: "wildcard")
    }

    // Row: no labels, all, recurring
    func testPlainWords() {
        assertTranslated("no labels", "no labels")
        assertTranslated("view all", "all")
        assertTranslated("all & !#Inbox", "all & ! #Inbox")
        assertTranslated("recurring & no time", "recurring & no time")
        assertTranslated("!recurring", "! recurring")
    }

    // Row: date: X (the date alone, whatever the deadlines)
    func testDateFieldsReadTheDateAlone() {
        var deadlines = context
        deadlines.deadlinesWithoutDates = true
        assertTranslated("date: today", "due: today", deadlines)
        assertTranslated("date before: + 4 hours", "due before: +4 hours", deadlines)
        assertTranslated("date after: tomorrow", "due after: tomorrow", deadlines)
        assertTranslated("date before: in 1 minute", "due before: +1 minutes", deadlines)
        assertTranslated("date before: first day", "due before: first day", deadlines)
        assertTranslated("date: today & date before: today at 2pm", "due: today & due before: today at 2pm", deadlines)
    }

    // Row: due: X and the bare date words (the same only when no task has a deadline without a date)
    func testDueWordsAreTheSameOnlyWithoutDeadlinesThatHaveNoDate() {
        assertTranslated("due before: +30 minutes", "due before: +30 minutes")
        assertTranslated("overdue | od | over due", "overdue | overdue | overdue")
        assertTranslated("today & tomorrow & yesterday", "today & tomorrow & yesterday")
        assertTranslated("(p1 | p2) & 14 days", "( p1 | p2 ) & 14 days")
        assertTranslated("next 5 days", "5 days")
        assertTranslated("-3 days", "-3 days")
        assertTranslated("no date & no time", "no date & no time")
    }

    func testDueWordsAreNotBroughtWhenADeadlineStandsInForADate() {
        var deadlines = context
        deadlines.deadlinesWithoutDates = true
        for query in ["today", "overdue", "7 days", "-3 days", "no date", "no time", "due: today", "due before: +4 hours"] {
            assertNotBrought(query, deadlines, because: "deadline")
        }
        assertTranslated("p1 & recurring", "p1 & recurring", deadlines)
    }

    // Row: next week, this week, weekdays, months, written dates
    func testDaysByRulesTodoistsHelpDoesNotGive() {
        assertNotBrought("date before: next week", because: "the one day its Settings name")
        assertNotBrought("next week", because: "is not HITList")
        assertNotBrought("this week", because: "is not HITList")
        assertNotBrought("date before: sat", because: "names a day")
        assertNotBrought("Saturday & %night", because: "names a day")
        assertNotBrought("Jan 3", because: "names a day")
        assertNotBrought("date before: 5/5", because: "names a day")
    }

    // Rows: deadline: X and no deadline (HITList's own since 1.0.1)
    func testDeadlines() {
        assertTranslated("deadline: today", "deadline: today")
        assertTranslated("deadline before: + 7 days", "deadline before: +7 days")
        assertTranslated("deadline after: tomorrow & p1", "deadline after: tomorrow & p1")
        assertTranslated("no deadline & p2", "no deadline & p2")
        assertNotBrought("deadline: Jan 3", because: "Jan 3")
    }

    // Rows: search, "text", created, assigned, shared, workspace, subtask, uncompletable
    func testWhatHITListCannotSay() {
        assertNotBrought("search: Meeting & today", because: "searches text")
        assertNotBrought("\"dentist\"", because: "quoted text")
        assertNotBrought("created: today", because: "imported")
        assertNotBrought("created before: - 365 days", because: "imported")
        assertNotBrought("assigned to: me", because: "one person")
        assertNotBrought("assigned by: Steve Gray", because: "one person")
        assertNotBrought("added by: me", because: "one person")
        assertNotBrought("shared & !assigned", because: "one person")
        assertNotBrought("workspace: My projects", because: "workspaces")
        assertNotBrought("!subtask", because: "sub-tasks")
        assertNotBrought("uncompletable", because: "uncompletable")
    }

    // Row: * anywhere
    func testWildcards() {
        assertNotBrought("%home*", because: "wildcard")
        assertNotBrought("#*Work", because: "wildcard")
        assertNotBrought("search: send*", because: "wildcard")
    }

    // Row: anything else
    func testAnythingElseIsNotBroughtAndNeverHalfTranslated() {
        assertNotBrought("today & frobnicate", because: "frobnicate")
        assertNotBrought("#Work today", because: "could not read it")
        assertNotBrought("dziś", because: "dziś")
        assertNotBrought("", because: "empty")
    }
}
