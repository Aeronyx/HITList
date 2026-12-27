import HITListCore
import SwiftData
import XCTest
@testable import HITList

/// What the last three readers of 1.0 found, each with one question about everything since 0.9.23 (round 41).
@MainActor
final class LastReadingTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let parser = QuickAddParser(knownLabels: ["home", "errand"], weekStart: 2)

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    // MARK: Edit switch…

    /// "Make sure that editing a task doesn't retrigger Quick Add dates that were already in the task text" (George): a
    /// switch's name is such a text. Until 1.0 "Weekly review" lit up in its card, asked to be discarded though nothing was
    /// typed, and was renamed "review", every week, by any other change.
    func testEditingASwitchReadsNothingItsNameAlreadySaid() throws {
        for (name, rule) in [("Weekly review", RecurrenceRule(frequency: .weekly, interval: 2)), ("Take meds 9pm", .daily), ("Every day is a gift", .daily), ("Floss", .daily)] {
            let task = try Flipboard.createSwitch(title: name, rule: rule, in: context)
            var draft = SwitchDraft(task, parser: parser)
            XCTAssertTrue(draft.reading(parser).tokens.isEmpty, "\(name): nothing lit")
            XCTAssertFalse(draft.hasContent(parser), "\(name): nothing to discard")
            draft.setFlips(3)
            _ = try draft.save(editing: task, parser: parser, in: context)
            XCTAssertEqual(task.title, name)
            XCTAssertEqual(task.recurrenceRule?.withoutTime, rule.withoutTime, name)
            XCTAssertNil(Flipboard.time(of: task), name)
            XCTAssertEqual(task.flipTarget, 3)
        }
    }

    /// What is typed now is read, before, after and beside the name's own words.
    func testWhatIsTypedIntoASwitchsNameIsRead() throws {
        let task = try Flipboard.createSwitch(title: "Weekly review", rule: RecurrenceRule(frequency: .weekly, interval: 2), in: context)
        var draft = SwitchDraft(task, parser: parser)
        for typed in ["Weekly review ", "Weekly review 9", "Weekly review 9p", "Weekly review 9pm"] { draft.text = typed }
        XCTAssertEqual(draft.reading(parser).time, PickerTime(hour: 21, minute: 0))
        XCTAssertEqual(draft.reading(parser).title, "Weekly review")
        draft.text = "Weekly review 9pm every 3 days"
        XCTAssertEqual(draft.reading(parser).interval, FlipInterval(count: 3, unit: .days))
        XCTAssertEqual(draft.reading(parser).title, "Weekly review")
    }

    func testDuplicatingASwitchStartsWithAnEmptyNameAndNothingOff() throws {
        let task = try Flipboard.createSwitch(title: "Weekly review", rule: .daily, in: context)
        var copy = SwitchDraft(duplicating: task)
        XCTAssertEqual(copy.text, "")
        XCTAssertTrue(copy.switchedOff.isEmpty)
        copy.text = "Weekly report"
        XCTAssertEqual(copy.reading(parser).title, "report", "a new name is typed, and read")
    }

    /// Switched off with the comma after it, the comma deleted, and then switched on again (⌘Z twice).
    func testAPhraseComesBackOnWithoutItsComma() throws {
        var draft = SwitchDraft(text: "Floss every day, gently")
        let token = try XCTUnwrap(draft.reading(parser).phrase)
        draft.switchOff(token)
        XCTAssertNil(draft.reading(parser).phrase)
        draft.text = "Floss every day gently"
        XCTAssertNil(draft.reading(parser).phrase, "still a word")
        let again = try XCTUnwrap(SwitchDraft(text: draft.text).reading(parser).phrase)
        draft.switchOn(again)
        XCTAssertNotNil(draft.reading(parser).phrase)
    }

    // MARK: The Labels card

    /// "@home," is the label home with a comma after it: the card's tick takes it out again, in quick add and in the editor.
    func testALabelTypedWithACommaCanBeUnticked() throws {
        for (typed, left) in [("Call plumber @home, ask price", "Call plumber ask price"), ("Call plumber @“home” now", "Call plumber now"),
                              ("Call plumber @home", "Call plumber")] {
            var quick = QuickAddDraft(context: .inbox, text: typed)
            XCTAssertEqual(quick.result(parser).labelNames, ["home"], typed)
            quick.toggleLabel("home", parser)
            XCTAssertEqual(quick.text, left, typed)
            XCTAssertEqual(quick.result(parser).labelNames, [], typed)

            let task = TaskItem(title: "Call plumber")
            context.insert(task)
            var editor = TaskEditorDraft(task: task)
            editor.title = typed
            editor.removeTyped([.label], parser, for: task) { QuickAddDraft.name(of: $0, parser) == "home" }
            XCTAssertEqual(editor.title, left, typed)
        }
    }

    /// A Group picked from its chip, whatever its name: no second Group is made.
    func testAPickedGroupWithQuotesInItsNameIsUsed() throws {
        let wish = try TaskActions.findOrCreateProject(named: "My “Wish list”", in: context)
        let known = QuickAddParser(knownProjects: [wish.name])
        var draft = QuickAddDraft(context: .inbox, text: "Buy tickets")
        draft.setProject(wish.name, known)
        draft.text += "tomorrow p1"
        let task = try TaskActions.create(from: draft.result(known), defaultProject: nil, defaultLabel: nil, in: context)
        XCTAssertEqual(task.title, "Buy tickets")
        XCTAssertEqual(task.project?.persistentModelID, wish.persistentModelID)
        XCTAssertNotNil(task.dueDate)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Project>()), 1)
    }
}
