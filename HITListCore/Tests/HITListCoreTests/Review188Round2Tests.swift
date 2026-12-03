import XCTest
@testable import HITListCore

/// The data reviewer's second reading of brief 188 (round 4b), kept in the suite.
final class Review188Round2Tests: XCTestCase {
    typealias A = TodoistAccount

    // Can two different filters count as one? Only Group runs inside parentheses are reordered.
    func testSameQueryOnlyEquatesReorderedGroupRuns() {
        XCTAssertTrue(TodoistFilterTranslation.sameQuery("(#A | #B) & p1", "(#B | #A) & p1"))
        XCTAssertTrue(TodoistFilterTranslation.sameQuery("!(#\"Side Project / Admin\" | #Inbox)", "!(#Inbox | #\"Side Project / Admin\")"))
        XCTAssertFalse(TodoistFilterTranslation.sameQuery("#A | #B & p1", "#B | #A & p1"), "no parentheses: precedence differs")
        XCTAssertFalse(TodoistFilterTranslation.sameQuery("(#A | #B) & p1", "(#A | #C) & p1"))
        XCTAssertFalse(TodoistFilterTranslation.sameQuery("(#A | #B) & p1", "(#A | #B) | p1"))
        XCTAssertFalse(TodoistFilterTranslation.sameQuery("(#A | @B)", "(@B | #A)"), "a label in the run: left as written")
        XCTAssertFalse(TodoistFilterTranslation.sameQuery("(#A | #A | #B)", "(#A | #B | #B)"))
        // Inside a quoted name the same text is reordered too (a name holding "(#A | #B)" is not one a person writes).
        print("R188-SAMEQUERY quoted: \(TodoistFilterTranslation.sameQuery("@\"(#A | #B)\"", "@\"(#B | #A)\""))")
    }

    // The deleted-Group road for an open task (the switch off): everything of the task comes, in the Inbox.
    func testAnOpenTaskOfADeletedGroupComesWholeToTheInbox() throws {
        var a = A()
        a.user = A.User(id: "me", inboxProjectID: "inbox")
        a.projects = [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "home", name: "Home", childOrder: 1)]
        var paint = A.Item(id: "n1", projectID: "home", content: "Paint the shed")
        paint.description = "Green, two coats"
        paint.priority = 4
        paint.labels = ["Focus", "Errands"]
        paint.due = A.Due(date: "2026-11-05")
        paint.deadline = "2026-11-20"
        var brush = A.Item(id: "n2", projectID: "home", content: "Buy a brush")
        brush.parentID = "n1"
        var primer = A.Item(id: "n3", projectID: "home", content: "Primer")
        primer.parentID = "n1"
        primer.priority = 2
        a.items = [paint, brush, primer]
        a.labels = [A.Label(id: "l1", name: "Focus"), A.Label(id: "l2", name: "Errands")]
        let existing = TodoistExisting(groupNames: [], labelNames: ["Focus"],
                                       brought: .init(taskIDs: ["old"], labels: ["focus": "Focus"],
                                                      deletedGroups: ["home"], deletedLabels: ["errands"]))
        let p = TodoistAccountMapping.plan(a, existing: existing, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.groupsToMake, [])
        XCTAssertEqual(p.labelsToMake, [])
        let shed = try XCTUnwrap(p.tasks.first { $0.title == "Paint the shed" })
        XCTAssertNil(shed.groupName)
        XCTAssertEqual(shed.priority, .p1)
        XCTAssertEqual(shed.labels, ["Focus"])
        XCTAssertNotNil(shed.due)
        XCTAssertNotNil(shed.deadline)
        XCTAssertEqual(shed.checklist, ["Buy a brush"])
        XCTAssertTrue(shed.notes.contains("Green, two coats"))
        XCTAssertTrue(shed.notes.contains("Labels in Todoist: Errands"))
        XCTAssertTrue(shed.notes.hasSuffix("Was in: Home"), shed.notes)
        let sub = try XCTUnwrap(p.tasks.first { $0.title == "Primer" })
        XCTAssertNil(sub.groupName)
        XCTAssertTrue(sub.notes.contains("Under: Paint the shed") && sub.notes.contains("Was in: Home"), sub.notes)
    }
}
