#if compiler(>=6.4)
import AppIntents
import GeoToolbox
import SwiftData
import XCTest
import HITListCore
@testable import HITList

/// Brief 238: the shapes Siri fills in (iOS and macOS 27). `SiriRequestTests` has what becomes of them; this is that every part of
/// them arrives, and that the app that was built tells the system of them.
@available(iOS 27, macOS 27, *)
@MainActor
final class ReminderSchemasTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        IntentStore.register(container)
    }

    override func tearDown() async throws {
        IntentStore.reset()
        container = nil
    }

    func testANewTaskWithEverythingSiriMayGive() async throws {
        let home = try TaskActions.findOrCreateProject(named: "Home", in: context)
        try context.save()
        var intent = SiriCreateTaskIntent()
        (intent.title, intent.list, intent.note, intent.isFlagged) = ("water the ferns", SiriListEntity(home), AttributedString("a litre"), true)
        (intent.images, intent.tags, intent.urls) = ([], ["garden"], [try XCTUnwrap(URL(string: "https://example.com"))])
        intent.dueDate = DateComponents(year: 2030, month: 3, day: 1, hour: 8)
        intent.recurrence = .weekly(calendar: .current, weekdays: [.every(.friday)])

        let made = try await intent.perform().value
        let entity = try XCTUnwrap(made), task = try XCTUnwrap(IntentActions.task(id: entity.id, in: context))
        XCTAssertEqual([task.title, task.notes, task.project?.name ?? ""], ["Water the ferns", "a litre\nhttps://example.com", "Home"])
        XCTAssertEqual(task.recurrenceRule, RecurrenceRule(frequency: .weekly, weekdays: [6]))
        XCTAssertEqual(task.priority, 1)
        // And back, as Siri reads it.
        XCTAssertEqual([entity.title, entity.list.name], ["Water the ferns", "Home"])
        XCTAssertEqual(entity.tags, ["garden"])
        XCTAssertEqual([entity.dueDate?.month, entity.dueDate?.day, entity.dueDate?.hour], [3, 1, 8])
        XCTAssertEqual(entity.recurrence?.weekdays, [.every(.friday)])
        XCTAssertEqual(entity.isFlagged, true)
        XCTAssertFalse(entity.isCompleted)
    }

    func testAPlaceIsRefused() async throws {
        var trigger = SiriPlaceEntity()
        (trigger.place, trigger.event) = (PlaceDescriptor(representations: [.address("1 Example Street")], commonName: "Work"), .arrive)
        var intent = SiriCreateTaskIntent()
        (intent.title, intent.images, intent.tags, intent.urls, intent.locationTrigger) = ("buy milk", [], [], [], trigger)
        do {
            _ = try await intent.perform()
            XCTFail("a task that never reminds where it was asked to")
        } catch { XCTAssertEqual(error as? SiriRefusal, .place) }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 0)
    }

    func testATaskIsFoundAndDone() async throws {
        context.insert(TaskItem(title: "Buy milk"))
        try context.save()
        let found = try await SiriTaskQuery().entities(matching: "milk")
        var intent = SiriUpdateTaskIntent()
        (intent.target, intent.isCompleted) = (try XCTUnwrap(found.first), true)
        let changed = try await intent.perform().value
        XCTAssertEqual(changed?.isCompleted, true)
        XCTAssertNotNil(changed?.completionDate)
        let again = try await SiriTaskQuery().entities(for: found.map(\.id))
        XCTAssertEqual(again.map(\.isCompleted), [true])
    }

    /// The Inbox is a list to Siri, with an id that stays.
    func testTheInboxIsAList() async throws {
        let all = try await SiriListQuery().suggestedEntities()
        XCTAssertEqual(all.map(\.name), ["Inbox"])
        XCTAssertEqual(all.first?.id.uuidString, "15F65CA2-ED8A-5361-AAE5-62975F537F5E")
        let back = try await SiriListQuery().entities(for: all.map(\.id))
        XCTAssertEqual(back.map(\.group), [.inbox])
    }

    /// What the system reads of the app: the two shapes, hidden from the Shortcuts app and asking for no unlock, and beside them
    /// every intent and phrase there was before them.
    func testTheAppTellsTheSystemOfThem() throws {
        struct Told: Decodable {
            struct Schema: Decodable { let publicIdentifier: String }
            struct Visibility: Decodable { let assistantOnly: Bool }
            struct Action: Decodable {
                let assistantDefinedSchemas: [Schema]
                let visibilityMetadata: Visibility
                let authenticationPolicy: Int
            }
            struct Shortcut: Decodable {
                struct Phrase: Decodable { let key: String }
                let actionIdentifier: String
                let phraseTemplates: [Phrase]
            }
            let actions: [String: Action]
            let autoShortcuts: [Shortcut]
        }
        let file = try XCTUnwrap(Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"))
        let told = try JSONDecoder().decode(Told.self, from: Data(contentsOf: file))
        let shapes = told.actions.filter { !$0.value.assistantDefinedSchemas.isEmpty }
        XCTAssertEqual(shapes.mapValues { $0.assistantDefinedSchemas.map(\.publicIdentifier) },
                       ["SiriCreateTaskIntent": ["reminders.createReminder"], "SiriUpdateTaskIntent": ["reminders.updateReminder"]])
        XCTAssertTrue(shapes.values.allSatisfy { $0.visibilityMetadata.assistantOnly && $0.authenticationPolicy == 0 })
        for name in ["AddTaskIntent", "AskHITListIntent", "CompleteTaskIntent", "OpenScreenIntent", "OpenTaskIntent", "TodayTasksIntent"] {
            XCTAssertEqual(told.actions[name]?.visibilityMetadata.assistantOnly, false, name)
        }
        XCTAssertEqual(told.autoShortcuts.first { $0.actionIdentifier == "AddTaskIntent" }?.phraseTemplates.map(\.key).last, "${applicationName}")
        XCTAssertEqual(told.autoShortcuts.count, 4)
    }
}
#endif
