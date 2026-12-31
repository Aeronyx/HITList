import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// What the cards save of a description now that it is written as Markdown (round 44, brief 232): nothing of one nobody typed in, no empty
/// item at its end, and that item back in the field when the app only went away for a moment.
@MainActor
final class NotesDraftTests: XCTestCase {
    private func store() throws -> ModelContext {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        for task in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(task) }
        try context.save()
        keep = container
        return context
    }

    private var keep: ModelContainer?

    private func task(_ notes: String, in context: ModelContext) throws -> TaskItem {
        let task = TaskItem(title: "Pack for the trip", notes: notes)
        context.insert(task)
        try context.save()
        return task
    }

    /// Todoist's and Claude's own ways of writing: opened and confirmed they stay as they are.
    func testADescriptionNobodyTypedInIsNotWritten() throws {
        let context = try store()
        let stored = "* one\n  * two\n1) three  \n\n- \n"
        let task = try task(stored, in: context)
        let changedAt = task.updatedAt
        var draft = TaskEditorDraft(task: task)
        XCTAssertFalse(draft.hasPendingChanges(for: task))
        XCTAssertFalse(try draft.commit(to: task, in: context))
        XCTAssertEqual(task.notes, stored)
        XCTAssertEqual(task.updatedAt, changedAt)
        // Only the title typed: another device's words stand.
        draft.title += " today-ish"
        task.notes = "from the other device"
        XCTAssertTrue(try draft.commit(to: task, in: context))
        XCTAssertEqual(task.notes, "from the other device")
    }

    func testAnEmptyItemAtTheEndIsNotSavedAndComesBackToItsField() throws {
        let context = try store()
        let task = try task("", in: context)
        var draft = TaskEditorDraft(task: task)
        draft.notes = "Bring\n- milk\n- "
        XCTAssertTrue(draft.hasPendingChanges(for: task))
        XCTAssertTrue(try draft.commitOnLeaving(to: task, in: context))
        XCTAssertEqual(task.notes, "Bring\n- milk")
        XCTAssertEqual(draft.notes, "Bring\n- milk\n- ", "back in the item that was begun")
        XCTAssertFalse(draft.hasPendingChanges(for: task), "which is nothing to ask about")
        draft.notes += "eggs"
        XCTAssertTrue(try draft.commit(to: task, in: context))
        XCTAssertEqual(task.notes, "Bring\n- milk\n- eggs")
        draft.notes = "- "
        XCTAssertTrue(try draft.commit(to: task, in: context), "emptied")
        XCTAssertEqual(task.notes, "")
    }

    func testTheLimitHolds() throws {
        let context = try store()
        let task = try task("", in: context)
        var draft = TaskEditorDraft(task: task)
        draft.notes = String(repeating: "word ", count: 30_000)
        XCTAssertTrue(try draft.commit(to: task, in: context))
        XCTAssertEqual(task.notes.count, TaskLimits.notesCharacters)
    }

    /// A shared task's description is held to the same: until now the editor wrote what it had opened with over another member's words
    /// whenever anything else was typed, and had no limit.
    func testASharedDescriptionNobodyTypedInStands() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Shared Tasks")
        let task = try store.addTask(to: list.id, title: "Book the cabin", notes: "* two nights")
        let rows = SharedRows(store: { store })
        var draft = SharedTaskDraft(task: task)
        try rows.setNotes("three nights", XCTUnwrap(rows.row(task.id)))
        draft.title = "Book the cabin by Friday"
        XCTAssertTrue(try draft.commit(to: XCTUnwrap(rows.row(task.id)), in: rows))
        XCTAssertEqual(store.list(list.id)?.task(task.id)?.notes.value, "three nights")
        draft = SharedTaskDraft(task: try XCTUnwrap(rows.row(task.id)).task)
        draft.notes = "* four nights\n* "
        XCTAssertTrue(try draft.commit(to: XCTUnwrap(rows.row(task.id)), in: rows))
        XCTAssertEqual(store.list(list.id)?.task(task.id)?.notes.value, "* four nights")
        draft.notes = String(repeating: "a", count: TaskLimits.notesCharacters + 5)
        XCTAssertTrue(try draft.commit(to: XCTUnwrap(rows.row(task.id)), in: rows))
        XCTAssertEqual(store.list(list.id)?.task(task.id)?.notes.value.count, TaskLimits.notesCharacters)
    }
}
