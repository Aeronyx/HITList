// The schemas are in the 27 SDK; GitHub's runner still has 26's.
#if compiler(>=6.4)
import AppIntents
import Foundation
import GeoToolbox
import SwiftData
import UniformTypeIdentifiers
import HITListCore

/// A task said to Siri in one breath (brief 238): "Remind me to buy dog food in HITList", "Add milk to my Home list in HITList",
/// "Mark buy milk as done in HITList". App Shortcuts (`HITListShortcuts`) carry no free words, so by them Siri has to ask "What's
/// the task?"; since iOS and macOS 27 an app whose intents have the shape of Apple's reminders is handed the words themselves, on
/// a device with Apple Intelligence. No permission, no entitlement.
///
/// These are the shapes only, with Apple's names for things: a list is a Group (or the Inbox), a tag a label, a flag priority 1.
/// What they come to is `SiriRequest` and `IntentActions`. They are Siri's alone (`isAssistantOnly`): the Shortcuts app goes on
/// showing `AddTaskIntent` and the others, which saved shortcuts and Claude Duet run, and shows no second set beside them. There is
/// none for deleting: a task is deleted in HITList, which asks first. Nor for new lists: a Group is made in HITList.
///
/// The names of the types and of the ids are kept by the system between builds: never rename them.

// MARK: - A new task

@available(iOS 27, macOS 27, *)
@AppIntent(schema: .reminders.createReminder)
struct SiriCreateTaskIntent {
    static let isAssistantOnly = true
    /// George, round 40: "No unlocks needed for Siri".
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    var title: String
    var list: SiriListEntity?
    var note: AttributedString?
    var isFlagged: Bool?
    // These three may not be optional in this shape. Without a default, Siri asks for each that was not said.
    @Parameter(default: [], supportedContentTypes: [.image]) var images: [IntentFile]
    @Parameter(default: []) var tags: Set<String>
    @Parameter(default: []) var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var locationTrigger: SiriPlaceEntity?
    var section: SiriSectionEntity?

    @MainActor
    func perform() async throws -> some ReturnsValue<SiriTaskEntity> & ProvidesDialog {
        let context = try IntentStore.context()
        let said = SiriRequest(title: title, note: note.map { String($0.characters) }, links: urls, labels: tags.sorted(), due: dueDate,
                               repeats: recurrence, isFlagged: isFlagged, group: list?.group, hasPictures: !images.isEmpty,
                               hasPlace: locationTrigger != nil)
        let added = try IntentActions.createTask(said, in: context)
        guard let task = IntentActions.task(id: added.id, in: context) else { throw IntentFailure.taskNotFound }
        return .result(value: SiriTaskEntity(task), dialog: IntentDialog(stringLiteral: added.dialog))
    }
}

// MARK: - A change to one

@available(iOS 27, macOS 27, *)
@AppIntent(schema: .reminders.updateReminder)
struct SiriUpdateTaskIntent {
    static let isAssistantOnly = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    var target: SiriTaskEntity
    var title: String?
    var note: AttributedString?
    var tags: Set<String>?
    var urls: [URL]?
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var isCompleted: Bool?
    var isFlagged: Bool?
    var list: SiriListEntity?
    var locationTrigger: SiriPlaceEntity?

    @MainActor
    func perform() async throws -> some ReturnsValue<SiriTaskEntity> & ProvidesDialog {
        let context = try IntentStore.context()
        let said = SiriRequest(title: title, note: note.map { String($0.characters) }, links: urls ?? [], labels: tags?.sorted() ?? [],
                               due: dueDate, repeats: recurrence, isFlagged: isFlagged, group: list?.group, isCompleted: isCompleted,
                               hasPlace: locationTrigger != nil)
        let dialog = try IntentActions.changeTask(target.id, said, in: context)
        guard let task = IntentActions.task(id: target.id, in: context) else { throw IntentFailure.taskNotFound }
        return .result(value: SiriTaskEntity(task), dialog: IntentDialog(stringLiteral: dialog))
    }
}

// MARK: - A task

/// A task as Siri's reminder. `TaskEntity` stays what Shortcuts and Spotlight know a task by: this one is found by its words and is
/// not put into Spotlight a second time.
@available(iOS 27, macOS 27, *)
@AppEntity(schema: .reminders.reminder)
struct SiriTaskEntity {
    static let isAssistantOnly = true
    static let defaultQuery = SiriTaskQuery()

    let id: UUID
    var title: String
    var note: AttributedString?
    var tags: Set<String>
    var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var isCompleted: Bool
    var isFlagged: Bool?
    var creationDate: Date?
    var completionDate: Date?
    var list: SiriListEntity
    var locationTrigger: SiriPlaceEntity?

    /// "Tomorrow 17:00 · Home": what tells two tasks of one name apart when Siri asks which is meant.
    let detail: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: detail.map { "\($0)" })
    }

    init(_ task: TaskItem) {
        id = task.id
        detail = TaskEntity(task).detail
        title = task.title
        note = task.notes.isEmpty ? nil : AttributedString(task.notes)
        tags = Set(task.labelList.map(\.name))
        urls = []
        // A switch that has become a task is due today (round 45).
        dueDate = FlipboardSwitch.shownDueDate(for: task, now: Date()).map { SystemDates.parts(of: $0, hasTime: task.hasDueTime) }
        recurrence = task.recurrenceRule.map { SystemDates.system($0) }
        isCompleted = task.isCompleted
        isFlagged = task.priorityValue == .p1
        creationDate = task.createdAt
        completionDate = task.completedAt
        list = task.project.map(SiriListEntity.init) ?? .inbox
        locationTrigger = nil
    }
}

@available(iOS 27, macOS 27, *)
struct SiriTaskQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [SiriTaskEntity] {
        try IntentActions.tasks(ids: identifiers, in: IntentStore.context()).map(SiriTaskEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [SiriTaskEntity] {
        try IntentActions.tasksMeant(by: string, in: IntentStore.context()).map(SiriTaskEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [SiriTaskEntity] {
        try IntentActions.suggestedTasks(in: IntentStore.context()).map(SiriTaskEntity.init)
    }
}

// MARK: - A Group

/// A Group as Siri's list. A reminder always has a list, so the Inbox is one here, with an id of its own. Shared Tasks is not: what
/// other people see is written by hand.
@available(iOS 27, macOS 27, *)
@AppEntity(schema: .reminders.list)
struct SiriListEntity {
    static let isAssistantOnly = true
    static let defaultQuery = SiriListQuery()
    static let inbox = SiriListEntity(id: SeedIdentity.uuid(for: "Group/Inbox"), name: InboxGroup.name)

    let id: UUID
    var name: String
    var type: SiriListType

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    var group: SiriRequest.Group { id == Self.inbox.id ? .inbox : .group(id) }

    init(id: UUID, name: String) {
        self.id = id
        self.name = name
        type = .standard
    }

    init(_ project: Project) {
        self.init(id: project.id, name: project.name)
    }
}

@available(iOS 27, macOS 27, *)
@AppEnum(schema: .reminders.listType)
enum SiriListType: String {
    case standard

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.standard: "Group"]
}

@available(iOS 27, macOS 27, *)
struct SiriListQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [SiriListEntity] {
        let groups = try IntentActions.groups(ids: identifiers, in: IntentStore.context()).map(SiriListEntity.init)
        return (identifiers.contains(SiriListEntity.inbox.id) ? [.inbox] : []) + groups
    }

    @MainActor
    func entities(matching string: String) async throws -> [SiriListEntity] {
        let meant = try IntentActions.groupsMeant(by: string, in: IntentStore.context())
        return (meant.inbox ? [.inbox] : []) + meant.groups.map(SiriListEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [SiriListEntity] {
        try [.inbox] + IntentActions.groups(in: IntentStore.context()).map(SiriListEntity.init)
    }
}

// MARK: - What HITList has none of

/// A list's section. HITList has none, so none is ever found; a reminder's shape asks for the type.
@available(iOS 27, macOS 27, *)
@AppEntity(schema: .reminders.section)
struct SiriSectionEntity {
    static let isAssistantOnly = true
    static let defaultQuery = SiriSectionQuery()

    let id: UUID
    var name: String
    var list: SiriListEntity

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 27, macOS 27, *)
struct SiriSectionQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [SiriSectionEntity] { [] }
    func entities(matching string: String) async throws -> [SiriSectionEntity] { [] }
}

/// "When I get home." Siri makes one from what was said, and HITList, which can't remind at a place, says so.
@available(iOS 27, macOS 27, *)
@AppEntity(schema: .reminders.locationTrigger)
struct SiriPlaceEntity: TransientAppEntity {
    static let isAssistantOnly = true

    var place: PlaceDescriptor
    var event: SiriPlaceEvent

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(place.commonName ?? "A place")") }

    init() {}
}

@available(iOS 27, macOS 27, *)
@AppEnum(schema: .reminders.locationTriggerEvent)
enum SiriPlaceEvent: String {
    case arrive, depart

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.arrive: "Arriving", .depart: "Leaving"]
}
#endif
