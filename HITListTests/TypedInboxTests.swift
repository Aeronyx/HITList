import HITListCore
import SwiftData
import XCTest
@testable import HITList

/// "#Inbox" typed in a task files it in the Inbox (no Group). Until 1.0 it made a Group called Inbox (found by the review of
/// brief 216, for a request to Claude Duet; the same everywhere a title is typed).
@MainActor
final class TypedInboxTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func groups() throws -> [String] { try context.fetch(FetchDescriptor<Project>()).map(\.name).sorted() }

    private func parser() throws -> QuickAddParser { QuickAddParser(knownProjects: try groups()) }

    func testQuickAddFilesItInNoGroup() throws {
        for card in [QuickAddContext.inbox, .plain, .project(name: "Work")] {
            _ = try TaskActions.findOrCreateProject(named: "Work", in: context)
            let draft = QuickAddDraft(context: card, text: "Buy milk #inbox")
            let p = try parser()
            XCTAssertNil(draft.chips(p).projectName, "the Group chip reads Inbox")
            let task = try TaskActions.create(from: draft.result(p), defaultProject: nil, defaultLabel: nil, in: context)
            XCTAssertEqual(task.title, "Buy milk")
            XCTAssertNil(task.project, "typed, it wins over the list's own Group: \(card)")
            XCTAssertEqual(try groups(), ["Work"], "and no Group called Inbox is made")
        }
    }

    /// Siri, the ring and Claude hand the parse straight over, a Group chosen beside it or not.
    func testCreateTakesItOverTheDefaultGroup() throws {
        let work = try TaskActions.findOrCreateProject(named: "Work", in: context)
        let task = try TaskActions.create(from: try parser().parse("Buy milk #Inbox"), defaultProject: work, defaultLabel: nil, in: context)
        XCTAssertNil(task.project)
        XCTAssertEqual(try groups(), ["Work"])
    }

    func testTheEditorMovesATaskToTheInbox() throws {
        let work = try TaskActions.findOrCreateProject(named: "Work", in: context)
        let task = TaskItem(title: "Buy milk", project: work)
        context.insert(task)
        var draft = TaskEditorDraft(task: task)
        draft.title = "Buy milk #Inbox"
        try draft.commit(to: task, in: context, parser: try parser())
        XCTAssertEqual(task.title, "Buy milk")
        XCTAssertNil(task.project)
        XCTAssertEqual(try groups(), ["Work"])
    }

    func testReviewInboxLeavesItWhereItIs() throws {
        let task = TaskItem(title: "Buy milk")
        context.insert(task)
        let outcome = ReviewTitleEdit.apply("Buy milk #Inbox p1", parser: try parser(), to: task, in: context)
        XCTAssertEqual(task.title, "Buy milk")
        XCTAssertEqual(task.priorityValue, .p1)
        XCTAssertFalse(outcome.handled, "it is still in the Inbox, to be reviewed")
        XCTAssertEqual(try groups(), [])
    }

    func testAGroupOfYoursCalledInboxKeepsItsName() throws {
        let own = try TaskActions.findOrCreateProject(named: "Inbox", in: context)
        let draft = QuickAddDraft(context: .plain, text: "Buy milk #inbox")
        let task = try TaskActions.create(from: draft.result(try parser()), defaultProject: nil, defaultLabel: nil, in: context)
        XCTAssertEqual(task.project?.id, own.id)
    }
}
