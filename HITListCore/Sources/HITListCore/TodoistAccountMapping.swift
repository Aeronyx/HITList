import Foundation

/// Brief 187: a whole Todoist account (`TodoistAccount`, read from Todoist's API) into the same `TodoistPlan` the files
/// make, for the same preview, backup, import, receipt and undo. Pure: the app writes what `plan` returns. Each rule
/// is the brief's number:
/// 5. a due date is Todoist's date, exactly (`TodoistDue`);
/// 6. projects become Groups in Todoist's order with the nearest palette colour (`TodoistColors`); the Inbox is the
///    Inbox; a project inside a project is a Group of its own name, or "Parent / Child" when its name alone would
///    collide with another project's; archived projects stay in Todoist and are counted; an existing Group is used;
/// 7. tasks: content, description, priority (the API's 4 is p1), labels from the item's own list, Todoist's order,
///    deadline, duration and assignee in the notes, the section a label or a note; a sub-task with nothing of its own
///    (a reminder counts as its own) a checklist line, otherwise a task with "Under:"; completed ones stay in Todoist;
/// 8. reminders: the first relative one the offset, the first absolute one still to come the moment, a past one
///    dropped and counted, a place the task's location, every other one a line in the notes;
/// 9. every personal label, worn or not, with its nearest palette colour; a label here keeps its own;
/// 10. filters where HITList's language says the same thing (`TodoistFilterTranslation`);
/// 11. comments in the notes, in order, each with its day, an attachment as its name and link;
/// 12. nothing twice: what an earlier connection brought (by Todoist's ids) and an open task of the same title in the
///     same Group are skipped and counted; one here for one there, and never a checklist line for a task (brief 218). What
///     stays in Todoist by it is said.
///
/// Brief 188: with a read of Todoist's completed listing (`completed`, only when the person asks), its completed tasks
/// too (`TodoistPlan.completed`), each by these rules, after everything above and without changing any of it:
/// 4. one entry, one completed task: Todoist's moment exactly, when it was added, and the task's own fields by rule 7's
///    functions;
/// 5. a task that did not repeat keeps Todoist's due exactly; one completion of a repeating task has no date and no
///    repeat; no completed task repeats;
/// 6. the Group its project has here, by the naming above; the Inbox none; an archived, deleted or unknown project none,
///    with "Was in: <name>" first in the notes when the name is known; no Group is made for it;
/// 7. the labels that exist here (or that the open part of the same run makes); other names in one line of the notes;
///    no label is made for it;
/// 8. every sub-task a task of its own, "Under: <parent>" when the parent is known; no checklist line;
/// 9. its section its label where that label is here and sections are labels, otherwise a note; a deleted one nothing;
/// 10. comments are not in the listing and stay in Todoist;
/// 12-15. nothing twice: a completion brought before (the record's `completionKeys`; the open task's id hides none), a
///    task that did not repeat brought open before (deleted here since too) or open in Todoist again, a completed task
///    here of the same title and second, and the same completion read twice are each skipped and counted.
public enum TodoistAccountMapping {
    public static func plan(_ account: TodoistAccount, existing: TodoistExisting,
                            options: TodoistImportOptions = TodoistImportOptions(),
                            now: Date = Date(), calendar: Calendar = .current,
                            completed: TodoistCompletedListing? = nil) -> TodoistPlan {
        var planner = Planner(account: account, existing: existing, options: options, now: now, calendar: calendar)
        planner.completed = completed
        return planner.run()
    }

    /// Siblings in Todoist's order (round 2, API review 3): by `order_key` when every one of them has one (tasks.md,
    /// projects.md, sections.md, labels.md, filters.md: "sort by comparing keys lexicographically"; the reorder commands
    /// that rewrote `child_order` are deprecated), otherwise by `child_order` (workspace projects have no key); then the
    /// id, so it is the same each time. One rule for the whole group of siblings, so the order is a true order.
    static func ordered<T>(_ list: [T], _ key: (T) -> (order: Int?, orderKey: String?, id: String)) -> [T] {
        let keys = list.map(key)
        let allKeyed = keys.allSatisfy { !($0.orderKey ?? "").isEmpty }
        let sortedIndices = list.indices.sorted { i, j in
            let a = keys[i], b = keys[j]
            if allKeyed, let ka = a.orderKey, let kb = b.orderKey, ka != kb { return ka.unicodeScalars.lexicographicallyPrecedes(kb.unicodeScalars) }
            let oa = a.order ?? Int.max, ob = b.order ?? Int.max
            if oa != ob { return oa < ob }
            return a.id < b.id
        }
        return sortedIndices.map { list[$0] }
    }

    /// The account's open items: not completed, not deleted, and not gone with what they were in; and how many were left
    /// out as gone with it. Round 3 (API review N2): what Todoist takes with a thing, the plan takes too.
    /// sync/sections.md: "Delete a section and all its child tasks."; sync/tasks.md: "Delete a task and all its
    /// sub-tasks.", item_complete "Completes a task and its sub-tasks". An answer may carry only the section or the parent
    /// the person acted on.
    static func openItems(of account: TodoistAccount) -> (open: [TodoistAccount.Item], gone: Int) {
        let everyItem = Dictionary(account.items.map { ($0.id, $0) }) { first, _ in first }
        let deletedSections = Set(account.sections.filter(\.isDeleted).map(\.id))
        func goneWithItsParentOrSection(_ item: TodoistAccount.Item) -> Bool {
            if let section = item.sectionID, deletedSections.contains(section) { return true }
            var parent = item.parentID
            var hops = 0
            while let id = parent, hops < 100, let up = everyItem[id] {
                if up.isDeleted || up.checked { return true }
                if let section = up.sectionID, deletedSections.contains(section) { return true }
                parent = up.parentID
                hops += 1
            }
            return false
        }
        var open: [TodoistAccount.Item] = []
        var gone = 0
        for item in account.items where !item.isDeleted && !item.checked {
            if goneWithItsParentOrSection(item) { gone += 1 } else { open.append(item) }
        }
        return (open, gone)
    }

    /// Brief 218: the ids of the tasks and sub-tasks on the person's lists in Todoist now (`readOpenItemIDs`). Nil when it
    /// cannot be said: some tasks of the answer could not be read, so a task it lacks may still be open.
    public static func openItemIDs(in account: TodoistAccount) -> Set<String>? {
        (account.unread["tasks"] ?? 0) == 0 ? readOpenItemIDs(in: account) : nil
    }

    /// The ids of the ones read, by the plan's own reading: open (`openItems`), and not in a project archived or deleted,
    /// nor in an archived section, whose tasks stay in Todoist.
    public static func readOpenItemIDs(in account: TodoistAccount) -> Set<String> {
        // A project the account holds as active is active, whatever the archived listing says (as `arrange` has it).
        var shut = Set(account.archivedProjects.keys)
        for project in account.projects {
            if project.isArchived || project.isDeleted { shut.insert(project.id) } else { shut.remove(project.id) }
        }
        let archivedSections = Set(account.sections.filter { $0.isArchived && !$0.isDeleted }.map(\.id))
        var ids = Set<String>()
        for item in openItems(of: account).open {
            if let project = item.projectID, shut.contains(project) { continue }
            if let section = item.sectionID, archivedSections.contains(section) { continue }
            ids.insert(item.id)
        }
        return ids
    }

    /// Brief 218: the whole account was read and it has no open task, no label and no filter: what "Nothing to import" says
    /// of it. (An account whose tasks an earlier import holds back, or could not be read, has a preview that says so.)
    public static func holdsNothing(_ account: TodoistAccount) -> Bool {
        openItems(of: account).open.isEmpty && !account.labels.contains { !$0.isDeleted } && !account.filters.contains { !$0.isDeleted }
            && account.unread.values.allSatisfy { $0 == 0 }
    }

    static func ordered(_ projects: [TodoistAccount.Project]) -> [TodoistAccount.Project] {
        ordered(projects) { ($0.childOrder, $0.orderKey, $0.id) }
    }
    static func ordered(_ items: [TodoistAccount.Item]) -> [TodoistAccount.Item] {
        ordered(items) { ($0.childOrder, $0.orderKey, $0.id) }
    }
    static func ordered(_ sections: [TodoistAccount.Section]) -> [TodoistAccount.Section] {
        ordered(sections) { ($0.order, $0.orderKey, $0.id) }
    }

    /// "1 day before", "2 hours before", "30 minutes before", "at its time".
    public static func offsetWords(_ minutes: Int) -> String {
        if minutes <= 0 { return "at its time" }
        if minutes % 1440 == 0 { return TodoistMapping.count(minutes / 1440, "day") + " before" }
        if minutes % 60 == 0 { return TodoistMapping.count(minutes / 60, "hour") + " before" }
        return TodoistMapping.count(minutes, "minute") + " before"
    }

    /// "12 Nov", or "12 Nov 2025" when not this year.
    static func dayWords(_ date: Date, now: Date, calendar: Calendar) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        var words = "\(parts.day ?? 1) \(months[max(0, min(11, (parts.month ?? 1) - 1))])"
        if parts.year != calendar.component(.year, from: now) { words += " \(parts.year ?? 0)" }
        return words
    }

    /// "3 Dec 2026, 09:00": a moment in the notes always says its year.
    static func momentWords(_ date: Date, now: Date, calendar: Calendar) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%d %@ %d, %02d:%02d", parts.day ?? 1, months[max(0, min(11, (parts.month ?? 1) - 1))],
                      parts.year ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }
}

private struct Planner {
    let account: TodoistAccount
    let existing: TodoistExisting
    let options: TodoistImportOptions
    let now: Date
    let calendar: Calendar
    let reader: TodoistDateReader

    var plan = TodoistPlan()
    var report = TodoistPlan.AccountReport()
    var groupSpelling: [String: String] = [:]
    var labelSpelling: [String: String] = [:]
    var madeGroups = Set<String>()
    /// His open tasks, each to stand in for one of Todoist's of the same title and Group (brief 218).
    var his = TodoistSameTitle([], key: Self.key)
    var hisByID: [String: TodoistExisting.OpenTask] = [:]
    /// By the record, a task or line here → the one Todoist id it stands in for (`settleTies`).
    var standsFor: [String: String] = [:]
    /// Data review 1: what the open part would have brought, when the run writes completed tasks only.
    var openLeft: (tasks: Int, lines: Int, groups: Int, labels: Int, filters: Int, alreadyThere: Int)?
    var nextID = 0
    var sectionLabels: [String] = []
    var sectionsInNotes = 0
    /// Brief 188: the completed listing's read, when the person asked for completed tasks.
    var completed: TodoistCompletedListing?

    // The account, arranged.
    var activeProjects: [String: TodoistAccount.Project] = [:]
    var projectChildren: [String: [TodoistAccount.Project]] = [:]
    var inboxID: String?
    /// Project id → (Group name or nil for the Inbox, depth).
    var groupOf: [String: String?] = [:]
    var sectionsByID: [String: TodoistAccount.Section] = [:]
    var openItems: [String: TodoistAccount.Item] = [:]
    var allItems: [String: TodoistAccount.Item] = [:]
    var itemChildren: [String: [TodoistAccount.Item]] = [:]
    var remindersByItem: [String: [TodoistAccount.Reminder]] = [:]
    var commentsByItem: [String: [TodoistAccount.Comment]] = [:]
    var collaborators: [String: String] = [:]
    /// Archived projects, id → name: from the read's `is_archived` and Todoist's archived listing.
    var archived: [String: String] = [:]
    var deletedProjects = Set<String>()
    /// Archived sections: their tasks stay in Todoist with them (sync/sections.md, `section_archive`).
    var archivedSections = Set<String>()

    init(account: TodoistAccount, existing: TodoistExisting, options: TodoistImportOptions, now: Date, calendar: Calendar) {
        self.account = account
        self.existing = existing
        self.options = options
        self.now = now
        self.calendar = calendar
        self.reader = TodoistDateReader(now: now, calendar: calendar)
    }

    /// Names match as a person reads them: case and spaces around a name do not count (round 2, data review D).
    static func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    mutating func run() -> TodoistPlan {
        for name in existing.groupNames where groupSpelling[Self.key(name)] == nil { groupSpelling[Self.key(name)] = name }
        for name in existing.labelNames where labelSpelling[Self.key(name)] == nil { labelSpelling[Self.key(name)] = name }
        arrange()
        for task in existing.openTasks { if let id = task.id { hisByID[id] = task } }
        settleTies()
        his = TodoistSameTitle(existing.openTasks, spokenFor: Set(standsFor.keys), key: Self.key)
        planProjects()
        planLabels()
        planTasks()
        planFilters()
        finish()
        // After everything else, which it reads and never changes (brief 188, rule 1).
        if let completed {
            // Data review 1: with a record here (he imported before), the run writes completed tasks only. Brief 218: not
            // once every import has been undone, or his completed tasks came before their Groups were here again.
            if !existing.brought.isEmpty, !existing.brought.everyRunUndone { leaveTheOpenPart() }
            planCompleted(completed)
        }
        return plan
    }

    /// Brief 188 (data review 1): connecting again to bring completed tasks never writes an open task. A task of his that
    /// an earlier run matched by title and Group was never recorded; completed, renamed, moved or deleted here since, it
    /// would come again, open, under a button that did not name it. So, with a record here, the open part is counted
    /// (one line says how to bring it: the switch off) and planned no further: no task, Group, label or filter, and the
    /// completed tasks wear only the Groups and labels that are here. The title matches are kept, for the record.
    mutating func leaveTheOpenPart() {
        openLeft = (plan.taskCount, plan.tasks.reduce(0) { $0 + $1.checklist.count }, plan.groupsToMake.count, plan.labelsToMake.count, plan.filters.count, report.alreadyThereThen)
        for line in plan.projects {
            guard let id = line.todoistID else { continue }
            switch line.destination {
            case .newGroup, .joins: groupOf[id] = nil
            case .inbox, .existingGroup, .deletedHere: break
            }
        }
        labelSpelling = [:]
        for name in existing.labelNames where labelSpelling[Self.key(name)] == nil { labelSpelling[Self.key(name)] = name }
        var only = TodoistPlan()
        only.titleMatches = plan.titleMatches
        var kept = TodoistPlan.AccountReport()
        kept.completedLeft = report.completedLeft
        kept.caughtUp = report.caughtUp
        // For the copy: the open tasks that were already there at the first import, by title.
        kept.alreadyThereThen = report.alreadyThereThen
        kept.alreadyThereThenLines = report.alreadyThereThenLines
        kept.alreadyThereThenTitles = report.alreadyThereThenTitles
        only.account = kept
        plan = only
    }

    // MARK: Arranging the account

    mutating func arrange() {
        inboxID = account.projects.first { $0.isInbox && !$0.isDeleted }?.id ?? account.user?.inboxProjectID
        archived = account.archivedProjects
        for project in account.projects where !project.isDeleted {
            if project.isArchived { archived[project.id] = project.name } else { activeProjects[project.id] = project }
        }
        for project in account.projects where project.isDeleted { deletedProjects.insert(project.id) }
        for project in activeProjects.values {
            if let parent = project.parentID, activeProjects[parent] != nil { projectChildren[parent, default: []].append(project) }
        }
        for key in projectChildren.keys { projectChildren[key] = TodoistAccountMapping.ordered(projectChildren[key] ?? []) }
        for section in account.sections where !section.isDeleted {
            if section.isArchived { archivedSections.insert(section.id) } else { sectionsByID[section.id] = section }
        }
        for item in account.items where !item.isDeleted { allItems[item.id] = item }
        let read = TodoistAccountMapping.openItems(of: account)
        report.goneWithParentOrSection = read.gone
        for item in read.open { openItems[item.id] = item }
        for item in openItems.values {
            if let parent = item.parentID, openItems[parent] != nil { itemChildren[parent, default: []].append(item) }
        }
        for key in itemChildren.keys { itemChildren[key] = TodoistAccountMapping.ordered(itemChildren[key] ?? []) }
        for reminder in account.reminders where !reminder.isDeleted { remindersByItem[reminder.itemID, default: []].append(reminder) }
        for comment in account.comments where !comment.isDeleted { commentsByItem[comment.itemID, default: []].append(comment) }
        for key in commentsByItem.keys {
            commentsByItem[key]?.sort { ($0.postedAt ?? "", $0.id) < ($1.postedAt ?? "", $1.id) }
        }
        for person in account.collaborators { collaborators[person.id] = person.name }
    }

    /// The active projects in Todoist's order: the Inbox, then each project followed by the ones inside it.
    var projectsInOrder: [(project: TodoistAccount.Project, depth: Int, path: [String])] {
        var out: [(TodoistAccount.Project, Int, [String])] = []
        func walk(_ project: TodoistAccount.Project, _ depth: Int, _ path: [String]) {
            out.append((project, depth, path + [project.name]))
            for child in projectChildren[project.id] ?? [] { walk(child, depth + 1, path + [project.name]) }
        }
        // Personal projects first, then a workspace's (API review 3: theirs are ordered by folders, not with these).
        let roots = activeProjects.values.filter { p in p.parentID.map { activeProjects[$0] == nil } ?? true }
        let personal = TodoistAccountMapping.ordered(roots.filter { $0.workspaceID == nil })
        let team = TodoistAccountMapping.ordered(roots.filter { $0.workspaceID != nil })
        let ordered = personal + team
        if let inboxID, let inbox = activeProjects[inboxID] { walk(inbox, 0, []) }
        for root in ordered where root.id != inboxID { walk(root, 0, []) }
        return out
    }

    // MARK: Projects (rule 6)

    mutating func planProjects() {
        let ordered = projectsInOrder
        var nameCount: [String: Int] = [:]
        for entry in ordered where entry.project.id != inboxID { nameCount[Self.key(entry.project.name), default: 0] += 1 }
        for entry in ordered {
            let project = entry.project
            if project.id == inboxID {
                groupOf[project.id] = .some(nil)
                plan.projects.append(.init(name: project.name, destination: .inbox, taskCount: 0, todoistID: project.id, depth: 0))
                continue
            }
            var name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if entry.depth > 0, (nameCount[Self.key(project.name)] ?? 0) > 1 {
                name = entry.path.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " / ")
            }
            if name.isEmpty { name = "Todoist" }
            // A project of his named Inbox is not the Inbox: HITList's #Inbox means the Inbox (round 2, data review D).
            if Self.key(name) == Self.key(TodoistMapping.inboxName) { name = "Inbox (Todoist)" }
            let destination: TodoistPlan.Destination
            if let renamed = existing.brought.groups[project.id] {
                destination = .existingGroup(renamed)
                groupOf[project.id] = .some(renamed)
            } else if let spelled = groupSpelling[Self.key(name)] {
                destination = madeGroups.contains(Self.key(name)) ? .joins(spelled) : .existingGroup(spelled)
                groupOf[project.id] = .some(spelled)
            } else if existing.brought.deletedGroups.contains(project.id) {
                // Brief 188 (data review 2): its Group was deleted here since, and none of that name is here: it is not
                // made again and nothing is filed into it (no `groupOf`); its new tasks come into the Inbox, "Was in:".
                destination = .deletedHere(name)
                if !report.groupsDeletedHere.contains(name) { report.groupsDeletedHere.append(name) }
            } else {
                destination = .newGroup(name)
                groupSpelling[Self.key(name)] = name
                madeGroups.insert(Self.key(name))
                groupOf[project.id] = .some(name)
            }
            if entry.depth > 0 { report.nestedProjects += 1 }
            plan.projects.append(.init(name: name, destination: destination, taskCount: 0,
                                       colorHex: TodoistColors.hex(for: project.color), todoistID: project.id, depth: entry.depth))
        }
        report.archivedProjects = archived.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        report.archivedCounted = account.archivedCounted
    }

    // MARK: Labels (rule 9)

    /// The name a Todoist label has here: what an earlier connection made of it (renamed since, perhaps), an existing
    /// label's spelling, or its own.
    func labelName(_ todoistName: String) -> String {
        if let renamed = existing.brought.labels[Self.key(todoistName)] { return renamed }
        return labelSpelling[Self.key(todoistName)] ?? todoistName
    }

    /// Brief 188 (data review 2): a label (or a section's label) an earlier connection made, deleted here since, with none
    /// of its name here now or being made: it is not made again and nothing wears it; its name goes in the notes.
    func labelDeletedHere(_ todoistName: String) -> Bool {
        let key = Self.key(todoistName)
        return existing.brought.deletedLabels.contains(key) && existing.brought.labels[key] == nil && labelSpelling[key] == nil
    }

    mutating func noteLabelDeletedHere(_ todoistName: String) {
        let name = todoistName.trimmingCharacters(in: .whitespaces)
        if !report.labelsDeletedHere.contains(where: { Self.key($0) == Self.key(name) }) { report.labelsDeletedHere.append(name) }
    }

    mutating func addLabel(_ todoistName: String, colorHex: String?) {
        if labelDeletedHere(todoistName) {
            noteLabelDeletedHere(todoistName)
            return
        }
        let name = labelName(todoistName)
        plan.labelTodoistNames[Self.key(name)] = todoistName
        guard labelSpelling[Self.key(name)] == nil, existing.brought.labels[Self.key(todoistName)] == nil else { return }
        labelSpelling[Self.key(name)] = name
        plan.labelsToMake.append(name)
        if let colorHex { plan.labelColors[Self.key(name)] = colorHex }
    }

    mutating func planLabels() {
        let personal = TodoistAccountMapping.ordered(account.labels.filter { !$0.isDeleted && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }) {
            ($0.order, $0.orderKey, $0.id)
        }
        for label in personal { addLabel(label.name, colorHex: TodoistColors.hex(for: label.color)) }
    }

    // MARK: Tasks (rules 5, 7, 8, 11, 12)

    mutating func planTasks() {
        var projectTasks: [String: [TodoistAccount.Item]] = [:]
        var lost: [TodoistAccount.Item] = []
        for item in openItems.values {
            if let parent = item.parentID, openItems[parent] != nil { continue }
            guard let projectID = item.projectID, activeProjects[projectID] != nil else {
                // An archived project's tasks stay with it; a project not read at all brings its tasks to the Inbox.
                if let projectID = item.projectID, archived[projectID] != nil || deletedProjects.contains(projectID) { continue }
                lost.append(item)
                continue
            }
            if let section = item.sectionID, archivedSections.contains(section) {
                report.inArchivedSections += 1
                continue
            }
            projectTasks[projectID, default: []].append(item)
        }
        let checkedHere = allItems.values.filter(\.checked).count
        report.completedLeft = account.completedCount ?? (checkedHere > 0 ? checkedHere : nil)
        report.deadlineWithoutDate = openItems.values.filter { $0.deadline != nil && $0.due == nil }.count

        for (index, line) in plan.projects.enumerated() {
            guard let projectID = line.todoistID else { continue }
            let roots = projectTasks[projectID] ?? []
            let sections = TodoistAccountMapping.ordered(sectionsByID.values.filter { $0.projectID == projectID })
            let unsectioned = TodoistAccountMapping.ordered(roots.filter { $0.sectionID.flatMap { sectionsByID[$0] } == nil })
            // A project whose Group was deleted here since: its tasks come into the Inbox, saying where they were.
            var wasIn: String?
            if case .deletedHere = line.destination {
                wasIn = "Was in: " + (activeProjects[projectID]?.name ?? line.name).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var made = 0
            made += planRoots(unsectioned, groupName: groupOf[projectID] ?? nil, projectName: line.name, section: nil, extraNote: wasIn)
            for section in sections {
                let inSection = TodoistAccountMapping.ordered(roots.filter { $0.sectionID == section.id })
                made += planRoots(inSection, groupName: groupOf[projectID] ?? nil, projectName: line.name, section: section.name,
                                  extraNote: wasIn)
            }
            plan.projects[index].taskCount = made
            if wasIn != nil { report.tasksInGroupsDeletedHere += made }
        }
        if !lost.isEmpty {
            let made = planRoots(TodoistAccountMapping.ordered(lost), groupName: nil, projectName: TodoistMapping.inboxName,
                                 section: nil, extraNote: "In Todoist, in a project Todoist did not send.")
            report.tasksWithoutProject = made
        }
    }

    /// Plans each root task and what is under it; returns how many tasks it made.
    mutating func planRoots(_ roots: [TodoistAccount.Item], groupName: String?, projectName: String, section: String?,
                            extraNote: String? = nil) -> Int {
        var made = 0
        for root in roots {
            // A root whose parent is completed (or gone) says what it was under.
            let parentTitle = root.parentID.flatMap { allItems[$0]?.content }.map { TaskLimits.clampedTitle(TaskLimits.singleLine($0)) }
            var queue: [(item: TodoistAccount.Item, under: String?)] = [(root, parentTitle)]
            while !queue.isEmpty {
                let (item, under) = queue.removeFirst()
                let broughtHere = standsHere(item)
                if broughtHere || existing.brought.deletedTaskIDs.contains(item.id) {
                    // Brought before (renamed, moved or completed here since, perhaps; or deleted here since): not again.
                    // What is new under it comes in as tasks of their own.
                    if !broughtHere { report.deletedHereSince += 1 } else if !leftItsLine(item) { noteHere(item, groupName: groupName, projectName: projectName) }
                    let children = itemChildren[item.id] ?? []
                    queue.insert(contentsOf: children.map { ($0, TaskLimits.clampedTitle(TaskLimits.singleLine(item.content))) }, at: 0)
                    continue
                }
                var queued: [(TodoistAccount.Item, String?)] = []
                if let task = planTask(item, under: under, groupName: groupName, projectName: projectName, section: section,
                                       extraNote: extraNote, queued: &queued) {
                    plan.tasks.append(task)
                    made += 1
                }
                queue.insert(contentsOf: queued.map { (item: $0.0, under: $0.1) }, at: 0)
            }
        }
        return made
    }

    /// A task of its own here: not a sub-task that becomes a checklist line.
    func isWhole(_ item: TodoistAccount.Item) -> Bool {
        item.parentID.map { openItems[$0] == nil } ?? true || hasOwn(item)
    }

    /// Brief 218: what stands in here for what, by the record of ids. One task here is one of Todoist's: the one an import
    /// here made it from, while that is open there. The record can tie more to it, and some of those ties are none:
    /// - a whole task tied to a checklist line of his (up to 0.9.23 a line of that title was taken for it);
    /// - a sub-task tied to the row of its task, which had none of its own to give (its task matched one of his by title);
    /// - two tasks of one title tied to one of his (up to 0.9.23): the one that has its title now, else the one made first.
    /// Where none has its title and something else was tied to it once (a sub-task gone or moved away since, whose tie looks
    /// the same), it stands for none: a double can be seen, and a task hidden cannot.
    mutating func settleTies() {
        var tied: [String: Set<String>] = [:]
        for (id, row) in existing.brought.rows { tied[row, default: []].insert(id) }
        for (row, ids) in tied {
            let madeFrom = existing.brought.madeFrom[row]
            let claims = ids.compactMap { openItems[$0] }.filter { item in
                if isWhole(item), existing.brought.lineIDs.contains(item.id) { return false }
                return item.parentID.map(ids.contains) != true
            }.sorted { ($0.addedAt ?? "", $0.id) < ($1.addedAt ?? "", $1.id) }
            let title = (existing.brought.rowTitles[row] ?? hisByID[row]?.title).map(Self.key)
            if let madeFrom, claims.contains(where: { $0.id == madeFrom }) {
                standsFor[row] = madeFrom
            } else if let named = claims.first(where: { Self.key(Self.title(of: $0).title) == title }) {
                standsFor[row] = named.id
            } else if let first = claims.first, ids.allSatisfy({ $0 == madeFrom || isUnder($0, claims) }) {
                standsFor[row] = first.id
            }
        }
    }

    /// Whether `id` is one of `items` or a sub-task of one, however deep.
    func isUnder(_ id: String, _ items: [TodoistAccount.Item]) -> Bool {
        var up: String? = id, hops = 0
        while let one = up, hops < 100 {
            if items.contains(where: { $0.id == one }) { return true }
            up = allItems[one]?.parentID
            hops += 1
        }
        return false
    }

    /// Whether something here stands in for one of Todoist's by the record (one ticked here too, while its import is here).
    func standsHere(_ item: TodoistAccount.Item) -> Bool {
        guard existing.brought.taskIDs.contains(item.id) else { return false }
        guard let row = existing.brought.rows[item.id], !isToldByItsTask(item) else { return true }
        return standsFor[row] == item.id
    }

    /// A sub-task the record ties to its task's own row here: that task matched one of his by title, and no line was made of it.
    func isToldByItsTask(_ item: TodoistAccount.Item) -> Bool {
        guard !isWhole(item), let parent = item.parentID, let row = existing.brought.rows[item.id] else { return false }
        return existing.brought.rows[parent] == row
    }

    /// Counts one that is here by the record. With every import undone, his own that an import once matched by title is told
    /// as one matched by title now, or, renamed or moved since, as one that stays as it is.
    mutating func noteHere(_ item: TodoistAccount.Item, groupName: String?, projectName: String) {
        guard existing.brought.everyRunUndone, isWhole(item), let row = existing.brought.rows[item.id], !existing.brought.kept.contains(row),
              let mine = hisByID[row] else {
            report.alreadyBrought += 1
            return
        }
        let title = Self.title(of: item).title
        if Self.key(mine.title) == Self.key(title), mine.groupName.map(Self.key) == groupName.map(Self.key) {
            plan.skipped.append(TodoistPlannedTask(id: nextID, title: title, groupName: groupName, projectName: projectName))
            nextID += 1
        } else {
            report.alreadyBrought += 1
            report.keptOwn += 1
            report.keptTitles.append(mine.title)
        }
    }

    /// Such a sub-task (`isToldByItsTask`), unless his task has an open line of that name, is in Todoist only, and said.
    mutating func leftItsLine(_ item: TodoistAccount.Item) -> Bool {
        guard isToldByItsTask(item), let row = existing.brought.rows[item.id] else { return false }
        // (A task he has made a line of another since holds no lines.)
        let mine = hisByID[row] ?? .init(title: item.parentID.flatMap { allItems[$0] }.map { Self.title(of: $0).title } ?? "", groupName: nil, id: row)
        let left = his.missing([Self.title(of: item).title], in: mine)
        plan.leaveLines(left, of: mine)
        return !left.isEmpty
    }

    /// Brief 188 (data review, second reading): on a record begun by 0.9.21, an open task Todoist made before that
    /// record's last 0.9.21 run (`added_at` against `Brought.matchesUnrecordedBefore`) that it does not name. Never on a first
    /// import, nor on a record begun since 0.9.22 (it names every title match, so what it does not name never came: a
    /// stopped run's rest, say, which comes). An `added_at` missing or unreadable holds it (the safe side: a task not
    /// brought is listed in the copy, to add by hand; one brought wrongly is his own task open again).
    func alreadyThereAtFirstRun(_ item: TodoistAccount.Item) -> Bool {
        guard !existing.brought.isEmpty, let before = existing.brought.matchesUnrecordedBefore else { return false }
        // Brought by a run and taken back by Undo: it was not left then, and comes again.
        if existing.brought.undoneTaskIDs.contains(item.id) { return false }
        guard let added = item.addedAt.flatMap(TodoistCompleted.moment) else { return true }
        return added < before
    }

    /// A sub-task with any of these cannot be a checklist line.
    func hasOwn(_ item: TodoistAccount.Item) -> Bool {
        item.due != nil || item.priority != 1 || !item.labels.isEmpty || item.deadline != nil
            || !(remindersByItem[item.id] ?? []).isEmpty
    }

    mutating func planTask(_ item: TodoistAccount.Item, under: String?, groupName: String?, projectName: String, section: String?,
                           extraNote: String?, queued: inout [(TodoistAccount.Item, String?)]) -> TodoistPlannedTask? {
        // What the preview counts is counted for tasks that will be made: a task skipped below takes its counts back.
        let reportBefore = report
        var task = TodoistPlannedTask(id: nextID, title: "", groupName: groupName, projectName: projectName)
        nextID += 1
        task.todoistID = item.id
        let named = Self.title(of: item)
        let isHeading = named.isHeading
        if named.clamped { report.clampedTitles += 1 }
        task.title = named.title
        task.priority = Self.priority(of: item)

        // An uncompletable task ("* ") keeps its labels (round 2, API review 7). A label deleted here since is not worn:
        // its name goes in the notes (brief 188, data review 2), and a section whose label was is a note too.
        var labels: [String] = []
        var labelsGone: [String] = []
        for name in Self.labels(of: item) {
            if !labelDeletedHere(name) { labels.append(name) }
            else if !labelsGone.contains(where: { Self.key($0) == Self.key(name) }) { labelsGone.append(name.trimmingCharacters(in: .whitespaces)) }
        }
        let sectionName = section.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        let sectionGone = options.sectionsAsLabels && sectionName.map { labelDeletedHere($0) } == true
        if let sectionName, options.sectionsAsLabels, !sectionGone { labels.append(sectionName) }
        if !labelsGone.isEmpty || sectionGone {
            report.tasksWithLabelsDeletedHere += 1
            for name in labelsGone { noteLabelDeletedHere(name) }
            if sectionGone, let sectionName { noteLabelDeletedHere(sectionName) }
        }

        var first: [String] = []
        var notes: [String] = []
        var tail: [String] = []
        if let due = item.due {
            if let reading = TodoistDue.read(due, reader: reader) {
                task.due = reading.due
                task.hasDueTime = reading.hasTime
                task.recurrence = reading.recurrence
                if let words = reading.unreadRepeat {
                    task.unreadRepeat = words
                    first.append("Todoist repeat: \(words)")
                }
                tail += reading.notes
                if reading.repeatsInAnotherZone { report.repeatsInAnotherZone += 1 }
                task.repeatFromCompletion = reading.fromCompletion
                task.repeatHasEnd = reading.hasEnd
                if reading.fromCompletion { report.repeatsFromCompletion += 1 }
                if reading.hasEnd { report.repeatsWithEnd += 1 }
            } else {
                let words = due.string.flatMap { $0.isEmpty ? nil : $0 } ?? due.date
                task.unreadDate = words
                first.append("Todoist date: \(words)")
            }
        }
        if let description = Self.description(of: item) { notes.append(description) }
        notes += commentLines(item.id, prefix: "")

        // Sub-tasks: nothing of their own → a checklist line ("A › B"); anything of their own → a task, "Under:". One the
        // record tells only by the row it had for this task is no line here (brief 218).
        let toldBy = existing.brought.rows[item.id]
        func walk(_ children: [TodoistAccount.Item], path: [String], into notes: inout [String]) {
            for child in children {
                let known = existing.brought.taskIDs.contains(child.id) || existing.brought.deletedTaskIDs.contains(child.id)
                if known && !(toldBy != nil && existing.brought.rows[child.id] == toldBy) || hasOwn(child) {
                    queued.append((child, task.title))
                    continue
                }
                let childTitle = TaskLimits.singleLine(child.content).trimmingCharacters(in: .whitespacesAndNewlines)
                let line = (path + [childTitle]).joined(separator: TodoistMapping.checklistSeparator)
                task.checklist.append(TaskLimits.clampedTitle(TaskLimits.singleLine(line)))
                task.checklistTodoistIDs.append(child.id)
                let childDescription = child.description.trimmingCharacters(in: .whitespacesAndNewlines)
                if !childDescription.isEmpty { notes.append("\(line): \(childDescription)") }
                notes += commentLines(child.id, prefix: "\(line): ")
                if let person = assignee(child) { notes.append("\(line): Assigned in Todoist to \(person)") }
                if let words = durationWords(child) {
                    notes.append("\(line): \(words)")
                    report.subtaskDurations += 1
                }
                walk(itemChildren[child.id] ?? [], path: path + [childTitle], into: &notes)
            }
        }
        walk(itemChildren[item.id] ?? [], path: [], into: &notes)

        notes += reminders(for: item, task: &task)
        if let note = deadline(of: item, into: &task) { notes.append(note) }
        notes += tail
        if let words = durationWords(item) { notes.append(words) }
        if let person = assignee(item) {
            notes.append("Assigned in Todoist to \(person)")
            report.assignedToOthers += 1
        }
        if !labelsGone.isEmpty { notes.append("Labels in Todoist: \(labelsGone.joined(separator: ", "))") }
        if let under { notes.append("Under: \(under)") }
        if isHeading { notes.append("Uncompletable in Todoist") }
        if let sectionName, !options.sectionsAsLabels || sectionGone { notes.append("Section in Todoist: \(sectionName)") }
        if let extraNote { notes.append(extraNote) }
        let joined = (first + notes).joined(separator: "\n")
        if joined.count > TaskLimits.notesCharacters { report.clampedNotes += 1 }
        task.notes = TaskLimits.clampedNotes(joined)

        var seen = Set<String>()
        task.labels = labels.compactMap { name in
            let here = labelName(name)
            guard seen.insert(Self.key(here)).inserted else { return nil }
            return here
        }

        if let mine = his.take(title: task.title, groupName: groupName) {
            report = reportBefore
            plan.skipped.append(task)
            // Data review 1: recorded against his task from now on, with its checklist lines (as lines that do not
            // match are recorded against their task), so it never comes back open once he changes his own.
            if let id = mine.id { for todoistID in [item.id] + task.checklistTodoistIDs { plan.titleMatches[todoistID] = id } }
            plan.leaveLines(his.missing(task.checklist, in: mine), of: mine)
            return nil
        }
        // Data review, second reading: already in Todoist at the last 0.9.21 run of a record 0.9.21 began, and not named by
        // it: that run matched it to one of his by title (0.9.21 never wrote that down) or left it. Changed here since, it
        // no longer matches; brought now, his own completed one would come back open. Counted apart, its title for the copy.
        if alreadyThereAtFirstRun(item) {
            report = reportBefore
            report.alreadyThereThen += 1
            report.alreadyThereThenLines += task.checklist.count
            report.alreadyThereThenTitles.append(task.title)
            return nil
        }
        // Labels the task wears that are not here yet (a shared label, a section): made, without a colour of Todoist's.
        var wornOnce = Set<String>()
        for original in labels where wornOnce.insert(Self.key(labelName(original))).inserted { addLabel(original, colorHex: nil) }
        plan.checklistLineCount += task.checklist.count
        if under != nil { plan.subtasksAsTasks += 1 }
        if isHeading { plan.headingCount += 1 }
        if let sectionName {
            if !options.sectionsAsLabels || sectionGone { sectionsInNotes += 1 }
            else if !sectionLabels.contains(sectionName) { sectionLabels.append(sectionName) }
        }
        return task
    }

    // MARK: One task's own fields (rule 7), shared by an open task and a completed one (brief 188, rule 4)

    /// The title as HITList keeps it: one line, clamped, an uncompletable task's "* " taken off (`isHeading`);
    /// `clamped` when it was longer than HITList keeps.
    static func title(of item: TodoistAccount.Item) -> (title: String, isHeading: Bool, clamped: Bool) {
        var title = item.content
        let isHeading = title.hasPrefix("* ")
        if isHeading { title = String(title.dropFirst(2)) }
        let oneLine = TaskLimits.singleLine(title).trimmingCharacters(in: .whitespacesAndNewlines)
        var kept = TaskLimits.clampedTitle(oneLine)
        if kept.isEmpty { kept = TaskLimits.clampedTitle(TaskLimits.singleLine(item.content)) }
        return (kept, isHeading, oneLine.count > TaskLimits.titleCharacters)
    }

    /// The API's 4 is p1.
    static func priority(of item: TodoistAccount.Item) -> Priority {
        Priority(clamping: 5 - max(1, min(4, item.priority)))
    }

    /// The label names the item wears in Todoist, blank ones left out.
    static func labels(of item: TodoistAccount.Item) -> [String] {
        item.labels.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// The description, trimmed; nil when there is none.
    static func description(of item: TodoistAccount.Item) -> String? {
        let description = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? nil : description
    }

    /// The deadline's day on the task; when Todoist's words are not a day, the line for the notes instead.
    func deadline(of item: TodoistAccount.Item, into task: inout TodoistPlannedTask) -> String? {
        guard let deadline = item.deadline else { return nil }
        if let day = TodoistDue.deadline(deadline, calendar: calendar) {
            task.deadline = day
            return nil
        }
        return "Todoist deadline: \(deadline)"
    }

    /// "Duration in Todoist: 45 minutes".
    func durationWords(_ item: TodoistAccount.Item) -> String? {
        guard let amount = item.durationAmount, amount > 0 else { return nil }
        let unit = (item.durationUnit ?? "minute").lowercased().hasPrefix("day") ? "day" : "minute"
        return "Duration in Todoist: \(TodoistMapping.count(amount, unit))"
    }

    func assignee(_ item: TodoistAccount.Item) -> String? {
        guard let uid = item.responsibleUID, !uid.isEmpty, uid != account.user?.id else { return nil }
        let name = (collaborators[uid] ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "someone else" : name
    }

    /// Rule 11: "12 Nov: …", an attachment as its name and link.
    func commentLines(_ itemID: String, prefix: String) -> [String] {
        (commentsByItem[itemID] ?? []).compactMap { comment in
            var parts: [String] = []
            let text = comment.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(text) }
            if let name = comment.fileName ?? comment.fileURL {
                let link = comment.fileURL.map { $0 == name ? "" : " \($0)" } ?? ""
                parts.append("Attachment: \(name)\(link)")
            }
            guard !parts.isEmpty else { return nil }
            let when = comment.postedAt.flatMap(TodoistDue.parse).flatMap { TodoistDue.date(of: $0, calendar: calendar) }
            let day = when.map { TodoistAccountMapping.dayWords($0, now: now, calendar: calendar) + ": " } ?? ""
            return prefix + day + parts.joined(separator: " ")
        }
    }

    /// Rule 8: what HITList can hold of the task's reminders, and the lines for the notes. Round 2 (API review 9): the
    /// documentation gives the list no order, so of several the smallest lead becomes the offset and the soonest moment
    /// still to come becomes the moment (it goes off once); the rest are lines.
    mutating func reminders(for item: TodoistAccount.Item, task: inout TodoistPlannedTask) -> [String] {
        let list = remindersByItem[item.id] ?? []
        var lines: [String] = []
        func urgent(_ reminder: TodoistAccount.Reminder) -> String { reminder.isUrgent ? " (urgent)" : "" }

        let relatives = list.filter { $0.kind == .relative }
            .sorted { (max(0, $0.minuteOffset ?? 0), $0.id) < (max(0, $1.minuteOffset ?? 0), $1.id) }
        for reminder in relatives {
            let minutes = max(0, reminder.minuteOffset ?? 0)
            if task.reminderOffsetMinutes == nil, task.hasDueTime {
                task.reminderOffsetMinutes = minutes
                report.remindersAsOffset += 1
            } else {
                lines.append("Also reminded in Todoist: \(TodoistAccountMapping.offsetWords(minutes))\(urgent(reminder))")
                report.remindersInNotes += 1
            }
        }

        var moments: [(at: Date, reminder: TodoistAccount.Reminder)] = []
        for reminder in list where reminder.kind == .absolute {
            guard let due = reminder.due, let parsed = TodoistDue.parse(due.date),
                  let at = TodoistDue.date(of: parsed, calendar: calendar) else {
                lines.append("Also reminded in Todoist: \(reminder.due?.string ?? reminder.due?.date ?? "at a time HITList could not read")")
                report.remindersInNotes += 1
                continue
            }
            if at <= now { report.remindersPast += 1 } else { moments.append((at, reminder)) }
        }
        moments.sort { ($0.at, $0.reminder.id) < ($1.at, $1.reminder.id) }
        for (index, moment) in moments.enumerated() {
            if index == 0 {
                task.reminderDate = moment.at
                report.remindersAsMoment += 1
            } else {
                lines.append("Also reminded in Todoist: \(TodoistAccountMapping.momentWords(moment.at, now: now, calendar: calendar))\(urgent(moment.reminder))")
                report.remindersInNotes += 1
            }
        }

        for reminder in list {
            switch reminder.kind {
            case .relative, .absolute:
                continue
            case .location:
                let place = (reminder.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let leaving = reminder.trigger?.lowercased() == "on_leave"
                if task.locationName == nil, !place.isEmpty {
                    task.locationName = place
                    report.remindersAsPlace += 1
                    if leaving { lines.append("Todoist reminded on leaving \(place).") }
                } else {
                    lines.append("Also reminded in Todoist: \(leaving ? "leaving" : "arriving at") \(place.isEmpty ? "a place" : place)")
                    report.remindersInNotes += 1
                }
            case .other(let kind):
                lines.append("Also reminded in Todoist (\(kind.isEmpty ? "a kind HITList does not know" : kind))")
                report.remindersInNotes += 1
            }
        }
        // HITList reminds every timed task at its time (`NotificationPlan`); Todoist did only with a relative reminder.
        if task.hasDueTime, relatives.isEmpty { report.timedWithoutReminder += 1 }
        return lines
    }

    // MARK: Completed tasks (brief 188)

    /// Plans the completed listing after everything else: it reads the Groups, labels and open tasks the plan has, and
    /// changes none of them (rules 1, 6, 7, 11).
    mutating func planCompleted(_ listing: TodoistCompletedListing) {
        var counts = TodoistPlan.CompletedReport()
        counts.read = listing.count
        counts.unread = listing.unread
        counts.servedTwice = listing.servedTwice
        counts.stop = listing.stop
        counts.todoistCount = account.completedCount
        counts.accountRepeats = openItems.values.contains { $0.due?.isRecurring == true }
        counts.windowsCut = listing.windowsCut
        counts.workspacesSkipped = listing.workspacesSkipped
        counts.planLimitsCompleted = account.planListsCompleted == false
        counts.oldest = listing.entries.map(\.completedAt).min()
        counts.calendar = calendar
        if let openLeft {
            counts.completedOnly = true
            (counts.openTasksNew, counts.openLinesNew, counts.groupsNew, counts.labelsNew, counts.filtersNew, counts.openAlreadyThere) = openLeft
        }

        // A completion of a repeating task (API review 2): its listed due repeats, or its task is in the account and
        // repeats there (the documentation does not say what due a listed completion carries).
        func repeats(_ entry: TodoistCompletedEntry) -> Bool {
            entry.isRepeatCompletion || allItems[entry.item.id]?.due?.isRecurring == true
        }
        counts.repeatsListed = listing.entries.filter(repeats).count
        // Todoist's own count of those completions (`completed_count`): the open repeating task's, else the largest an
        // entry of that task gave. Said beside what was listed where the two differ.
        var repeatCounts: [String: Int] = [:]
        for item in allItems.values where item.due?.isRecurring == true { if let n = item.completedCount { repeatCounts[item.id] = n } }
        for entry in listing.entries where repeats(entry) && allItems[entry.item.id]?.completedCount == nil {
            if let n = entry.completedCount { repeatCounts[entry.item.id] = max(repeatCounts[entry.item.id] ?? 0, n) }
        }
        counts.todoistRepeatCount = repeatCounts.isEmpty ? nil : repeatCounts.values.reduce(0, +)

        // A task that did not repeat is one task: of its completions read, the last (rule 13).
        var last: [String: TodoistCompletedEntry] = [:]
        for entry in listing.entries where !repeats(entry) {
            if let held = last[entry.item.id], (held.completedAt, held.completedAtText) >= (entry.completedAt, entry.completedAtText) { continue }
            last[entry.item.id] = entry
        }
        // What a sub-task was under: the task as Todoist has it now, else as the listing has it (rule 8).
        var listedTitles: [String: String] = [:]
        for entry in listing.entries where listedTitles[entry.item.id] == nil { listedTitles[entry.item.id] = entry.item.content }
        var projectNames: [String: String] = [:]
        for project in account.projects { projectNames[project.id] = project.name }
        for (id, name) in archived { projectNames[id] = name }
        let sections = Dictionary(account.sections.filter { !$0.isDeleted }.map { ($0.id, $0) }) { first, _ in first }
        // Open in Todoist, and so an open task of this plan or already here: not a completed one (rule 13).
        let comingOpen = Set(plan.tasks.compactMap(\.todoistID) + plan.tasks.flatMap(\.checklistTodoistIDs))

        var labelsNotHere: [String] = []
        var labelsNotHereKeys = Set<String>()
        // Oldest completion first, so the list reads as the record it is.
        let ordered = listing.entries.sorted { ($0.completedAt, $0.item.id) < ($1.completedAt, $1.item.id) }
        // Rule 14's completed tasks here, each for one completion (oldest completion first takes one).
        var standIns: [TodoistExisting.CompletedTask: Int] = [:]
        for task in existing.completedTasks { standIns[task] = max(1, existing.completedTaskCounts[task] ?? 1) }
        for entry in ordered {
            let item = entry.item
            // Deleted in Todoist: left there, as the open import leaves a deleted task.
            if item.isDeleted {
                counts.deletedInTodoist += 1
                continue
            }
            // Someone else's completion is not his record (API review 1): it stays in Todoist, counted.
            if let by = entry.completedByUID, let me = account.user?.id, !me.isEmpty, by != me {
                counts.byOthers += 1
                continue
            }
            let isRepeat = repeats(entry)
            if !isRepeat, last[item.id] != entry {
                counts.completedAgain += 1
                continue
            }
            // Nothing twice (rules 12 and 13): what the record says came (this completion, or for a task that did not
            // repeat any completion of it), then what came open.
            let keys = entry.keys(repeats: isRepeat)
            if keys.contains(where: existing.brought.completionKeys.contains) { counts.alreadyBrought += 1; continue }
            if keys.contains(where: existing.brought.deletedCompletionKeys.contains) { counts.deletedHereSince += 1; continue }
            if !isRepeat {
                if existing.brought.taskIDs.contains(item.id) {
                    counts.broughtOpen += 1
                    counts.broughtOpenTitles.append(Self.title(of: item).title)
                    continue
                }
                if existing.brought.deletedTaskIDs.contains(item.id) { counts.deletedHereSince += 1; continue }
                if comingOpen.contains(item.id) || (allItems[item.id].map { !$0.checked } ?? false) { counts.stillOpen += 1; continue }
            }
            let named = Self.title(of: item)
            // With no record (rule 14): a completed task here of the same title, completed in the same second.
            let here = TodoistExisting.CompletedTask(title: Self.key(named.title), second: TodoistCompleted.second(of: entry.completedAt))
            // Each such task stands in for one completion only (data review, second reading, item 2): a kill between a
            // batch's save and the record's write, with A in it and B (same title, same second) in a later batch never
            // saved, leaves one row, which takes A; B comes.
            if let left = standIns[here], left > 0 {
                standIns[here] = left - 1
                counts.sameTitleAndMoment += 1
                continue
            }

            // Its Group (rule 6): the one its project has here, by the open import's naming; none for the Inbox.
            var groupName: String?
            var wasIn: String?
            var withoutGroup = false
            if let projectID = item.projectID, projectID != inboxID {
                if let group = groupOf[projectID] {
                    groupName = group
                } else {
                    withoutGroup = true
                    wasIn = projectNames[projectID].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
                }
            } else if item.projectID == nil {
                withoutGroup = true
            }
            let projectName = item.projectID.flatMap { projectNames[$0] } ?? groupName ?? TodoistMapping.inboxName
            var task = TodoistPlannedTask(id: nextID, title: named.title, groupName: groupName, projectName: projectName)
            nextID += 1
            task.priority = Self.priority(of: item)
            task.completedAt = entry.completedAt
            task.addedAt = entry.addedAt
            task.completionKeys = keys
            task.isRepeatCompletion = isRepeat

            var first: [String] = []
            var notes: [String] = []
            if let wasIn { first.append("Was in: \(wasIn)") }
            // A parent that is the entry itself (the documentation's own example has one) is no parent (API review 10).
            if let parentID = item.parentID, parentID != item.id, let parent = allItems[parentID]?.content ?? listedTitles[parentID] {
                first.append("Under: \(TaskLimits.clampedTitle(TaskLimits.singleLine(parent)))")
            }
            if let description = Self.description(of: item) { notes.append(description) }
            // Its date (rule 5): Todoist's, exactly, for a task that did not repeat; none for one completion of a repeat,
            // whose repeat's words (the entry's, else its open task's) go in the notes.
            if isRepeat {
                let listed = item.due?.isRecurring == true ? item.due?.string : nil
                let words = (listed ?? allItems[item.id]?.due?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                notes.append(words.isEmpty ? "Repeated in Todoist" : "Repeated in Todoist: \(words)")
            } else if let due = item.due {
                let words = (due.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let reading = TodoistDue.read(due, reader: reader) {
                    task.due = reading.due
                    task.hasDueTime = reading.hasTime
                } else {
                    notes.append("Todoist date: \(words.isEmpty ? due.date : words)")
                }
            }
            task.recurrence = nil
            if let note = deadline(of: item, into: &task) { notes.append(note) }
            if let words = durationWords(item) { notes.append(words) }
            if let person = assignee(item) { notes.append("Assigned in Todoist to \(person)") }

            // Its labels (rule 7) and section (rule 9): only what is here; nothing is made.
            var wear: [String] = []
            var worn = Set<String>()
            var missing: [String] = []
            func exists(_ todoistName: String) -> String? {
                if let renamed = existing.brought.labels[Self.key(todoistName)] { return renamed }
                return labelSpelling[Self.key(todoistName)]
            }
            for name in Self.labels(of: item) {
                if let here = exists(name) {
                    if worn.insert(Self.key(here)).inserted { wear.append(here) }
                } else if !missing.contains(where: { Self.key($0) == Self.key(name) }) {
                    missing.append(name.trimmingCharacters(in: .whitespaces))
                }
            }
            if !missing.isEmpty {
                notes.append("Labels in Todoist: \(missing.joined(separator: ", "))")
                counts.tasksWithLabelsNotHere += 1
                for name in missing where labelsNotHereKeys.insert(Self.key(name)).inserted { labelsNotHere.append(name) }
            }
            if let sectionID = item.sectionID, let section = sections[sectionID] {
                let name = section.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    if options.sectionsAsLabels, let here = exists(name) {
                        if worn.insert(Self.key(here)).inserted { wear.append(here) }
                    } else {
                        notes.append("Section in Todoist: \(name)")
                    }
                }
            }
            task.labels = wear

            let joined = (first + notes).joined(separator: "\n")
            if joined.count > TaskLimits.notesCharacters { counts.clampedNotes += 1 }
            task.notes = TaskLimits.clampedNotes(joined)
            if named.clamped { counts.clampedTitles += 1 }
            if withoutGroup { counts.withoutGroup += 1 }
            if isRepeat { counts.repeatCompletions += 1 }
            plan.completed.append(task)
        }
        counts.labelsNotHere = labelsNotHere
        plan.completedReport = counts
        // Data review 5: no record on this device, and completed tasks here of the same title and second: perhaps
        // another device imported them. The preview's line for a second device counts them too.
        if existing.brought.isEmpty, !existing.hasImport, counts.sameTitleAndMoment > 0 { plan.account?.secondDevice = true }
    }

    // MARK: Filters (rule 10)

    mutating func planFilters() {
        var projects: [String: [String?]] = [:]
        var trees: [String: [String?]] = [:]
        // A project whose Group was deleted here since has none (no `groupOf`): a filter naming it is not brought
        // (brief 188, data review 2); every other project has its Group, or the Inbox (nil).
        func groups(under id: String) -> [String?] {
            (groupOf[id].map { [$0] } ?? []) + (projectChildren[id] ?? []).flatMap { groups(under: $0.id) }
        }
        // In Todoist's order (brief 188, from brief 193's flaky run): a name several projects share becomes "(#A | #B)",
        // and walking the dictionary of projects put those Groups in an order that could differ from one plan to the
        // next, so the same filter read twice could read as changed. Matching one already here ignores that order
        // (`TodoistFilterTranslation.sameQuery`), so a filter 0.9.21 brought in its order is still known.
        for entry in projectsInOrder {
            let id = entry.project.id
            let k = Self.key(entry.project.name)
            if let group = groupOf[id] { projects[k, default: []].append(group) }
            trees[k, default: []] += groups(under: id)
        }
        var labels: [String: String] = [:]
        var gone = Set<String>()
        func add(_ name: String) {
            if labelDeletedHere(name) { gone.insert(Self.key(name)) } else { labels[Self.key(name)] = labelName(name) }
        }
        for label in account.labels where !label.isDeleted { add(label.name) }
        for item in openItems.values.sorted(by: { $0.id < $1.id }) { for name in item.labels { add(name) } }
        var sections: [String: String]?
        if options.sectionsAsLabels {
            var map: [String: String] = [:]
            for section in sectionsByID.values.sorted(by: { $0.id < $1.id }) {
                if labelDeletedHere(section.name) { gone.insert(Self.key(section.name)) } else { map[Self.key(section.name)] = labelName(section.name) }
            }
            sections = map
        }
        var context = TodoistFilterTranslation.Context(projects: projects, projectTrees: trees, sectionLabels: sections,
                                                       labels: labels, deadlinesWithoutDates: report.deadlineWithoutDate > 0)
        context.labelsDeletedHere = gone
        // While sections become labels, a task in a section wears its section's label here (round 2, API review 6).
        context.tasksWearSectionLabels = options.sectionsAsLabels
            && openItems.values.contains { $0.sectionID.map { sectionsByID[$0] != nil } ?? false }
        var names = Set<String>()
        // His own filters, then a workspace's (`workspace_filters`, round 2), each in Todoist's order.
        let live = account.filters.filter { !$0.isDeleted }
        let ordered = TodoistAccountMapping.ordered(live.filter { !$0.isWorkspace }) { ($0.order, $0.orderKey, $0.id) }
            + TodoistAccountMapping.ordered(live.filter(\.isWorkspace)) { ($0.order, $0.orderKey, $0.id) }
        for filter in ordered {
            if existing.brought.filterIDs.contains(filter.id) { plan.filtersAlreadyHere += 1; continue }
            if existing.brought.deletedFilterIDs.contains(filter.id) { report.filtersDeletedHereSince += 1; continue }
            let name = filter.name.trimmingCharacters(in: .whitespacesAndNewlines)
            switch TodoistFilterTranslation.translate(filter.query, context: context, calendar: calendar, now: now) {
            case .notBrought(let reason):
                plan.filtersLeft.append(.init(name: name, query: filter.query, reason: reason))
            case .translated(let query):
                if let mine = existing.filters.first(where: { Self.key($0.name.trimmingCharacters(in: .whitespaces)) == Self.key(name) }) {
                    if TodoistFilterTranslation.sameQuery(mine.query, query) { plan.filtersAlreadyHere += 1 } else {
                        plan.filtersLeft.append(.init(name: name, query: filter.query,
                                                      reason: "you already have a filter named “\(mine.name)”, with another query"))
                    }
                } else if !names.insert(Self.key(name)).inserted || name.isEmpty {
                    plan.filtersLeft.append(.init(name: name, query: filter.query, reason: "another filter of this name is being brought"))
                } else {
                    plan.filters.append(.init(name: name, query: query, todoistQuery: filter.query,
                                              colorHex: TodoistColors.hex(for: filter.color), todoistID: filter.id))
                }
            }
        }
    }

    // MARK: The report

    mutating func finish() {
        let flip = FlipboardSwitch.labelName
        let hasFlip = account.labels.contains { !$0.isDeleted && $0.name.caseInsensitiveCompare(flip) == .orderedSame }
        let wearing = plan.tasks.filter { $0.labels.contains { $0.caseInsensitiveCompare(flip) == .orderedSame } }.count
        if hasFlip || wearing > 0 { report.flipboardTasks = wearing }
        report.autoReminderMinutes = account.user?.autoReminder
        report.projectComments = account.projectCommentCount
        report.unreadLines = account.unreadLines
        report.archivedTruncated = account.archivedTruncated
        report.caughtUp = account.caughtUp
        report.dayOrdered = openItems.values.filter { ($0.dayOrder ?? -1) >= 0 }.count
        func said(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let projects = account.projects.filter { !$0.isDeleted && !$0.isArchived }
        let labels = account.labels.filter { !$0.isDeleted }
        let filters = account.filters.filter { !$0.isDeleted }
        report.descriptionsLeft = projects.filter { said($0.description) }.count
            + account.sections.filter { !$0.isDeleted && !$0.isArchived && said($0.description) }.count
            + labels.filter { said($0.description) }.count + filters.filter { said($0.description) }.count
        report.favouritesLeft = projects.filter(\.isFavorite).count + labels.filter(\.isFavorite).count
            + filters.filter(\.isFavorite).count
        // No import on this device, and tasks already here by title: another device may have imported.
        report.secondDevice = existing.brought.isEmpty && !existing.hasImport && !plan.skipped.isEmpty
        // With every import undone, what Undo kept stays as it is, open in Todoist still or not.
        if existing.brought.everyRunUndone {
            report.keptTitles = existing.openTasks.filter { $0.id.map(existing.brought.kept.contains) == true }.map(\.title).sorted() + report.keptTitles
        }
        plan.account = report
        plan.choices = choices()
    }

    func choices() -> [String] {
        var lines: [String] = []
        let made = plan.groupsToMake.count
        if made > 0 { lines.append("\(TodoistMapping.count(made, "project")) become\(made == 1 ? "s a new Group" : " new Groups"), in Todoist’s order and nearest colours.") }
        if report.nestedProjects > 0 {
            lines.append("A project inside a project becomes a Group of its own name, or “Parent / Child” when that name is taken.")
        }
        if !sectionLabels.isEmpty { lines.append("Sections become labels: \(sectionLabels.joined(separator: ", ")).") }
        if sectionsInNotes > 0 { lines.append("Sections are kept in the notes of \(TodoistMapping.count(sectionsInNotes, "task")).") }
        if plan.checklistLineCount > 0 {
            lines.append(plan.checklistLineCount == 1 ? "1 sub-task with nothing of its own becomes a checklist line."
                         : "\(plan.checklistLineCount) sub-tasks with nothing of their own become checklist lines.")
        }
        if plan.subtasksAsTasks > 0 {
            lines.append("\(TodoistMapping.count(plan.subtasksAsTasks, "sub-task")) with a date, priority, label or reminder of \(plan.subtasksAsTasks == 1 ? "its" : "their") own become\(plan.subtasksAsTasks == 1 ? "s a task" : " tasks"), with “Under:” in the notes.")
        }
        if plan.headingCount > 0 {
            lines.append(plan.headingCount == 1 ? "1 uncompletable task comes in as an ordinary task."
                         : "\(plan.headingCount) uncompletable tasks come in as ordinary tasks.")
        }
        lines.append("Comments, durations and assignees go in each task’s notes.")
        return lines
    }
}
