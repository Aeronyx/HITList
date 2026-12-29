import XCTest
import SwiftData
import SQLite3
import HITListCore
@testable import HITList

/// Brief 238: a task said to Siri in one breath. What Siri hands over becomes one task, changes one, or is refused in words with
/// nothing saved. Against an in-memory container, at a fixed now.
@MainActor
final class SiriRequestTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private let calendar = Calendar.current
    /// Wednesday 2026-11-04 10:00 local time.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        IntentStore.reset()
        (container, context) = (nil, nil)
    }

    private func all() throws -> [TaskItem] { try context.fetch(FetchDescriptor<TaskItem>()) }

    private func day(_ offset: Int, hour: Int = 0, minute: Int = 0) -> Date {
        let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func clock(_ hour: Int, _ minute: Int = 0) -> String { day(0, hour: hour, minute: minute).formatted(.dateTime.hour().minute()) }

    private func assertDue(_ task: TaskItem, _ date: Date, hasTime: Bool, line: UInt = #line) {
        XCTAssertEqual(task.hasDueTime, hasTime, line: line)
        guard let due = task.dueDate else { return XCTFail("no date", line: line) }
        // A day is stored at a moment of its own (`DayAnchor`).
        XCTAssertTrue(hasTime ? due == date : calendar.isDate(due, inSameDayAs: date), "\(due), not \(date)", line: line)
    }

    @discardableResult
    private func create(_ said: SiriRequest, line: UInt = #line) throws -> (task: TaskItem, dialog: String) {
        let added = try IntentActions.createTask(said, in: context, now: now)
        XCTAssertFalse(context.hasChanges, "saved", line: line)
        return (try XCTUnwrap(IntentActions.task(id: added.id, in: context), line: line), added.dialog)
    }

    @discardableResult
    private func insert(_ title: String, due: Date? = nil, hasTime: Bool = false, repeats: RecurrenceRule? = nil, labels: [String] = []) throws -> TaskItem {
        let task = TaskItem(title: title, dueDate: due, hasDueTime: hasTime, recurrence: repeats)
        context.insert(task)
        task.labels = try labels.map { try TaskActions.findOrCreateLabel(named: $0, in: context) }
        try context.save()
        return task
    }

    private func group(_ name: String) throws -> Project {
        let project = try TaskActions.findOrCreateProject(named: name, in: context)
        try context.save()
        return project
    }

    private func refused(_ expected: SiriRefusal, line: UInt = #line, _ work: () throws -> Void) {
        XCTAssertThrowsError(try work(), line: line) { XCTAssertEqual($0 as? SiriRefusal, expected, line: line) }
    }

    // MARK: A new task

    /// "Remind me to buy dog food in HITList", "Add milk to my Home list in HITList".
    func testATitleAndAGroup() throws {
        let food = try create(SiriRequest(title: "buy dog food"))
        XCTAssertEqual(food.task.title, "Buy dog food")
        XCTAssertNil(food.task.dueDate)
        XCTAssertNil(food.task.project)
        XCTAssertEqual(food.dialog, "Added ‘Buy dog food’.")

        let milk = try create(SiriRequest(title: "milk", group: .group(try group("Home").id)))
        XCTAssertEqual(milk.task.project?.name, "Home")
        XCTAssertEqual(milk.dialog, "Added ‘Milk’ to Home.")
        XCTAssertNil(try create(SiriRequest(title: "eggs", group: .inbox)).task.project)
        XCTAssertEqual(try all().count, 3, "one task each")
    }

    /// With no date of Siri's, the words are read as every spoken task's are.
    func testWithoutADateOfSirisTheWordsAreRead() throws {
        let (task, dialog) = try create(SiriRequest(title: "Tars, call the dentist tomorrow at five #Home.", labels: ["errands"]))
        XCTAssertEqual(task.title, "Call the dentist")
        assertDue(task, day(1, hour: 17), hasTime: true)
        XCTAssertEqual(task.project?.name, "Home")
        XCTAssertEqual(task.labelList.map(\.name), ["errands"])
        XCTAssertEqual(dialog, "Added ‘Call the dentist’ to Home for tomorrow \(clock(17)).")
    }

    /// A time Siri took out reminds at the time, a day alone of nothing.
    func testADateOfSirisIsTakenAndTheTitleStaysAsSaid() throws {
        let (timed, dialog) = try create(SiriRequest(title: "call May about the June trip", due: DateComponents(year: 2026, month: 11, day: 5, hour: 16)))
        XCTAssertEqual(timed.title, "Call May about the June trip")
        assertDue(timed, day(1, hour: 16), hasTime: true)
        XCTAssertEqual(timed.reminderOffsetMinutes, 0)
        XCTAssertEqual(dialog, "Added ‘Call May about the June trip’ for tomorrow \(clock(16)), reminding you at the time.")

        let (allDay, _) = try create(SiriRequest(title: "pay rent p1 #Home", due: DateComponents(year: 2026, month: 11, day: 6)))
        XCTAssertEqual(allDay.title, "Pay rent", "HITList's own marks are read all the same")
        XCTAssertEqual(allDay.priority, 1)
        XCTAssertEqual(allDay.project?.name, "Home")
        assertDue(allDay, day(2), hasTime: false)
        XCTAssertNil(allDay.reminderOffsetMinutes)
    }

    func testARepeat() throws {
        let tuesdays = Calendar.RecurrenceRule.weekly(calendar: calendar, weekdays: [.every(.tuesday)])
        let (bins, dialog) = try create(SiriRequest(title: "take out the bins", repeats: tuesdays))
        assertDue(bins, day(6), hasTime: false)
        XCTAssertEqual(bins.recurrenceRule, RecurrenceRule(frequency: .weekly, weekdays: [3]))
        XCTAssertTrue(dialog.hasSuffix(", every Tuesday."), dialog)

        // The date Siri counts from is not one of its days: the first that is.
        let from = try create(SiriRequest(title: "yoga", due: DateComponents(year: 2026, month: 11, day: 4, hour: 18), repeats: tuesdays)).task
        assertDue(from, day(6, hour: 18), hasTime: true)
        XCTAssertEqual(from.recurrenceRule?.time, .init(hour: 18, minute: 0))

        // Nine has gone by today.
        let meds = try create(SiriRequest(title: "take meds", repeats: .daily(calendar: calendar, hours: [9], minutes: [0]))).task
        assertDue(meds, day(1, hour: 9), hasTime: true)
        // The 31st stays the 31st.
        let rent = try create(SiriRequest(title: "rent", due: DateComponents(year: 2027, month: 1, day: 31), repeats: .monthly(calendar: calendar))).task
        XCTAssertEqual(rent.recurrenceRule?.anchorDay, 31)
    }

    /// Refused in words, never dropped: nothing at all is saved.
    func testWhatHITListCannotHoldIsRefused() throws {
        let until = Calendar.RecurrenceRule.daily(calendar: calendar, end: .afterOccurrences(5))
        refused(.noSuchRepeat(.ends)) { try self.create(SiriRequest(title: "stretch", repeats: until)) }
        refused(.noSuchRepeat(.withinADay)) { try self.create(SiriRequest(title: "drink water", repeats: .hourly(calendar: self.calendar))) }
        refused(.noSuchRepeat(.shape)) {
            try self.create(SiriRequest(title: "pay", repeats: .monthly(calendar: self.calendar, daysOfTheMonth: [1, 15])))
        }
        refused(.noSuchDate) { try self.create(SiriRequest(title: "party", due: DateComponents(year: 2027, month: 2, day: 30))) }
        refused(.place) { try self.create(SiriRequest(title: "buy milk", hasPlace: true)) }
        XCTAssertThrowsError(try create(SiriRequest(title: " "))) { XCTAssertEqual($0 as? IntentFailure, .emptyTitle) }
        XCTAssertThrowsError(try create(SiriRequest(title: "x", group: .group(UUID())))) { XCTAssertEqual($0 as? IntentFailure, .groupNotFound) }
        XCTAssertEqual(try all().count, 0)
        for refusal in [SiriRefusal.noSuchRepeat(.ends), .noSuchRepeat(.withinADay), .noSuchRepeat(.shape), .noSuchDate, .place] {
            XCTAssertTrue(String(localized: refusal.localizedStringResource).contains("nothing was saved"), "\(refusal)")
        }
    }

    func testANoteALinkALabelAndAFlag() throws {
        let link = try XCTUnwrap(URL(string: "https://example.com/a"))
        let (task, dialog) = try create(SiriRequest(title: "read this", note: " before Friday ", links: [link], labels: ["#Errands", "errands"],
                                                    isFlagged: true, hasPictures: true))
        XCTAssertEqual(task.notes, "before Friday\nhttps://example.com/a")
        XCTAssertEqual(task.labelList.map(\.name), ["Errands"])
        XCTAssertEqual(task.priority, 1)
        XCTAssertEqual(dialog, "Added ‘Read this’. HITList keeps words only, so the picture was left out.")
    }

    // MARK: A change

    private func change(_ task: TaskItem, _ said: SiriRequest) throws -> String {
        let dialog = try IntentActions.changeTask(task.id, said, in: context, now: now)
        XCTAssertFalse(context.hasChanges, "saved")
        return dialog
    }

    func testDoneAndOpenAgain() throws {
        let milk = try insert("Buy milk")
        XCTAssertEqual(try change(milk, SiriRequest(isCompleted: true)), "Completed ‘Buy milk’.")
        XCTAssertTrue(milk.isCompleted)
        refused(.alreadyDone("Buy milk")) { _ = try self.change(milk, SiriRequest(due: DateComponents(hour: 17))) }
        XCTAssertEqual(try change(milk, SiriRequest(isCompleted: false)), "‘Buy milk’ is open again.")
        XCTAssertFalse(milk.isCompleted)
        XCTAssertEqual(try change(milk, SiriRequest(isCompleted: false)), "‘Buy milk’ is still open.")
    }

    /// A day keeps the time there is, an hour the day.
    func testADateIsMovedAsInTheApp() throws {
        let call = try insert("Call Sam", due: day(1, hour: 9), hasTime: true)
        XCTAssertEqual(try change(call, SiriRequest(due: DateComponents(year: 2026, month: 11, day: 9))),
                       "Changed ‘Call Sam’: due \(IntentActions.spokenDue(day(5, hour: 9), hasTime: true, now: now)).")
        assertDue(call, day(5, hour: 9), hasTime: true)
        _ = try change(call, SiriRequest(due: DateComponents(hour: 14, minute: 30)))
        assertDue(call, day(5, hour: 14, minute: 30), hasTime: true)
        XCTAssertNil(call.reminderOffsetMinutes, "a task that is moved is not one to be reminded of")

        let daily = try insert("Stretch", due: day(0, hour: 11), hasTime: true, repeats: RecurrenceRule.daily.withTime(hour: 11, minute: 0))
        _ = try change(daily, SiriRequest(due: DateComponents(hour: 12)))
        XCTAssertEqual(daily.recurrenceRule?.time, .init(hour: 12, minute: 0), "its repeat goes with it")
    }

    func testARepeatOfATaskThatIsThere() throws {
        let coming = try insert("Pay rent", due: day(3))
        XCTAssertTrue(try change(coming, SiriRequest(repeats: .monthly(calendar: calendar))).hasSuffix(", every month."))
        assertDue(coming, day(3), hasTime: false)
        XCTAssertEqual(coming.recurrenceRule?.anchorDay, 7)

        let overdue = try insert("Water the ferns", due: day(-9))
        _ = try change(overdue, SiriRequest(repeats: .weekly(calendar: calendar, weekdays: [.every(.friday)])))
        assertDue(overdue, day(2), hasTime: false)

        let undated = try insert("Backup")
        _ = try change(undated, SiriRequest(repeats: .daily(calendar: calendar, hours: [20])))
        assertDue(undated, day(0, hour: 20), hasTime: true)
        refused(.noSuchRepeat(.withinADay)) { _ = try self.change(undated, SiriRequest(title: "Other", repeats: .hourly(calendar: self.calendar))) }
        XCTAssertEqual(undated.title, "Backup", "all of it or nothing")
    }

    /// There is no way back to words that are written over, or to a label that is gone: neither happens by voice.
    func testNothingIsWrittenOver() throws {
        let trip = try insert("Trip", labels: ["private", "travel"])
        trip.notes = "Passport"
        try context.save()
        _ = try change(trip, SiriRequest(note: "Bring ID", labels: ["summer"]))
        XCTAssertEqual(trip.notes, "Passport\nBring ID")
        XCTAssertEqual(trip.labelList.map(\.name), ["private", "summer", "travel"])
        _ = try change(trip, SiriRequest(note: "Passport\nBring ID\nand cash"))
        XCTAssertEqual(trip.notes, "Passport\nBring ID\nand cash", "the whole of it, handed back with more")
        refused(.labelsStay) { _ = try self.change(trip, SiriRequest(labels: ["travel"])) }
        XCTAssertEqual(trip.labelList.count, 3)
    }

    func testANewNameAGroupAndAFlag() throws {
        let home = try group("Home"), task = try insert("Buy milk")
        try TaskActions.addSubtask("Oat", to: task, in: context)
        XCTAssertEqual(try change(task, SiriRequest(title: "buy oat milk")), "It’s ‘Buy oat milk’ now.")
        XCTAssertEqual(try change(task, SiriRequest(isFlagged: true, group: .group(home.id))), "Changed ‘Buy oat milk’: in Home, priority 1.")
        XCTAssertEqual(task.project, home)
        XCTAssertEqual(task.subtasks?.first?.project, home, "its checklist goes with it")
        XCTAssertEqual(try change(task, SiriRequest(isFlagged: false, group: .inbox)), "Changed ‘Buy oat milk’: in Inbox, no priority.")
        XCTAssertNil(task.project)
        XCTAssertEqual(task.priority, 4)
        refused(.nothingToChange) { _ = try self.change(task, SiriRequest()) }
    }

    /// The Flipboard moves a switch by its flips alone.
    func testASwitchIsFlippedAndNotMoved() throws {
        let meds = try insert("Take meds", due: day(0), repeats: .daily, labels: [Flipboard.labelName])
        XCTAssertTrue(Flipboard.isMember(meds))
        refused(.switchKeepsItsDays("Take meds")) { _ = try self.change(meds, SiriRequest(due: DateComponents(day: 9))) }
        XCTAssertTrue(try change(meds, SiriRequest(isCompleted: true)).hasPrefix("Flipped ‘Take meds’."))
        assertDue(meds, day(1), hasTime: false)
    }

    // MARK: Which one is meant

    func testTheTaskThatIsMeant() throws {
        for title in ["Buy milk", "Buy milk and eggs", "Dentist"] { try insert(title) }
        let done = try insert("Call Sam"), old = try insert("Call Alex")
        (done.isCompleted, done.completedAt, old.isCompleted, old.completedAt) = (true, day(-1), true, day(-30))
        try context.save()
        func meant(_ words: String) throws -> [String] { try IntentActions.tasksMeant(by: words, in: context, now: now).map(\.title) }
        XCTAssertEqual(try meant("buy milk"), ["Buy milk"], "that very title: no question which")
        XCTAssertEqual(Set(try meant("milk")), ["Buy milk", "Buy milk and eggs"])
        XCTAssertEqual(try meant("the dentist"), ["Dentist"])
        XCTAssertEqual(try meant("call"), ["Call Sam"], "done yesterday, so it can be opened again; not one of last month")
        XCTAssertEqual(try meant("nothing like it"), [])
    }

    func testTheGroupThatIsMeant() throws {
        for name in ["Home", "Home office", "Reading list"] { _ = try group(name) }
        func meant(_ words: String) throws -> [String] {
            let found = try IntentActions.groupsMeant(by: words, in: context)
            return (found.inbox ? ["(Inbox)"] : []) + found.groups.map(\.name)
        }
        XCTAssertEqual(try meant("home"), ["Home"])
        XCTAssertEqual(try meant("my Home list"), ["Home"])
        XCTAssertEqual(try meant("reading list"), ["Reading list"])
        XCTAssertEqual(try meant("the inbox"), ["(Inbox)"])
        XCTAssertEqual(try meant("Garden"), [])
    }

    /// A save that fails: Siri says so, and the task is not there to be saved with the next one.
    func testWhatCannotBeSavedIsTakenBack() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Siri-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "HITList.store")
        let onDisk = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        let kept = TaskItem(title: "Kept")
        onDisk.mainContext.insert(kept)
        try onDisk.mainContext.save()
        // The file refuses every write from here on, as a full disk does.
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        for kind in ["insert", "update"] {
            let trigger = "create trigger no_\(kind) before \(kind) on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;"
            XCTAssertEqual(sqlite3_exec(db, trigger, nil, nil, nil), SQLITE_OK)
        }
        refused(.notSaved) { try IntentActions.createTask(SiriRequest(title: "buy milk"), in: onDisk.mainContext, now: self.now) }
        refused(.notSaved) { try IntentActions.changeTask(kept.id, SiriRequest(title: "Other"), in: onDisk.mainContext, now: self.now) }
        XCTAssertEqual(try onDisk.mainContext.fetch(FetchDescriptor<TaskItem>()).map(\.title), ["Kept"])
    }
}
