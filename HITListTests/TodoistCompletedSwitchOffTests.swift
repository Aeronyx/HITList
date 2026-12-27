import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 188, rule 1: with **Bring completed tasks** off, the plan, the preview's words and the import are 0.9.21's
/// exactly. The bundled account is planned at a fixed moment in a fixed zone, and everything 0.9.21's plan and preview
/// hold is written out as text; the text was recorded on the tree before brief 188 changed anything
/// (`TodoistCompletedSwitchOffGolden`), and the plan made now must say the same, word for word.
@MainActor
final class TodoistCompletedSwitchOffTests: XCTestCase {
    static let now = Date(timeIntervalSince1970: 1_796_223_600) // 2026-12-02 15:00 UTC
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var container: ModelContainer!
    private var context: ModelContext!
    private var folder: URL!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-188-off-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        container = nil
        context = nil
    }

    private func account() throws -> TodoistAccount { try TodoistAccountFixture.account(now: Self.now, calendar: Self.calendar) }

    private func plan(sectionsAsLabels: Bool = true) throws -> TodoistPlan {
        let existing = try TodoistImporter.existing(in: context, ledgerURL: folder.appending(path: "ids.json"))
        return TodoistAccountMapping.plan(try account(), existing: existing, options: TodoistImportOptions(sectionsAsLabels: sectionsAsLabels),
                                          now: Self.now, calendar: Self.calendar)
    }

    private func check(_ text: String, _ golden: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        // On a difference, the whole text is printed between markers, so a recording can be taken from the log.
        if text != golden { print("GOLDEN-BEGIN \(name)\n\(text)\nGOLDEN-END \(name)") }
        XCTAssertEqual(text, golden, "the plan differs from 0.9.21's (\(name))", file: file, line: line)
    }

    func testRule1_TheFirstConnectionsPlanAndWordsAre0921s() throws {
        check(Self.dump(try plan()), TodoistCompletedSwitchOffGolden.first, "first")
    }

    func testRule1_WithSectionsInTheNotesThePlanIs0921s() throws {
        check(Self.dump(try plan(sectionsAsLabels: false)), TodoistCompletedSwitchOffGolden.sectionsInNotes, "sectionsInNotes")
    }

    /// George's own path: the account imported, then connected again (everything already here).
    func testRule1_TheSecondConnectionsPlanAndWordsAre0921s() async throws {
        let receiptURL = folder.appending(path: "receipt.json"), ledgerURL = folder.appending(path: "ids.json")
        _ = try await TodoistImporter.run(try plan(), in: context, now: Self.now, backup: { _ in }, receiptURL: receiptURL,
                                          ledgerURL: ledgerURL)
        check(Self.dump(try plan()), TodoistCompletedSwitchOffGolden.second, "second")
    }

    // MARK: The text

    /// The report's fields added since the recording, and the value each has when nothing it counts is there.
    static let addedAfter0921: [String: String] = ["groupsDeletedHere": "[]", "labelsDeletedHere": "[]",
                                                    "tasksInGroupsDeletedHere": "0", "tasksWithLabelsDeletedHere": "0",
                                                    "alreadyThereThen": "0", "alreadyThereThenTitles": "[]",
                                                    // Brief 218.
                                                    "alreadyThereThenLines": "0", "keptTitles": "[]", "keptOwn": "0"]

    static func dump(_ plan: TodoistPlan) -> String {
        var out: [String] = []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        iso.timeZone = TimeZone(identifier: "UTC")
        func d(_ date: Date?) -> String { date.map(iso.string(from:)) ?? "-" }
        func task(_ t: TodoistPlannedTask) -> String {
            [
                "#\(t.id) \(t.title)", "group=\(t.groupName ?? "-")", "labels=\(t.labels)", "p=\(t.priority.rawValue)",
                "due=\(d(t.due))", "time=\(t.hasDueTime)", "repeat=\(t.recurrence?.encoded ?? "-")", "deadline=\(d(t.deadline))",
                "notes=\(t.notes.debugDescription)", "checklist=\(t.checklist)", "unreadDate=\(t.unreadDate ?? "-")",
                "project=\(t.projectName)", "todoist=\(t.todoistID ?? "-")", "lines=\(t.checklistTodoistIDs)",
                "offset=\(t.reminderOffsetMinutes.map(String.init) ?? "-")", "remind=\(d(t.reminderDate))",
                "place=\(t.locationName ?? "-")", "unreadRepeat=\(t.unreadRepeat ?? "-")",
                "fromCompletion=\(t.repeatFromCompletion)", "end=\(t.repeatHasEnd)",
            ].joined(separator: " | ")
        }
        out.append("PROJECTS")
        for p in plan.projects {
            out.append("\(p.name) | \(p.destination) | \(p.taskCount) | \(p.colorHex ?? "-") | \(p.todoistID ?? "-") | \(p.depth)")
        }
        out.append("TASKS \(plan.taskCount)")
        out += plan.tasks.map(task)
        out.append("SKIPPED \(plan.skipped.count)")
        out += plan.skipped.map(task)
        out.append("LABELS TO MAKE \(plan.labelsToMake)")
        out.append("LABEL COLOURS \(plan.labelColors.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })")
        out.append("LABEL NAMES \(plan.labelTodoistNames.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })")
        out.append("COUNTS lines=\(plan.checklistLineCount) under=\(plan.subtasksAsTasks) headings=\(plan.headingCount) repeating=\(plan.repeatingCount) filtersHere=\(plan.filtersAlreadyHere) alreadyHere=\(plan.alreadyHereCount) deletedHere=\(plan.deletedHereCount) empty=\(plan.isEmpty) work=\(plan.hasWork)")
        out.append("GROUPS TO MAKE \(plan.groupsToMake)")
        out.append("FILTERS")
        out += plan.filters.map { "\($0.name) | \($0.query) | \($0.todoistQuery) | \($0.colorHex) | \($0.todoistID)" }
        out.append("FILTERS LEFT")
        out += plan.filtersLeft.map { "\($0.name) | \($0.query) | \($0.reason)" }
        out.append("REPORT")
        if let report = plan.account {
            for child in Mirror(reflecting: report).children {
                let line = "\(child.label ?? "?")=\(child.value)"
                // Fields brief 188 added after the recording (data review 2): left out only at the value 0.9.21 had,
                // nothing deleted here, so any other value is a difference from 0.9.21's plan.
                if let label = child.label, Self.addedAfter0921[label] == "\(child.value)" { continue }
                out.append(line)
            }
        }
        out.append("CHOICES")
        out += plan.choices
        out.append("NOTES")
        out += plan.accountNotes
        out.append("SAME TITLE \(plan.skippedByTitleLine ?? "-")")
        out.append("SECOND DEVICE \(plan.secondDeviceWarning ?? "-")")
        out.append("BUTTON \(TodoistImportCard.confirmTitle(plan))")
        out.append("LEFT BEHIND")
        out.append(plan.leftBehindText)
        return out.joined(separator: "\n")
    }
}
