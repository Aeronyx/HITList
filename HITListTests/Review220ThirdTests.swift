import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// The third reading of brief 220 (2026-12-27), on 5511c63b: every test here fails there. The first two pass on a3a7a804, the commit
/// before it.
@MainActor
final class Review220ThirdTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    /// Saturday 31 October 2026, 2 pm, as `TaskPopoutTitleTests`.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 14))! }

    private var container: ModelContainer?

    private func task(_ title: String) -> (TaskItem, ModelContext) {
        let container = ModelContainerFactory.preview()
        self.container = container
        let task = TaskItem(title: title)
        container.mainContext.insert(task)
        return (task, container.mainContext)
    }

    private func parser(groups: [String] = ["Work"], labels: [String] = ["errands"]) -> QuickAddParser {
        QuickAddParser(now: now, calendar: calendar, knownProjects: groups, knownLabels: labels)
    }

    private func lit(_ draft: TaskEditorDraft, _ task: TaskItem) -> [String] {
        draft.parsed(parser(), for: task, .final).tokens.map(\.text)
    }

    // MARK: What the editor reads

    /// A time written without its colon is no time ("5 30", "1230", "17 30"): the title's own words. The colon typed into it makes
    /// it one, and makes it now: it lights up and Confirm sets it, as before 5511c63b. Since `TaskEditorDraft.marks` holds ":" the
    /// phrase counts as the stored title's, which it never was: no highlight, no time. (At a phrase's end `core` sheds a colon
    /// anyway, and inside one it stands only in a time.)
    func testATimeMadeByItsColonIsATime() throws {
        for (stored, edited) in [("Call mom 5 30", "Call mom 5:30"), ("Meet 1230", "Meet 12:30"), ("Gym 17 30", "Gym 17:30"),
                                 ("Lunch 12 30pm", "Lunch 12:30pm")] {
            XCTAssertEqual(parser().parse(stored).tokens.map(\.text), [], "\(stored): no time")
            let (task, context) = task(stored)
            var draft = TaskEditorDraft(task: task)
            draft.title = edited
            XCTAssertEqual(lit(draft, task).count, 1, "\(edited): a time")
            try draft.commit(to: task, in: context, parser: parser())
            XCTAssertTrue(task.hasDueTime, edited)
        }
    }

    /// "friday about" selected and "Friday at 5pm" pasted (or dictated) over it: Friday at five. With the looser rule of
    /// `EditedWords` (all but the last word of the stretch are in the new one, and words stand outside it) "Friday" is taken for
    /// the stored word and only "at 5pm" is read: today at five, "Friday" left in the title. Before 5511c63b all of it was read.
    func testADayPastedWithItsTimeOverAStoredOneIsReadWhole() throws {
        for (stored, edited) in [("Call Ana friday about rent", "Call Ana Friday at 5pm rent"), ("Lunch friday maybe", "Lunch Friday 5pm with Bo")] {
            let (task, context) = task(stored)
            var draft = TaskEditorDraft(task: task)
            draft.title = edited
            try draft.commit(to: task, in: context, parser: parser())
            let due = try XCTUnwrap(task.dueDate, edited)
            XCTAssertEqual(calendar.dateComponents([.month, .day, .hour], from: due), DateComponents(month: 11, day: 6, hour: 17), "\(edited): Friday, not today")
            XCTAssertFalse(task.title.contains("Friday"), task.title)
        }
    }

    // MARK: Names

    /// A two-word Group in quotes, as the guide teaches it, then the comma or the stop: still that Group. The quotes are taken off
    /// only when they are the word's last mark, so a second Group is made, the quotes in its name.
    func testAQuotedNameEndsBeforeItsStopToo() throws {
        let known = parser(groups: ["Side Project"], labels: ["at home"])
        for typed in ["Buy milk #\"Side Project\", p1", "Buy milk #\"Side Project\". "] {
            let context = task("Something else").1
            context.insert(Project(name: "Side Project"))
            let made = try TaskActions.create(from: known.parse(typed), defaultProject: nil, defaultLabel: nil, in: context)
            XCTAssertEqual(made.project?.name, "Side Project", typed)
            XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), ["Side Project"], typed)
        }
        XCTAssertEqual(known.parse("Read @\"at home\".").labelNames, ["at home"])
    }

    /// A Group of yours that ends in a stop, with a comma after it: the comma goes and the stop stays. All marks are taken off at
    /// once, so "Dr.," is "Dr", and a name of two words does not match at all: "Acme" is made and "Inc." left in the title.
    func testANameOfYoursThatEndsInAStopKeepsItBeforeAComma() {
        let known = parser(groups: ["Acme Inc.", "Misc.", "Dr.", "Dr"])
        for (typed, name) in [("Invoice #Acme Inc., p1", "Acme Inc."), ("Sort #Misc., p1", "Misc."), ("Call #Dr., p1", "Dr.")] {
            let read = known.parse(typed)
            XCTAssertEqual(read.projectName, name, typed)
            XCTAssertFalse(read.title.contains("Inc"), read.title)
        }
    }

    /// The guide's own example, `fix the sink #"Home Repairs"` (`QuickAddGuide`), typed by hand: the iPhone's quote key and the Mac's
    /// field both write curly quotes (`#”Home Repairs”`, seen on the simulator, iOS 27.2, and in `HighlightNSTextView`; neither
    /// field switches that off). The parser knows only the straight one: a Group called "”Home", and "Repairs”" left in the title.
    /// Quick add offers no names, so quotes are the only way to type a new Group of two words. Not new.
    func testTheKeyboardsCurlyQuotesHoldAName() throws {
        for typed in ["Fix the sink #”Home Repairs”", "Fix the sink #“Home Repairs”", "Fix the sink #”Home Repairs” p1"] {
            let read = parser().parse(typed)
            XCTAssertEqual(read.projectName, "Home Repairs", typed)
            XCTAssertEqual(read.title, "Fix the sink", typed)
        }
        XCTAssertEqual(parser().parse("Read @”at home”").labelNames, ["at home"])
    }
}
