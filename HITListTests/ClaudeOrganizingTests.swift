import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// save_lists and delete_lists (brief 222).
@MainActor
final class ClaudeOrganizingTests: XCTestCase {
    @discardableResult
    private func save(_ w: ClaudeToolsWorld, _ items: JSONValue...) -> ClaudeToolsWorld.Answer { w.call(ClaudeTools.saveLists, ["items": .array(items)]) }
    private func delete(_ w: ClaudeToolsWorld, _ items: JSONValue...) -> ClaudeToolsWorld.Answer { w.call(ClaudeTools.deleteLists, ["items": .array(items)]) }
    private func group(_ w: ClaudeToolsWorld, _ name: String) throws -> Project { try XCTUnwrap(w.handler.groups().first { $0.name == name }, name) }
    private func label(_ w: ClaudeToolsWorld, _ name: String) throws -> TaskLabel { try XCTUnwrap(w.handler.labels().first { $0.name == name }, name) }
    private func filters(_ w: ClaudeToolsWorld) throws -> [SavedFilter] { try w.context.fetch(FetchDescriptor<SavedFilter>(sortBy: [SortDescriptor(\.sortOrder)])) }
    private func id(_ id: UUID) -> JSONValue { .string(id.uuidString) }

    // MARK: Making

    func testEachKindIsMadeAsItsEditorMakesIt() throws {
        let w = ClaudeToolsWorld()
        let answer = save(w, ["kind": "group", "name": " Garden "], ["kind": "group", "name": "Trip", "color": "purple", "position": 1], ["kind": "label", "name": "@for later", "color": "#0000FF"],
                          ["kind": "filter", "name": "Late", "query": " overdue & !@waiting "], ["kind": "switchboard", "name": "Deep Clean", "cadence": "weekly", "reset_time": "6pm", "reset_day": "saturday"],
                          ["kind": "switchboard", "name": "Before Bed"])
        XCTAssertEqual(answer["saved"], 6, answer.text)
        XCTAssertEqual(try w.groups(), ["Trip", "Garden"])
        XCTAssertEqual(try group(w, "Garden").colorHex, HITColorDots.defaultPalette[0].hex, "the colour the editor would give the first")
        XCTAssertEqual(try group(w, "Trip").colorHex, "#B07CF5")
        XCTAssertEqual(try label(w, "for-later").colorHex, "#5E81F4", "the nearest of the palette")
        XCTAssertEqual(try filters(w).map(\.query), ["overdue & !@waiting"])
        XCTAssertEqual(try filters(w).first?.colorHex, SavedFilter(name: "", query: "").colorHex)
        let boards = try Flipboard.switchboards(in: w.context)
        XCTAssertEqual(boards.map(\.name), ["Deep Clean", "Before Bed"])
        XCTAssertEqual(boards[0].cadenceValue, .weekly)
        XCTAssertEqual(boards[0].resetMinutes, 18 * 60)
        XCTAssertEqual(boards[0].resetWeekday, 7)
        XCTAssertEqual(boards[1].resetMinutes, SwitchboardSchedule.defaultResetMinutes)
        XCTAssertEqual(answer.rows[1], ["result": "made", "kind": "group", "name": "Trip", "color": "purple", "position": 1, "id": id(try group(w, "Trip").id)], "as it is now")
        XCTAssertEqual(answer.rows[0]["position"], 2, "the last, once the other is first")
        XCTAssertEqual(answer.rows[3], ["result": "made", "kind": "filter", "name": "Late", "query": "overdue & !@waiting", "color": .string(ClaudeToolHandler.colorName(SavedFilter(name: "", query: "").colorHex)),
                                        "position": 1, "id": id(try XCTUnwrap(filters(w).first).id), "not_found": ["@waiting"]], "and that a name in it is on nothing")
        XCTAssertEqual(answer.rows[4], ["result": "made", "kind": "switchboard", "name": "Deep Clean", "cadence": "weekly", "reset_time": "18:00", "reset_day": "saturday", "position": 1,
                                        "id": id(try XCTUnwrap(Flipboard.switchboards(in: w.context).first).id)])
        XCTAssertEqual(answer.rows[2]["name"], "for-later", "as it is called now")
        XCTAssertEqual(w.logged.map(\.message), ["Claude saved 6 lists"])
        XCTAssertFalse("\(w.logged)".contains("Garden"))
        XCTAssertEqual(w.writes, 1)
        // What was made is there for the other tools.
        XCTAssertNil(w.add(["title": "Rake", "group": "garden", "labels": ["for later"]])["not_seen_before"])
        XCTAssertEqual(try w.task("Rake").labelList.map(\.name), ["for-later"])
    }

    func testWhatIsRefusedStopsNoOther() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Report", ["errand"], group: "Work")
        w.context.insert(SavedFilter(name: "Focus", query: "p1"))
        try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        try Flipboard.createSwitch(title: "Meds", rule: .daily, in: w.context, now: w.now)
        let bad: [(JSONValue, String)] = [
            (["kind": "group", "name": "work"], "Another Group is already called “work”."), (["kind": "label", "name": "Errand"], "Another label is already called “Errand”."),
            (["kind": "filter", "name": "focus", "query": "today"], "Another filter is already called “focus”."), (["kind": "switchboard", "name": "before bed"], "Another Switchboard is already called"),
            (["kind": "filter", "name": "Broken", "query": "today &"], "Expected a term after '&'"), (["kind": "group", "name": "Shared Tasks"], "Shared Tasks is HITList's own place"),
            (["kind": "group", "name": "inbox"], "The Inbox is not a Group"), (["kind": "group", "name": "Blue", "color": "navy"], "color is one of red, orange"),
            (["kind": "label", "name": "Flipboard"], "the Flipboard's own"), (["kind": "label", "name": "private"], "HITList goes by the label @private"),
            (["kind": "label", "name": "Cláude"], "HITList goes by the label @Cláude"), (["kind": "switchboard", "name": "X", "reset_day": "monday"], "with the cadence weekly"),
            (["kind": "switchboard", "name": "X", "reset_time": "later"], "reset_time is a time"), (["kind": "group", "id": id(UUID()), "name": "X"], "No Group with that id."),
            (["kind": "label", "id": id(try group(w, "Work").id), "name": "X"], "No label with that id."), (["kind": "label", "name": "@"], "A label needs a name."),
            (["name": "X"], "kind is one of"),
        ]
        let answer = w.call(ClaudeTools.saveLists, ["items": .array(bad.map(\.0) + [["kind": "group", "name": "Garden"]])])
        XCTAssertFalse(answer.isError)
        XCTAssertEqual(answer["saved"], 1)
        XCTAssertEqual(answer["failed"], .int(bad.count))
        for (index, (item, words)) in bad.enumerated() { XCTAssertTrue(answer.error(index).contains(words), "\(item): \(answer.error(index))") }
        XCTAssertEqual(try w.groups(), ["Work", "Garden"])
        XCTAssertEqual(try w.labels(), ["errand", "flipboard"])
        XCTAssertEqual(try filters(w).count, 1)
        XCTAssertTrue(w.call(ClaudeTools.saveLists, ["items": []]).isError)
        XCTAssertTrue(w.call(ClaudeTools.saveLists, ["lists": []]).text.contains("it takes items"))
    }

    // MARK: By name

    func testAListIsMeantByItsNameToo() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Report", ["errand"], group: "Work")
        try w.insert("Notes", ["private"], group: "Therapy")
        w.context.insert(SavedFilter(name: "Focus", query: "p1"))
        try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        try w.context.save()
        let answer = save(w, ["kind": "group", "id": "work", "name": "Job"], ["kind": "label", "id": "@errand", "color": "red"], ["kind": "filter", "id": "Focus", "query": "p1 | p2"],
                          ["kind": "switchboard", "id": "Before Bed", "reset_time": "5am"], ["kind": "group", "id": "Therapy", "name": "X"], ["kind": "group", "id": "Home", "name": "X"], ["kind": "group", "name": "Job"])
        XCTAssertEqual(answer["saved"], 4, answer.text)
        XCTAssertEqual(try w.groups(), ["Job", "Therapy"])
        // A hidden one is told as one that never was.
        XCTAssertEqual(answer.error(4), "No Group is called “Therapy”. get_overview gives those there are.")
        XCTAssertEqual(answer.error(5), "No Group is called “Home”. get_overview gives those there are.")
        XCTAssertEqual(answer.error(6), "Another Group is already called “Job”. To change that one, give its name or its id as id.")
        // Two of one name, as two devices can make them.
        w.context.insert(Project(name: "job"))
        try w.context.save()
        XCTAssertEqual(save(w, ["kind": "group", "id": "Job", "color": "red"]).error(), "More than one Group is called “Job”: give the id of the one that is meant.")
        XCTAssertEqual(delete(w, ["kind": "label", "id": "errand"], ["kind": "filter", "id": "focus"], ["kind": "switchboard", "id": "before bed"])["deleted"], 3)
    }

    /// A filter is no part of the Group it asks for: renamed, the Group has its filters follow; deleted, it is not found by them any more.
    func testTheFiltersThatAskForAnOldNameAreNamed() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Report", ["errand"], group: "Work")
        try w.insert("Notes", ["private"], group: "Therapy")
        for (index, (name, query)) in [("Soon", "#Work & 7 days"), ("All of them", "#W*"), ("Errands", "@errand | @home"), ("Mine", "#Work & @private"), ("Else", "p1")].enumerated() {
            w.context.insert(SavedFilter(name: name, query: query, sortOrder: index))
        }
        try w.context.save()
        let renamed = save(w, ["kind": "group", "id": "Work", "name": "Works"], ["kind": "label", "id": "errand", "name": "errands"], ["kind": "group", "name": "New"])
        XCTAssertEqual(renamed.rows.map { $0["filters_changed"] }, [["Soon"], ["Errands"], nil], "one with a wildcard still finds it, and a hidden one is not spoken of")
        XCTAssertEqual(renamed.rows.map { $0["filters_naming_it"] }, [nil, nil, nil], "none is left behind")
        XCTAssertEqual(try filters(w).map(\.query), ["#Works & 7 days", "#W*", "@errands | @home", "#Works & @private", "p1"], "the hidden one too")
        XCTAssertNil(save(w, ["kind": "group", "id": "Works", "color": "red"]).rows.first?["filters_changed"])
        // One that is given another query in the same call: `previous` has the one it had before, and all of them together put it back.
        let both = save(w, ["kind": "group", "id": "Works", "name": "Job"], ["kind": "filter", "id": "Soon", "query": "#Job & today"])
        XCTAssertEqual(both.rows.first?["filters_changed"], ["Soon"])
        XCTAssertEqual(both.rows.first?["filters_naming_it"], ["All of them"], "a wildcard finds what it finds")
        XCTAssertEqual(both.rows.last?["previous"], ["query": "#Works & 7 days"])
        save(w, ["kind": "group", "id": "Job", "name": "Works"], ["kind": "filter", "id": "Soon", "query": "#Works & 7 days"])
        XCTAssertEqual(try filters(w).map(\.query), ["#Works & 7 days", "#W*", "@errands | @home", "#Works & @private", "p1"])
        save(w, ["kind": "group", "id": "Works", "name": "Work"])
        XCTAssertEqual(delete(w, ["kind": "group", "id": "Work"]).rows.first?["filters_naming_it"], ["Soon", "All of them"])
        w.add(["title": "Again", "group": "Work"])
        XCTAssertEqual(delete(w, ["kind": "group", "id": "Work"], ["kind": "filter", "id": "Soon"]).rows.first?["filters_naming_it"], ["All of them"])
        XCTAssertNil(delete(w, ["kind": "filter", "id": "Else"]).rows.first?["filters_naming_it"])
    }

    /// Read as "both", "overdue, today" would be an empty list in the person's sidebar for good.
    func testAFilterWithACommaIsNotSaved() throws {
        let w = ClaudeToolsWorld()
        w.context.insert(SavedFilter(name: "Own", query: "today, p1"))
        try w.context.save()
        for item in [["kind": "filter", "name": "Late", "query": "overdue, today"], ["kind": "filter", "id": "Own", "query": "overdue,today"]] as [JSONValue] {
            XCTAssertTrue(save(w, item).error().hasPrefix("A comma means & (and) in a filter: write & or |. With | for or it is: overdue |"), "\(item)")
        }
        XCTAssertEqual(try filters(w).map(\.query), ["today, p1"])
        // One the person wrote so themselves is given back in words that are taken.
        let answer = save(w, ["kind": "filter", "id": "Own", "query": "p2"])
        XCTAssertEqual(answer.rows.first?["previous"], ["query": "today & p1"])
        XCTAssertFalse(save(w, ["kind": "filter", "id": "Own", "query": "today & p1"]).isError)
    }

    // MARK: Changing

    func testOnlyTheFieldsGivenChangeAndPreviousPutsThemBack() throws {
        let w = ClaudeToolsWorld()
        for name in ["Work", "Home", "Garden"] { try w.insert(name, group: name) }
        try w.insert("Milk", ["errand"])
        for (index, name) in ["Focus", "Late", "Waiting"].enumerated() { w.context.insert(SavedFilter(name: name, query: "p\(index + 1)", sortOrder: index)) }
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context), other = try Flipboard.createSwitchboard(name: "Deep Clean", cadence: .weekly, resetWeekday: 7, in: w.context)
        board.overdueBecomesTask = true
        try w.context.save()
        let home = try group(w, "Home"), errand = try label(w, "errand"), focus = try XCTUnwrap(filters(w).first)
        for (kind, item, fields) in [("group", home.id, ["name": "House"]), ("group", home.id, ["color": "red"]), ("group", home.id, ["position": 1]), ("group", home.id, ["name": "House", "color": "pink", "position": 3]),
                                     ("label", errand.id, ["name": "errands", "color": "teal"]), ("filter", focus.id, ["query": "p1 & today"]), ("filter", focus.id, ["position": 2, "name": "First"]),
                                     ("switchboard", board.id, ["name": "Evening", "cadence": "weekly", "reset_time": "22:30", "reset_day": "friday"]), ("switchboard", board.id, ["position": 2]),
                                     ("switchboard", other.id, ["cadence": "daily"])] as [(String, UUID, [String: JSONValue])] {
            func snapshot() throws -> Snapshot { try SnapshotBuilder.build(from: w.context, deviceName: "") }
            func state() throws -> [String] {
                let now = try snapshot()
                return now.projects.sorted { $0.sortOrder < $1.sortOrder }.map { "\($0.name) \($0.colorHex)" } + now.labels.map { "\($0.name) \($0.colorHex)" }.sorted()
                    + now.filters.sorted { $0.sortOrder < $1.sortOrder }.map { "\($0.name) \($0.query) \($0.colorHex)" }
                    + (now.switchboards ?? []).sorted { $0.sortOrder < $1.sortOrder }.map { "\($0.name) \($0.cadence) \($0.resetMinutes) \($0.cadence == "weekly" ? $0.resetWeekday : 0) \($0.overdueBecomesTask)" }
            }
            let before = try state()
            let answer = save(w, .object(fields.merging(["kind": .string(kind), "id": id(item)]) { $1 }))
            XCTAssertEqual(answer.rows.first?["result"], "changed", "\(fields): \(answer.text)")
            for (name, value) in fields where name != "reset_time" { XCTAssertEqual(answer.rows.first?[name], value, "\(fields): as it is now, \(answer.text)") }
            XCTAssertNotEqual(try state(), before, "\(fields)")
            let previous = try XCTUnwrap(answer.rows.first?["previous"]?.objectValue, "\(fields)")
            XCTAssertEqual(Set(previous.keys).subtracting(["reset_day"]), Set(fields.keys).subtracting(["reset_day"]), "\(fields): what was replaced, and no more")
            save(w, .object(previous.merging(["kind": .string(kind), "id": id(item)]) { $1 }))
            XCTAssertEqual(try state(), before, "\(fields), back with \(previous)")
            // Again as it is: nothing to change.
            let writes = w.writes, same = save(w, .object(previous.merging(["kind": .string(kind), "id": id(item)]) { $1 }))
            XCTAssertEqual(same.rows.first?["result"], "unchanged", "\(previous)")
            XCTAssertEqual(w.writes, writes)
        }
        XCTAssertEqual(try group(w, "Home").tasks?.count, 1, "its tasks are in it all the while")
        XCTAssertTrue(save(w, ["kind": "group", "id": id(home.id), "name": "Garden"]).error().contains("Another Group is already called “Garden”."))
        XCTAssertFalse(save(w, ["kind": "group", "id": id(home.id), "name": "HOME"]).isError, "its own name in capitals")
    }

    func testAPlaceIsAmongThoseThereAre() throws {
        let w = ClaudeToolsWorld()
        for name in ["A", "B", "C", "D"] { try w.insert(name, group: name) }
        for (name, position, order) in [("D", 1, "DABC"), ("D", 99, "ABCD"), ("A", 3, "BCAD"), ("A", 3, "BCAD"), ("B", 4, "CADB"), ("B", 2, "CBAD")] {
            _ = save(w, ["kind": "group", "id": id(try group(w, name).id), "position": .int(position)])
            XCTAssertEqual(try w.groups().joined(), order, "\(name) to \(position)")
            XCTAssertEqual(try w.handler.groups().map(\.sortOrder), [0, 1, 2, 3])
        }
    }

    /// "Sort my Groups alphabetically", and "undo that": places given in one call are places, in whatever order they come, and
    /// what each replaced puts the old order back. Hidden Groups between them keep their own places and are not written to.
    func testPlacesInOneCallAreGivenOutTogetherAndPutBack() throws {
        var random = TaskActions.SeedRandom(seed: 222)
        func shuffled<T>(_ items: [T]) -> [T] { items.map { ($0, random.next(1_000_000)) }.sorted { $0.1 < $1.1 }.map(\.0) }
        for round in 0..<60 {
            let w = ClaudeToolsWorld(), names = ["A", "B", "C", "D", "E", "F"]
            for (index, name) in names.enumerated() {
                try w.insert(name, group: name)
                if index % 2 == 0 { try w.insert("Secret \(name)", ["private"], group: "Hidden \(name)") }
            }
            let hidden = try w.handler.groups().filter { $0.name.hasPrefix("Hidden") }
            func seen() throws -> [String] { try w.handler.groups().map(\.name).filter { !$0.hasPrefix("Hidden") } }
            func secrets() -> [String] { hidden.map { "\($0.name) \($0.sortOrder) \($0.updatedAt)" } }
            // From an order of any kind, not of the names.
            let start = shuffled(names)
            _ = w.call(ClaudeTools.saveLists, ["items": .array(try start.enumerated().map { ["kind": "group", "id": id(try group(w, $1).id), "position": .int($0 + 1)] })])
            XCTAssertEqual(try seen(), start)
            let secretsBefore = secrets()

            let chosen = Array(shuffled(names).prefix(1 + random.next(6))), places = shuffled(Array(1...6))
            let moves = zip(chosen, places).map { ($0, $1) }
            let answer = w.call(ClaudeTools.saveLists, ["items": .array(try moves.map { ["kind": "group", "id": id(try group(w, $0.0).id), "position": .int($0.1)] })])
            let after = try seen(), what = "round \(round): \(start) with \(moves): \(answer.text)"
            for (index, (name, position)) in moves.enumerated() {
                XCTAssertEqual(after.firstIndex(of: name), position - 1, what)
                XCTAssertEqual(answer.rows[index]["position"], .int(position), what)
                XCTAssertEqual(answer.rows[index]["previous"]?["position"], after == start ? nil : .int(try XCTUnwrap(start.firstIndex(of: name)) + 1), what)
                XCTAssertEqual(answer.rows[index]["result"], after == start ? "unchanged" : "changed", what)
            }
            XCTAssertEqual(after.filter { !chosen.contains($0) }, start.filter { !chosen.contains($0) }, "the others keep their order: \(what)")
            // Back, in any order again.
            let back = shuffled(answer.rows).compactMap { row -> JSONValue? in row["previous"].map { ["kind": "group", "id": row["id"] ?? .null, "position": $0["position"] ?? .null] } }
            if !back.isEmpty { XCTAssertFalse(w.call(ClaudeTools.saveLists, ["items": .array(back)]).isError) }
            XCTAssertEqual(try seen(), start, "back: \(what)")
            XCTAssertEqual(secrets(), secretsBefore, "what is hidden stays where it was")
        }
    }

    func testListsMadeAtOnePlaceStandInTheOrderTheyCame() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Report", group: "Work")
        let answer = save(w, ["kind": "group", "name": "One", "position": 1], ["kind": "group", "name": "Two", "position": 1], ["kind": "group", "name": "Three"], ["kind": "group", "name": "Four", "position": 40],
                          ["kind": "switchboard", "name": "Morning"], ["kind": "switchboard", "name": "Dawn", "position": 1], ["kind": "filter", "name": "Late", "query": "overdue"])
        XCTAssertEqual(try w.groups(), ["One", "Two", "Work", "Three", "Four"])
        XCTAssertEqual(answer.rows.map { $0["position"] }, [1, 2, 4, 5, 2, 1, 1], "as they stand when the call is done")
        XCTAssertEqual(try Flipboard.switchboards(in: w.context).map(\.name), ["Dawn", "Morning"])
        XCTAssertTrue(answer.rows.allSatisfy { $0["result"] == "made" && $0["previous"] == nil })
        // One list named twice in a call: both answers have it as it is.
        let work = try group(w, "Work"), twice = save(w, ["kind": "group", "id": id(work.id), "name": "Job"], ["kind": "group", "id": id(work.id), "color": "pink", "position": 1])
        XCTAssertEqual(twice.rows.map { $0["name"] }, ["Job", "Job"])
        XCTAssertEqual(twice.rows.map { $0["position"] }, [1, 1])
        let names = save(w, ["kind": "group", "id": id(work.id), "name": "A"], ["kind": "group", "id": id(work.id), "name": "B"])
        XCTAssertEqual(names.rows.map { $0["previous"] }, [["name": "Job"], nil], "what it was before the call, once")
        XCTAssertEqual(names.rows.map { $0["result"] }, ["changed", "changed"])
        save(w, ["kind": "group", "id": id(work.id), "name": "Job"])
        XCTAssertEqual(twice.rows[1]["previous"]?["position"], 3)
        // A deleted one says where it was.
        XCTAssertEqual(delete(w, ["kind": "group", "id": id(try group(w, "Two").id)], ["kind": "group", "id": id(try group(w, "Four").id)]).rows.map { $0["position"] }, [3, 5])
    }

    func testTheFlipboardsLabelAndTheRulesAreNotTouched() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let w = ClaudeToolsWorld(mode)
            try w.insert("Seen", ["claude", "home"])
            try w.insert("Meds", ["flipboard", "claude"], due: w.day(0), repeats: .daily)
            let shared = try label(w, "claude"), flipboard = try label(w, "flipboard"), home = try label(w, "home")
            for item in [shared, flipboard] {
                for answer in [save(w, ["kind": "label", "id": id(item.id), "name": "other"]), save(w, ["kind": "label", "id": id(item.id), "color": "red"]), delete(w, ["kind": "label", "id": id(item.id)])] {
                    XCTAssertTrue(answer.isError, answer.text)
                }
            }
            // No other label becomes one of them: hidden tasks that have it would be Claude's to see.
            for name in ["claude", "Claude ", "cláude", "@CLAUDE", "private", "flipboard"] {
                XCTAssertTrue(save(w, ["kind": "label", "id": id(home.id), "name": .string(name)]).isError, name)
            }
            XCTAssertEqual(try w.labels(), ["claude", "flipboard", "home"])
        }
    }

    func testColours() throws {
        XCTAssertEqual(ClaudeTools.colors, Color.palette.map { $0.name.lowercased() }, "the app's palette, as the tool tells it")
        for (given, name) in [("Red", "red"), ("grey", "gray"), ("#5e81f4", "blue"), ("F00", "red"), ("#00FF00", "green"), ("#808080", "gray"), ("  #FFFF00", "yellow")] {
            XCTAssertEqual(ClaudeToolHandler.colorName(try ClaudeToolHandler.colorHex(given)), name, given)
        }
        for given in ["navy", "#12345", "#GGGGGG", ""] { XCTAssertThrowsError(try ClaudeToolHandler.colorHex(given), given) }
        XCTAssertEqual(ClaudeToolHandler.colorName("#123456"), "#123456")
    }

    // MARK: Deleting

    func testADeletedGroupsTasksGoToTheInbox() throws {
        let w = ClaudeToolsWorld()
        let report = try w.insert("Report", ["errand"], group: "Work"), sub = try w.insert("Draft", under: report), old = try w.insert("Old", group: "Work", doneAt: w.day(-2))
        let work = try group(w, "Work"), errand = try label(w, "errand")
        w.context.insert(SavedFilter(name: "Focus", query: "p1"))
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context), meds = try Flipboard.createSwitch(title: "Meds", rule: .daily, board: board, in: w.context, now: w.now)
        let focus = try XCTUnwrap(filters(w).first)
        let answer = delete(w, ["kind": "group", "id": id(work.id)], ["kind": "label", "id": id(errand.id)], ["kind": "filter", "id": id(focus.id)], ["kind": "switchboard", "id": id(board.id)],
                            ["kind": "group", "id": id(work.id)], ["kind": "group", "id": "Work"])
        XCTAssertEqual(answer["deleted"], 4, answer.text)
        XCTAssertEqual(answer["failed"], 2)
        XCTAssertEqual(answer.rows[0], ["result": "deleted", "kind": "group", "name": "Work", "color": .string(ClaudeToolHandler.colorName(HITColorDots.defaultPalette[0].hex)), "position": 1,
                                        "tasks_now_in_the_inbox": ["open": 1, "completed": 1], "open_task_ids": [id(report.id)], "id": answer.rows[0]["id"] ?? .null], answer.text)
        XCTAssertEqual(answer.rows[1]["tasks_it_came_off"], ["open": 1])
        XCTAssertEqual(answer.rows[2]["query"], "p1")
        XCTAssertEqual(answer.rows[3]["switches_still_on_the_flipboard"], ["open": 1])
        XCTAssertEqual(answer.rows[3]["reset_time"], "04:00")
        XCTAssertEqual(answer.error(4), "No Group with that id. get_overview gives those there are.")
        XCTAssertEqual(try w.titles(), ["Draft", "Meds", "Old", "Report"], "no task is deleted")
        for task in [report, sub, old] { XCTAssertNil(task.project) }
        XCTAssertEqual(report.labelList, [])
        XCTAssertTrue(Flipboard.isMember(meds))
        XCTAssertNil(meds.switchboard)
        XCTAssertEqual(try w.groups(), [])
        XCTAssertEqual(w.logged.last?.message, "Claude deleted 4 lists")
        // Made again with what the answer says.
        let again = save(w, ["kind": "group", "name": answer.rows[0]["name"] ?? .null, "color": answer.rows[0]["color"] ?? .null])
        XCTAssertEqual(again["saved"], 1)
        w.call(ClaudeTools.updateTasks, ["tasks": .array((answer.rows[0]["open_task_ids"]?.arrayValue ?? []).map { ["id": $0, "group": "Work"] })])
        XCTAssertEqual(report.project?.name, "Work")
        XCTAssertEqual(sub.project?.name, "Work")
    }
}
