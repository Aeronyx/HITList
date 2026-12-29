import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Review 218: histories nobody would think of. A made-up Todoist lives its own life, HITList is lived in beside it, Import
/// and Undo are pressed on 0.9.21, 0.9.23 (their own code, `Review218OldVersions.swift`) and the code under review in that
/// order, some die part way; then George's own steps: Undo until the row is gone, Import. Checked after every step (his own
/// rows are never touched; what he deleted stays away while its import is here; the orange line's numbers, counted another
/// way) and at the end (every task open in Todoist is open here once, and none that is not, but for what Undo kept).
///
/// It passes. What it finds and lets pass is printed with "known": what Undo kept for a line of his, and sub-tasks whose task
/// matched his by title; the preview says both, and that is checked too: before every import, whatever is open in Todoist,
/// open nowhere here and not coming is counted on the card (`checkSaid`). (The ticked stand-in, the checklist line that hid
/// a task and one of his standing in for two were known here once; they are held now.) `TEST_RUNNER_R218_HISTORIES` and
/// `TEST_RUNNER_R218_SEED` choose how many and from where; `TEST_RUNNER_R218_LAST=0.9.23` presses the last steps on 0.9.23,
/// where it must fail (the control).
struct Seeded218: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state &* 0x2545_F491_4F6C_DD1D
    }
    mutating func chance(_ percent: Int) -> Bool { Int(next() >> 33) % 100 < percent }
    mutating func pick<T>(_ list: [T]) -> T? { list.isEmpty ? nil : list[Int(next() >> 33) % list.count] }
    mutating func below(_ n: Int) -> Int { Int(next() >> 33) % max(1, n) }
}

@MainActor
final class Review218FuzzTests: XCTestCase {
    /// How many histories, and from which seed.
    private var histories: Int { Int(ProcessInfo.processInfo.environment["R218_HISTORIES"] ?? "") ?? TestDepth.of(15, whole: 60) }
    private var lastVersion: Lab218.Version { ProcessInfo.processInfo.environment["R218_LAST"].flatMap(Lab218.Version.init(rawValue:)) ?? .current }
    private var firstSeed: Int { Int(ProcessInfo.processInfo.environment["R218_SEED"] ?? "") ?? 1 }

    /// The Todoist side: an account and its completed tasks, changed as a person changes them.
    struct World {
        var account = Small218.account([])
        var completed: [TodoistCompletedEntry] = []
        var nextID = 0
        let titles = ["Laundry", "Call Mom", "Milk", "Groceries", "Plan", "Report", "Haircut", "Water plants"]
        let names = ["Home", "Work", "Garden", "home", "Errands"]

        mutating func id(_ kind: String) -> String { nextID += 1; return "\(kind)\(nextID)" }
        var live: [Int] { account.items.indices.filter { !account.items[$0].isDeleted && !account.items[$0].checked } }

        mutating func addProject(_ rng: inout Seeded218) {
            account.projects.append(.init(id: id("p"), name: rng.pick(names)!, color: "blue", childOrder: account.projects.count))
        }
        mutating func addItem(_ rng: inout Seeded218, at moment: Date, unique: Bool) {
            let project = rng.pick(account.projects.filter { !$0.isArchived && !$0.isDeleted })!.id
            let id = id("t")
            let title = unique ? "\(rng.pick(titles)!) \(id)" : rng.pick(titles)!
            var item = Small218.item(id, title, in: project, added: moment, order: nextID)
            if rng.chance(30) { item.due = .init(date: MadeUpTodoist.day(rng.below(20), from: moment)) }
            if rng.chance(20) { item.labels = [rng.pick(["Focus", "waiting", "flipboard"])!] }
            if rng.chance(35), let parent = rng.pick(live.map { account.items[$0] }.filter { $0.parentID == nil }) {
                item.parentID = parent.id
                item.projectID = parent.projectID
                item.sectionID = parent.sectionID
            }
            account.items.append(item)
        }
        mutating func live(_ rng: inout Seeded218, at moment: Date, unique: Bool) {
            let kind = rng.below(100)
            if kind < 35 { addItem(&rng, at: moment, unique: unique); return }
            if kind < 40 { addProject(&rng); return }
            guard let i = rng.pick(live) else { return }
            switch kind {
            case ..<60: complete(i, at: moment)
            case ..<68: account.items[i].isDeleted = true
            case ..<76: account.items[i].content += " (renamed)"
            case ..<82: account.items[i].due = .init(date: MadeUpTodoist.day(rng.below(30), from: moment))
            case ..<88:
                let project = rng.pick(account.projects.filter { !$0.isArchived && !$0.isDeleted })!.id
                let id = account.items[i].id
                account.items[i].projectID = project
                account.items[i].parentID = nil
                for k in account.items.indices where account.items[k].parentID == id { account.items[k].projectID = project }
            case ..<94:
                // Completed, and made again under the same title.
                let item = account.items[i]
                complete(i, at: moment)
                var again = Small218.item(id("t"), item.content, in: item.projectID ?? "inbox", added: moment, order: nextID)
                again.due = item.due
                account.items.append(again)
            default:
                let live = account.projects.indices.filter { account.projects[$0].id != "inbox" && !account.projects[$0].isArchived && !account.projects[$0].isDeleted }
                guard let p = rng.pick(live) else { return }
                if rng.chance(50) { account.projects[p].name = rng.pick(names)! + " \(nextID)" } else {
                    account.projects[p].isArchived = true
                    account.archivedProjects[account.projects[p].id] = account.projects[p].name
                    let gone = account.projects[p].id
                    account.items.removeAll { $0.projectID == gone }
                }
            }
        }
        mutating func complete(_ i: Int, at day: Date) {
            let item = account.items[i]
            nextID += 1
            let moment = day.addingTimeInterval(Double(nextID) * 60 + 7)
            for k in account.items.indices where account.items[k].parentID == item.id && !account.items[k].checked && !account.items[k].isDeleted {
                account.items[k].checked = true
                completed.append(Small218.done(account.items[k], at: moment))
            }
            account.items[i].checked = true
            completed.append(Small218.done(account.items[i], at: moment))
        }
        /// As the sync endpoint answers: completed and deleted ones left out.
        var answer: TodoistAccount {
            var a = account
            a.items = account.items.filter { !$0.checked && !$0.isDeleted }
            return a
        }
        var listing: TodoistCompletedListing { Small218.listing(completed) }
    }

    /// What went wrong in one history, by kind.
    struct Finding: Hashable, CustomStringConvertible {
        var kind: String
        var seed: Int
        var what: String
        var description: String { "\(kind) [seed \(seed)] \(what)" }
    }

    func testHistories() async throws {
        var findings: [Finding] = []
        var counted: [String: Int] = [:]
        for seed in firstSeed..<(firstSeed + histories) {
            for finding in try await history(seed) {
                findings.append(finding)
                counted[finding.kind, default: 0] += 1
            }
        }
        for (kind, n) in counted.sorted(by: { $0.key < $1.key }) {
            print("218-FUZZ \(kind): \(n) in \(histories) histories")
            for finding in findings.filter({ $0.kind == kind }).prefix(4) { print("218-FUZZ   \(finding)") }
        }
        print("218-FUZZ done: \(histories) histories, \(findings.count) findings")
        XCTAssertEqual(findings.filter { !$0.kind.contains("known") && !$0.kind.hasPrefix("after a crash") }.count, 0)
    }

    private func history(_ seed: Int) async throws -> [Finding] {
        var rng = Seeded218(seed)
        let now = Date()
        let lab = try Lab218(now: now)
        deletedByHand = [:]
        knownLines = [:]
        var died = false
        defer { lab.clean() }
        var out: [Finding] = []
        var log: [String] = []
        // Half of the histories have titles all their own, so that a miss there is never one of the title rule's.
        let unique = rng.chance(50)
        func found(_ kind: String, _ what: String) {
            out.append(Finding(kind: (died ? "after a crash, " : "") + kind, seed: seed, what: what + " | " + log.joined(separator: " > ")))
        }

        var day = now.addingTimeInterval(-30 * 86_400)
        var world = World()
        for _ in 0..<(2 + rng.below(3)) { world.addProject(&rng) }
        for _ in 0..<(6 + rng.below(14)) { world.addItem(&rng, at: day.addingTimeInterval(-Double(rng.below(200)) * 86_400), unique: unique) }
        // His own from before.
        for _ in 0..<rng.below(4) {
            let group = rng.chance(60) ? try lab.group(rng.pick(world.names)!) ?? lab.ownGroup(rng.pick(world.names)!) : nil
            try lab.own(unique ? "Mine \(rng.below(1000))" : rng.pick(world.titles)!, in: group)
        }

        var version = Lab218.Version.v0921
        /// Runs that are here to be undone, by whether they are of the API: all of them are.
        for step in 0..<(3 + rng.below(6)) {
            if version == .v0921, step > 0, rng.chance(50) { version = .v0923 } else if version == .v0923, rng.chance(40) { version = .current }
            day = min(now.addingTimeInterval(-3_600), day.addingTimeInterval(Double(1 + rng.below(5)) * 86_400))
            let ownBefore = try own(lab)
            switch rng.below(100) {
            case ..<55:
                let withCompleted = version != .v0921 && rng.chance(40)
                if version == .current, rng.chance(15) {
                    let death: Lab218.Death = rng.chance(50) ? .beforeTheStoreSaved : .beforeTheRecordWasWritten
                    if try lab.plan(world.answer, on: version, at: day).hasWork {
                        log.append("import dies \(death)")
                        died = true
                        // (No bookkeeping for a run that died: its rows are told by the receipt.)
                        try await die(lab, world.answer, death, at: day)
                    }
                } else {
                    let runsHere = Set(TodoistImporter.loadReceipts(at: lab.receiptURL).compactMap(\.runID))
                    let plan = try await lab.bring(world.answer, on: version, completed: withCompleted ? world.listing : nil, at: day)
                    if version == .current {
                        for task in plan.tasks where task.todoistID.flatMap({ deletedByHand[$0] }).map(runsHere.contains) == true {
                            found("DELETED HERE, BROUGHT AGAIN", task.title)
                        }
                    }
                    log.append("import \(version.rawValue)\(withCompleted ? " +completed" : "") (\(plan.taskCount)+\(plan.completed.count))")
                }
            case ..<80:
                if version == .current, rng.chance(20), TodoistImporter.loadReceipt(at: lab.receiptURL) != nil {
                    log.append("undo dies")
                    try lab.undoAndDieAfterTheRemoval()
                } else if try lab.undo(on: version) { log.append("undo \(version.rawValue)") }
            default: break
            }
            let ownAfter = try own(lab)
            if ownBefore != ownAfter { found("HIS OWN CHANGED", "\(ownBefore.filter { ownAfter[$0.key] != $0.value }.values.sorted())") }
            if !died { try checkLine(lab, world.answer, found) }
            try checkSaid(lab, world.answer, found)
            for _ in 0..<rng.below(8) { world.live(&rng, at: day, unique: unique) }
            try live(lab, &rng, at: day, world: world, unique: unique)
        }

        // George's steps.
        log.append("|| all undone")
        var undos = 0
        let ownBefore = try own(lab)
        while try lab.undo(on: lastVersion) { undos += 1; if undos > 40 { found("UNDO NEVER ENDS", ""); break } }
        let kept = try lab.top().filter { lab.cameFrom[$0.id] != nil }
        try checkSaid(lab, world.answer, found)
        let tiedBefore = TodoistImportLedger.load(at: lab.ledgerURL).tasks.compactMapValues(\.id)
        let withCompleted = rng.chance(50)
        let before = try lab.plan(world.answer, on: lastVersion, completed: withCompleted ? world.listing : nil)
        let plan = try await lab.bring(world.answer, on: lastVersion, completed: withCompleted ? world.listing : nil)
        log.append("import\(withCompleted ? " +completed" : "") (\(plan.taskCount)+\(plan.completed.count)), kept \(kept.map(\.title))")
        XCTAssertEqual(before, plan)
        let ownAfter = try own(lab)
        if ownBefore != ownAfter { found("HIS OWN CHANGED at the end", "\(ownBefore.filter { ownAfter[$0.key] != $0.value }.values.sorted())") }

        // What an empty store would get.
        let truth = TodoistAccountMapping.plan(world.answer, existing: TodoistExisting(), now: now)
        let rows = try lab.top()
        let here = Dictionary(grouping: rows, by: { lab.cameFrom[$0.id] ?? "" })
        let ledger = TodoistImportLedger.load(at: lab.ledgerURL)
        var usedOwn = Set<UUID>()
        for task in truth.tasks {
            let id = task.todoistID!
            let mine = here[id] ?? []
            // (A ticked one Undo kept for a line of his is his record: Todoist's open one beside it is not a second.)
            if mine.filter({ !$0.isCompleted }).count > 1 {
                // Twice is one the record still tied to this task, and a second beside it. Not one that stands for another
                // task of the same title now (0.9.23 could tie two to it: two there, two here); nor one Undo kept, ticked
                // when an import came, so untied, and opened again by him since.
                let tied = tiedBefore[id].flatMap { row in mine.first { $0.id == row && !$0.isCompleted } }
                let forAnother = tied.map { row in truth.tasks.contains { $0.todoistID != id && ledger.tasks[$0.todoistID!]?.id == row.id } } ?? false
                found(tied == nil || forAnother ? "known: beside one that stood for another, or that he ticked and opened again" : "TWICE", "\(task.title) ×\(mine.count)")
            }
            if mine.contains(where: { !$0.isCompleted }) { continue }
            func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            // One of his (or a kept one) stands in for it: open, the same title and Group, and not already for another.
            if let stand = rows.first(where: { !$0.isCompleted && key($0.title) == key(task.title) && !usedOwn.contains($0.id)
                && ledger.tasks[id]?.id == $0.id }) {
                usedOwn.insert(stand.id)
                if !task.checklist.isEmpty, (stand.subtasks ?? []).isEmpty { found("known: lines of a task that matched his by title are left", "\(task.title): \(task.checklist)") }
                continue
            }
            let place = ledger.tasks[id].flatMap(\.id)
            let row = try (place ?? plan.titleMatches[id].flatMap(UUID.init(uuidString:))).flatMap { p in try lab.tasks().first { $0.id == p } }
            // Nothing else to import, so no run wrote the match down: his open one of the same title and Group is here.
            if !plan.hasWork, let row, row.parent == nil, !row.isCompleted, usedOwn.insert(row.id).inserted { continue }
            if let row, row.isCompleted { found("OPEN IN TODOIST, ITS STAND-IN HERE IS TICKED", "\(task.title) (\(lab.cameFrom[row.id] == nil ? "his own" : "kept by Undo"))"); continue }
            if let row, row.parent != nil { found("A CHECKLIST LINE HIDES A TASK", "\(task.title)"); continue }
            if let row, usedOwn.contains(row.id) { found("ONE OF HIS STANDS IN FOR TWO OF TODOIST'S", "\(task.title)"); continue }
            if let row, lab.cameFrom[row.id] != nil { found("known: kept by Undo, as it was", "\(task.title) / \(row.title)"); continue }
            if let row, plan.account?.keptTitles.contains(row.title) == true { found("known, and named: his own, renamed or moved since", "\(task.title) / \(row.title)"); continue }
            if let row { found("HIS OWN, RENAMED OR MOVED SINCE, HIDES A TASK", "\(task.title) / \(row.title)"); continue }
            found("MISSING", "\(task.title) id \(id); held \(plan.account?.alreadyThereThenTitles ?? []); deleted \(plan.deletedHereCount); skipped \(plan.skipped.map(\.title))")
        }
        // Every completion, once; where a completion's task was kept by Undo, or matched, it may be told as here.
        if withCompleted {
            let want = TodoistAccountMapping.plan(world.answer, existing: TodoistExisting(), now: now, completed: world.listing)
            var got: [String: Int] = [:]
            for row in rows where row.isCompleted { if let key = lab.cameFrom[row.id] { got[key, default: 0] += 1 } }
            for done in want.completed {
                let key = done.completionKeys[0], id = done.completionKeys.last!
                switch got[key] ?? 0 {
                case 1: break
                case 0:
                    if ledger.tasks[id] != nil || ledger.completions[key] != nil { found("known: completed in Todoist, its stand-in here is as he left it", done.title) }
                    else { found("COMPLETED MISSING", "\(done.title) \(key)") }
                default: found("COMPLETED TWICE", done.title)
                }
            }
        }
        // Each task brought now is in the Group its project has here, and as Todoist has it.
        let wanted = Dictionary(uniqueKeysWithValues: truth.tasks.map { ($0.todoistID!, $0) })
        for task in plan.tasks {
            guard let id = task.todoistID, let want = wanted[id] else {
                // A sub-task whose parent was here already: a task of its own, "Under: …".
                if truth.tasks.contains(where: { $0.checklistTodoistIDs.contains(task.todoistID ?? "") }) { found("known: lines come apart (their parent was here)", task.title) }
                else { found("BROUGHT, NOT OPEN THERE", task.title) }
                continue
            }
            if task.title != want.title || task.due != want.due || (task.groupName == nil) != (want.groupName == nil) {
                found("NOT AS TODOIST HAS IT", "\(task.title) \(task.groupName ?? "Inbox") / \(want.title) \(want.groupName ?? "Inbox")")
            }
            if task.checklist != want.checklist { found("known: lines come apart (their parent was here)", "\(task.title) \(task.checklist) / \(want.checklist)") }
        }
        // Open here that came from Todoist and is not open there: only what Undo kept.
        let openThere = TodoistAccountMapping.openItemIDs(in: world.answer) ?? []
        for row in rows where !row.isCompleted {
            guard let id = lab.cameFrom[row.id], !openThere.contains(id), !kept.contains(where: { $0.id == row.id }) else { continue }
            found("OPEN HERE, GONE THERE", row.title)
        }
        return out
    }

    /// The run that dies has its rows told by the receipt it wrote (its tasks in the plan's order).
    private func die(_ lab: Lab218, _ account: TodoistAccount, _ death: Lab218.Death, at moment: Date) async throws {
        let plan = try lab.plan(account, at: moment)
        var left: Lab218.Files?
        do {
            _ = try await TodoistImporter.run(plan, in: lab.context, now: moment, backup: { _ in }, receiptURL: lab.receiptURL, ledgerURL: lab.ledgerURL,
                                              save: { context in
                                                  if death == .beforeTheRecordWasWritten { try context.save() }
                                                  left = lab.files()
                                                  throw Lab218.Died()
                                              })
        } catch {}
        guard let left else { return }
        try lab.putBack(left)
        for (id, planned) in zip(TodoistImporter.loadReceipt(at: lab.receiptURL)?.taskIDs ?? [], plan.tasks) { lab.cameFrom[id] = planned.todoistID }
    }

    /// His own rows: every task no import made, with its Group and labels, in words.
    private func own(_ lab: Lab218) throws -> [UUID: String] {
        let lines = Set(TodoistImporter.loadReceipts(at: lab.receiptURL).flatMap(\.checklistIDs)).union(knownLines[ObjectIdentifier(lab)] ?? [])
        knownLines[ObjectIdentifier(lab)] = lines
        return Dictionary(uniqueKeysWithValues: try lab.tasks().filter { lab.cameFrom[$0.id] == nil && !lines.contains($0.id) }.map { ($0.id, lab.words($0)) })
    }
    private var knownLines: [ObjectIdentifier: Set<UUID>] = [:]
    /// Todoist ids of tasks he deleted here by hand, and the run that had brought each.
    private var deletedByHand: [String: UUID] = [:]

    /// The orange line's two numbers, counted another way.
    private func checkLine(_ lab: Lab218, _ account: TodoistAccount, _ found: (String, String) -> Void) throws {
        let receipts = TodoistImporter.loadReceipts(at: lab.receiptURL)
        let line = try TodoistImporter.earlierImport(in: lab.context, account: account, receiptURL: lab.receiptURL, ledgerURL: lab.ledgerURL, now: lab.now)
        guard !receipts.isEmpty else {
            if line != nil { found("LINE with nothing to undo", "\(line!)") }
            return
        }
        let made = Set(receipts.flatMap(\.taskIDs))
        let open = try lab.top().filter { !$0.isCompleted && made.contains($0.id) }
        let there = TodoistAccountMapping.openItemIDs(in: account) ?? []
        let gone = open.filter { !there.contains(lab.cameFrom[$0.id] ?? "") }.count
        if line?.open != open.count { found("line: open", "says \(line?.open ?? -1), is \(open.count)") }
        else if line?.goneThere != gone { found("line: gone", "says \(line?.goneThere ?? -1), is \(gone)") }
        if line?.undos != receipts.count { found("line: undos", "says \(line?.undos ?? -1), is \(receipts.count)") }
    }

    /// Whatever is open in Todoist, open nowhere here and not coming with Import is counted on the card: by the orange line
    /// (ticked or deleted here, or an Undo cut short), by the note about 0.9.21's, or as sub-tasks left with their task.
    private func checkSaid(_ lab: Lab218, _ account: TodoistAccount, _ found: (String, String) -> Void) throws {
        let plan = try lab.plan(account)
        let line = try TodoistImporter.earlierImport(in: lab.context, account: account, receiptURL: lab.receiptURL, ledgerURL: lab.ledgerURL, now: lab.now)
        var ledger = TodoistImportLedger.load(at: lab.ledgerURL)
        if TodoistImporter.everyRunUndone(at: lab.receiptURL, ledger: ledger) { ledger = try ledger.begunAgain(in: lab.context) }
        let open = Dictionary(uniqueKeysWithValues: try lab.tasks().filter { !$0.isCompleted }.map { ($0.id, $0) })
        let there = TodoistAccountMapping.openItemIDs(in: account) ?? []
        let items = Dictionary(uniqueKeysWithValues: account.items.filter { there.contains($0.id) }.map { ($0.id, $0) })
        let coming = Set(plan.tasks.compactMap(\.todoistID) + plan.tasks.flatMap(\.checklistTodoistIDs))
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func row(_ id: String) -> UUID? { (plan.titleMatches[id].flatMap(UUID.init(uuidString:)) ?? ledger.tasks[id]?.id) }
        let madeHere = Set(TodoistImporter.loadReceipts(at: lab.receiptURL).flatMap { $0.taskIDs + $0.checklistIDs })
        var notHere: [String] = [], standing = Set<UUID>()
        for item in items.values.sorted(by: { $0.id < $1.id }) where !coming.contains(item.id) {
            let id = item.id
            guard let place = row(id), let here = open[place] else { notHere.append(id); continue }
            let isWhole = item.parentID.map { items[$0] == nil } ?? true || item.due != nil || !item.labels.isEmpty
            let toldByItsTask = item.parentID.map { row($0) == place } ?? false
            if !isWhole, toldByItsTask {
                // A sub-task told by its task's own row is here only as an open line of that name.
                if !(here.subtasks ?? []).contains(where: { !$0.isCompleted && key($0.title) == key(item.content) }) { notHere.append(id) }
            } else if isWhole && (toldByItsTask && plan.titleMatches[id] == nil || here.parent != nil && !madeHere.contains(place)) {
                // No line of his for a whole task, and not the row of the task it was under (unless it has that row's title).
                notHere.append(id)
            } else if !standing.insert(place).inserted {
                // One here for one there.
                notHere.append(id)
            }
        }
        let heldBack: Int = line?.heldBack ?? 0, tasksThere: Int = plan.account?.alreadyThereThen ?? 0
        let linesThere: Int = plan.account?.alreadyThereThenLines ?? 0
        let said: Int = heldBack + tasksThere + linesThere + plan.linesLeftCount
        // One told by a task here that has another name now, where a third was tied to it once and is gone: the plan does not take
        // it for here (it could be that third's sub-task), and may say so.
        let goneTies = Set(ledger.tasks.filter { items[$0.key] == nil }.compactMap(\.value.id))
        let unsure = items.values.filter { item in
            guard !coming.contains(item.id), let place = row(item.id), let here = open[place], goneTies.contains(place) else { return false }
            return key(here.title) != key(item.content)
        }.count
        if said > notHere.count, said <= notHere.count + unsure { found("known: said of one that may be here under another name", "\(said - notHere.count)"); return }
        if said != notHere.count { found("LEFT IN TODOIST, NOT SAID", "\(notHere.map { items[$0]?.content ?? $0 }), said \(said) (line \(line?.heldBack ?? 0), before \(plan.account?.alreadyThereThen ?? 0), sub-tasks \(plan.linesLeft))") }
    }

    /// A few days in HITList.
    private func live(_ lab: Lab218, _ rng: inout Seeded218, at day: Date, world: World, unique: Bool) throws {
        let context = lab.context
        for _ in 0..<rng.below(6) {
            let rows = try lab.top()
            let row = rng.pick(rows)
            switch rng.below(100) {
            case ..<20: try lab.own(unique ? "Mine \(rng.below(100_000))" : rng.pick(world.titles)!, in: rng.pick(try lab.fetch(Project.self)))
            case ..<40: if let row { TaskActions.toggleCompletion(row, in: context, now: day) }
            case ..<48: if let row { row.title += " (here)"; row.touch(); try context.save() }
            case ..<56: if let row { TaskActions.setProject(rng.pick(try lab.fetch(Project.self)), of: row, in: context) }
            case ..<66:
                if let row {
                    let runs = Dictionary(TodoistImporter.loadReceipts(at: lab.receiptURL).flatMap { r in r.taskIDs.map { ($0, r.runID) } }) { a, _ in a }
                    if let id = lab.cameFrom[row.id], let run = runs[row.id] ?? nil { deletedByHand[id] = run }
                    TaskActions.delete(row, in: context)
                }
            case ..<76: if let row, row.subtasks != nil { try TaskActions.addSubtask(unique ? "Mine line \(rng.below(100_000))" : rng.pick(world.titles)!, to: row, in: context) }
            case ..<82: if let row, let other = rng.pick(rows) { TaskActions.makeSubtask(row, of: other, in: context) }
            case ..<87: if let line = rng.pick(try lab.tasks().filter { $0.parent != nil }) { TaskActions.toggleCompletion(line, in: context, now: day) }
            case ..<92: if let group = rng.pick(try lab.fetch(Project.self)) { group.name += "!"; group.touch(); try context.save() }
            case ..<96: if let group = rng.pick(try lab.fetch(Project.self)) { context.delete(group); try context.save() }
            default: if let label = rng.pick(try lab.fetch(TaskLabel.self)), label.id != Flipboard.labelID { context.delete(label); try context.save() }
            }
        }
    }
}
