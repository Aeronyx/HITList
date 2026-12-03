import XCTest
@testable import HITListCore

/// Brief 187, item 15: the preview's lines for an account, and the list a person can copy of what could not be carried.
final class TodoistPreviewWordsTests: XCTestCase {
    func report() -> TodoistPlan.AccountReport {
        var r = TodoistPlan.AccountReport()
        r.remindersAsOffset = 2
        r.remindersAsMoment = 1
        r.remindersAsPlace = 1
        r.remindersInNotes = 3
        r.remindersPast = 1
        r.timedWithoutReminder = 4
        r.autoReminderMinutes = 30
        r.flipboardTasks = 2
        r.repeatsInAnotherZone = 1
        r.clampedTitles = 1
        r.completedLeft = 169
        r.projectComments = 1
        r.archivedProjects = ["2019 Taxes", "Old apartment"]
        r.unreadLines = ["1 task could not be read"]
        return r
    }

    func testTheAccountsOneLineNotes() {
        var plan = TodoistPlan()
        plan.account = report()
        XCTAssertEqual(plan.accountNotes, [
            "Reminders: 2 before a task’s time, 1 at a moment of its own, 1 as the task’s place, 3 in the notes.",
            "A place becomes the task’s location; HITList does not remind by place.",
            "1 reminder already past is left out.",
            "4 tasks with a time have no reminder at their time in Todoist; HITList reminds at a task’s time only while Settings → Reminders → Tasks with a time is on.",
            "Todoist gives each new timed task a reminder 30 minutes before; HITList’s own default reminder comes with Settings → Reminders → Tasks with a time.",
            "Todoist’s label “flipboard” is HITList’s Flipboard label: its 2 tasks become switches on the Flipboard.",
            "1 repeat fixed to another time zone repeats at this device’s clock; the notes say Todoist’s time.",
            "1 title longer than HITList keeps is shortened.",
            "169 completed tasks stay in Todoist.",
            "1 comment on a project stays in Todoist.",
            "1 task could not be read.",
        ])
        XCTAssertEqual(TodoistPlan().accountNotes, [], "the files say none of this")
    }

    func testTheListToCopyNamesTheWordsTheFiltersAndTheCounts() {
        var plan = TodoistPlan()
        var odd = TodoistPlannedTask(id: 0, title: "Recycling", projectName: "Home")
        odd.unreadRepeat = "every other workday"
        var undated = TodoistPlannedTask(id: 1, title: "Sailing", projectName: "Inbox")
        undated.unreadDate = "someday"
        plan.tasks = [odd, undated]
        plan.filtersLeft = [.init(name: "Two lists", query: "today, overdue", reason: "it shows several lists, with a comma")]
        plan.account = report()
        XCTAssertEqual(plan.leftBehindText, """
        What HITList could not carry from Todoist

        Repeats HITList could not read (they come in on their dates, not repeating):
        - Recycling: “every other workday”

        Dates HITList could not read (they come in without a date):
        - Sailing: “someday”

        Filters not brought:
        - Two lists: today, overdue (it shows several lists, with a comma)

        Archived projects, left in Todoist: 2019 Taxes, Old apartment
        Completed tasks, left in Todoist: 169
        Comments on projects, left in Todoist: 1
        Reminders already past, left out: 1
        Reminders kept as lines in the notes: 3
        Repeats fixed to another time zone: 1
        Titles shortened: 1
        1 task could not be read
        """)
    }

    func testAlreadyHereCountsBothRules() {
        var plan = TodoistPlan()
        plan.skipped = [TodoistPlannedTask(id: 0, title: "x", projectName: "p")]
        var report = TodoistPlan.AccountReport()
        report.alreadyBrought = 5
        plan.account = report
        XCTAssertEqual(plan.alreadyHereCount, 6)
    }
}
