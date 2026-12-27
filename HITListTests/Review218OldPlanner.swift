import Foundation
@testable import HITListCore

// Review 218, second reading: how 0.9.23 planned an account (tag v0.9.23, core's TodoistAccountMapping), renamed. The released
// importers in `Review218OldVersions.swift` must be handed a plan as they had it: planned by today's rules, their records
// never tie several of Todoist's tasks to one here, which is what `settleTies` is for. Taken out of git (comments left out).


enum Mapping0923 {
    static func plan(_ account: TodoistAccount, existing: TodoistExisting,
                            options: TodoistImportOptions = TodoistImportOptions(),
                            now: Date = Date(), calendar: Calendar = .current,
                            completed: TodoistCompletedListing? = nil) -> TodoistPlan {
        var planner = Planner0923(account: account, existing: existing, options: options, now: now, calendar: calendar)
        planner.completed = completed
        return planner.run()
    }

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

    static func ordered(_ projects: [TodoistAccount.Project]) -> [TodoistAccount.Project] {
        ordered(projects) { ($0.childOrder, $0.orderKey, $0.id) }
    }
    static func ordered(_ items: [TodoistAccount.Item]) -> [TodoistAccount.Item] {
        ordered(items) { ($0.childOrder, $0.orderKey, $0.id) }
    }
    static func ordered(_ sections: [TodoistAccount.Section]) -> [TodoistAccount.Section] {
        ordered(sections) { ($0.order, $0.orderKey, $0.id) }
    }

    static func offsetWords(_ minutes: Int) -> String {
        if minutes <= 0 { return "at its time" }
        if minutes % 1440 == 0 { return TodoistMapping.count(minutes / 1440, "day") + " before" }
        if minutes % 60 == 0 { return TodoistMapping.count(minutes / 60, "hour") + " before" }
        return TodoistMapping.count(minutes, "minute") + " before"
    }

    static func dayWords(_ date: Date, now: Date, calendar: Calendar) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        var words = "\(parts.day ?? 1) \(months[max(0, min(11, (parts.month ?? 1) - 1))])"
        if parts.year != calendar.component(.year, from: now) { words += " \(parts.year ?? 0)" }
        return words
    }

    static func momentWords(_ date: Date, now: Date, calendar: Calendar) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%d %@ %d, %02d:%02d", parts.day ?? 1, months[max(0, min(11, (parts.month ?? 1) - 1))],
                      parts.year ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }
}

private struct Planner0923 {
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
    var openKeys = Set<TodoistExisting.OpenTask>()
    var hisTaskIDs: [TodoistExisting.OpenTask: String] = [:]
    var openLeft: (tasks: Int, groups: Int, labels: Int, filters: Int, alreadyThere: Int)?
    var nextID = 0
    var sectionLabels: [String] = []
    var sectionsInNotes = 0
    var completed: TodoistCompletedListing?

    var activeProjects: [String: TodoistAccount.Project] = [:]
    var projectChildren: [String: [TodoistAccount.Project]] = [:]
    var inboxID: String?
    var groupOf: [String: String?] = [:]
    var sectionsByID: [String: TodoistAccount.Section] = [:]
    var openItems: [String: TodoistAccount.Item] = [:]
    var allItems: [String: TodoistAccount.Item] = [:]
    var itemChildren: [String: [TodoistAccount.Item]] = [:]
    var remindersByItem: [String: [TodoistAccount.Reminder]] = [:]
    var commentsByItem: [String: [TodoistAccount.Comment]] = [:]
    var collaborators: [String: String] = [:]
    var archived: [String: String] = [:]
    var deletedProjects = Set<String>()
    var archivedSections = Set<String>()

    init(account: TodoistAccount, existing: TodoistExisting, options: TodoistImportOptions, now: Date, calendar: Calendar) {
        self.account = account
        self.existing = existing
        self.options = options
        self.now = now
        self.calendar = calendar
        self.reader = TodoistDateReader(now: now, calendar: calendar)
    }

    static func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    mutating func run() -> TodoistPlan {
        for name in existing.groupNames where groupSpelling[Self.key(name)] == nil { groupSpelling[Self.key(name)] = name }
        for name in existing.labelNames where labelSpelling[Self.key(name)] == nil { labelSpelling[Self.key(name)] = name }
        openKeys = Set(existing.openTasks.map { TodoistExisting.OpenTask(title: Self.key($0.title), groupName: $0.groupName.map(Self.key)) })
        for task in existing.openTasks {
            guard let id = task.id else { continue }
            let key = TodoistExisting.OpenTask(title: Self.key(task.title), groupName: task.groupName.map(Self.key))
            if let held = hisTaskIDs[key], held <= id { continue }
            hisTaskIDs[key] = id
        }
        arrange()
        planProjects()
        planLabels()
        planTasks()
        planFilters()
        finish()
        if let completed {
            if !existing.brought.isEmpty { leaveTheOpenPart() }
            planCompleted(completed)
        }
        return plan
    }

    mutating func leaveTheOpenPart() {
        openLeft = (plan.taskCount, plan.groupsToMake.count, plan.labelsToMake.count, plan.filters.count, report.alreadyThereThen)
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
        kept.alreadyThereThen = report.alreadyThereThen
        kept.alreadyThereThenTitles = report.alreadyThereThenTitles
        only.account = kept
        plan = only
    }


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
        for key in projectChildren.keys { projectChildren[key] = Mapping0923.ordered(projectChildren[key] ?? []) }
        for section in account.sections where !section.isDeleted {
            if section.isArchived { archivedSections.insert(section.id) } else { sectionsByID[section.id] = section }
        }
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
        for item in account.items where !item.isDeleted {
            allItems[item.id] = item
            guard !item.checked else { continue }
            if goneWithItsParentOrSection(item) {
                report.goneWithParentOrSection += 1
                continue
            }
            openItems[item.id] = item
        }
        for item in openItems.values {
            if let parent = item.parentID, openItems[parent] != nil { itemChildren[parent, default: []].append(item) }
        }
        for key in itemChildren.keys { itemChildren[key] = Mapping0923.ordered(itemChildren[key] ?? []) }
        for reminder in account.reminders where !reminder.isDeleted { remindersByItem[reminder.itemID, default: []].append(reminder) }
        for comment in account.comments where !comment.isDeleted { commentsByItem[comment.itemID, default: []].append(comment) }
        for key in commentsByItem.keys {
            commentsByItem[key]?.sort { ($0.postedAt ?? "", $0.id) < ($1.postedAt ?? "", $1.id) }
        }
        for person in account.collaborators { collaborators[person.id] = person.name }
    }

    var projectsInOrder: [(project: TodoistAccount.Project, depth: Int, path: [String])] {
        var out: [(TodoistAccount.Project, Int, [String])] = []
        func walk(_ project: TodoistAccount.Project, _ depth: Int, _ path: [String]) {
            out.append((project, depth, path + [project.name]))
            for child in projectChildren[project.id] ?? [] { walk(child, depth + 1, path + [project.name]) }
        }
        let roots = activeProjects.values.filter { p in p.parentID.map { activeProjects[$0] == nil } ?? true }
        let personal = Mapping0923.ordered(roots.filter { $0.workspaceID == nil })
        let team = Mapping0923.ordered(roots.filter { $0.workspaceID != nil })
        let ordered = personal + team
        if let inboxID, let inbox = activeProjects[inboxID] { walk(inbox, 0, []) }
        for root in ordered where root.id != inboxID { walk(root, 0, []) }
        return out
    }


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
            if Self.key(name) == Self.key(TodoistMapping.inboxName) { name = "Inbox (Todoist)" }
            let destination: TodoistPlan.Destination
            if let renamed = existing.brought.groups[project.id] {
                destination = .existingGroup(renamed)
                groupOf[project.id] = .some(renamed)
            } else if let spelled = groupSpelling[Self.key(name)] {
                destination = madeGroups.contains(Self.key(name)) ? .joins(spelled) : .existingGroup(spelled)
                groupOf[project.id] = .some(spelled)
            } else if existing.brought.deletedGroups.contains(project.id) {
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


    func labelName(_ todoistName: String) -> String {
        if let renamed = existing.brought.labels[Self.key(todoistName)] { return renamed }
        return labelSpelling[Self.key(todoistName)] ?? todoistName
    }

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
        let personal = Mapping0923.ordered(account.labels.filter { !$0.isDeleted && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }) {
            ($0.order, $0.orderKey, $0.id)
        }
        for label in personal { addLabel(label.name, colorHex: TodoistColors.hex(for: label.color)) }
    }


    mutating func planTasks() {
        var projectTasks: [String: [TodoistAccount.Item]] = [:]
        var lost: [TodoistAccount.Item] = []
        for item in openItems.values {
            if let parent = item.parentID, openItems[parent] != nil { continue }
            guard let projectID = item.projectID, activeProjects[projectID] != nil else {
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
            let sections = Mapping0923.ordered(sectionsByID.values.filter { $0.projectID == projectID })
            let unsectioned = Mapping0923.ordered(roots.filter { $0.sectionID.flatMap { sectionsByID[$0] } == nil })
            var wasIn: String?
            if case .deletedHere = line.destination {
                wasIn = "Was in: " + (activeProjects[projectID]?.name ?? line.name).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var made = 0
            made += planRoots(unsectioned, groupName: groupOf[projectID] ?? nil, projectName: line.name, section: nil, extraNote: wasIn)
            for section in sections {
                let inSection = Mapping0923.ordered(roots.filter { $0.sectionID == section.id })
                made += planRoots(inSection, groupName: groupOf[projectID] ?? nil, projectName: line.name, section: section.name,
                                  extraNote: wasIn)
            }
            plan.projects[index].taskCount = made
            if wasIn != nil { report.tasksInGroupsDeletedHere += made }
        }
        if !lost.isEmpty {
            let made = planRoots(Mapping0923.ordered(lost), groupName: nil, projectName: TodoistMapping.inboxName,
                                 section: nil, extraNote: "In Todoist, in a project Todoist did not send.")
            report.tasksWithoutProject = made
        }
    }

    mutating func planRoots(_ roots: [TodoistAccount.Item], groupName: String?, projectName: String, section: String?,
                            extraNote: String? = nil) -> Int {
        var made = 0
        for root in roots {
            let parentTitle = root.parentID.flatMap { allItems[$0]?.content }.map { TaskLimits.clampedTitle(TaskLimits.singleLine($0)) }
            var queue: [(item: TodoistAccount.Item, under: String?)] = [(root, parentTitle)]
            while !queue.isEmpty {
                let (item, under) = queue.removeFirst()
                let broughtHere = existing.brought.taskIDs.contains(item.id)
                if broughtHere || existing.brought.deletedTaskIDs.contains(item.id) {
                    if broughtHere { report.alreadyBrought += 1 } else { report.deletedHereSince += 1 }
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

    func alreadyThereAtFirstRun(_ item: TodoistAccount.Item) -> Bool {
        guard !existing.brought.isEmpty, let before = existing.brought.matchesUnrecordedBefore else { return false }
        if existing.brought.undoneTaskIDs.contains(item.id) { return false }
        guard let added = item.addedAt.flatMap(TodoistCompleted.moment) else { return true }
        return added < before
    }

    func hasOwn(_ item: TodoistAccount.Item) -> Bool {
        item.due != nil || item.priority != 1 || !item.labels.isEmpty || item.deadline != nil
            || !(remindersByItem[item.id] ?? []).isEmpty
    }

    mutating func planTask(_ item: TodoistAccount.Item, under: String?, groupName: String?, projectName: String, section: String?,
                           extraNote: String?, queued: inout [(TodoistAccount.Item, String?)]) -> TodoistPlannedTask? {
        let reportBefore = report
        var task = TodoistPlannedTask(id: nextID, title: "", groupName: groupName, projectName: projectName)
        nextID += 1
        task.todoistID = item.id
        let named = Self.title(of: item)
        let isHeading = named.isHeading
        if named.clamped { report.clampedTitles += 1 }
        task.title = named.title
        task.priority = Self.priority(of: item)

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

        func walk(_ children: [TodoistAccount.Item], path: [String], into notes: inout [String]) {
            for child in children {
                if existing.brought.taskIDs.contains(child.id) || existing.brought.deletedTaskIDs.contains(child.id) || hasOwn(child) {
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

        let openKey = TodoistExisting.OpenTask(title: Self.key(task.title), groupName: groupName.map(Self.key))
        if openKeys.contains(openKey) {
            report = reportBefore
            plan.skipped.append(task)
            if let mine = hisTaskIDs[openKey] {
                for id in [item.id] + task.checklistTodoistIDs { plan.titleMatches[id] = mine }
            }
            return nil
        }
        if alreadyThereAtFirstRun(item) {
            report = reportBefore
            report.alreadyThereThen += 1
            report.alreadyThereThenTitles.append(task.title)
            return nil
        }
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


    static func title(of item: TodoistAccount.Item) -> (title: String, isHeading: Bool, clamped: Bool) {
        var title = item.content
        let isHeading = title.hasPrefix("* ")
        if isHeading { title = String(title.dropFirst(2)) }
        let oneLine = TaskLimits.singleLine(title).trimmingCharacters(in: .whitespacesAndNewlines)
        var kept = TaskLimits.clampedTitle(oneLine)
        if kept.isEmpty { kept = TaskLimits.clampedTitle(TaskLimits.singleLine(item.content)) }
        return (kept, isHeading, oneLine.count > TaskLimits.titleCharacters)
    }

    static func priority(of item: TodoistAccount.Item) -> Priority {
        Priority(clamping: 5 - max(1, min(4, item.priority)))
    }

    static func labels(of item: TodoistAccount.Item) -> [String] {
        item.labels.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func description(of item: TodoistAccount.Item) -> String? {
        let description = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? nil : description
    }

    func deadline(of item: TodoistAccount.Item, into task: inout TodoistPlannedTask) -> String? {
        guard let deadline = item.deadline else { return nil }
        if let day = TodoistDue.deadline(deadline, calendar: calendar) {
            task.deadline = day
            return nil
        }
        return "Todoist deadline: \(deadline)"
    }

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
            let day = when.map { Mapping0923.dayWords($0, now: now, calendar: calendar) + ": " } ?? ""
            return prefix + day + parts.joined(separator: " ")
        }
    }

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
                lines.append("Also reminded in Todoist: \(Mapping0923.offsetWords(minutes))\(urgent(reminder))")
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
                lines.append("Also reminded in Todoist: \(Mapping0923.momentWords(moment.at, now: now, calendar: calendar))\(urgent(moment.reminder))")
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
        if task.hasDueTime, relatives.isEmpty { report.timedWithoutReminder += 1 }
        return lines
    }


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
            (counts.openTasksNew, counts.groupsNew, counts.labelsNew, counts.filtersNew, counts.openAlreadyThere) = openLeft
        }

        func repeats(_ entry: TodoistCompletedEntry) -> Bool {
            entry.isRepeatCompletion || allItems[entry.item.id]?.due?.isRecurring == true
        }
        counts.repeatsListed = listing.entries.filter(repeats).count
        var repeatCounts: [String: Int] = [:]
        for item in allItems.values where item.due?.isRecurring == true { if let n = item.completedCount { repeatCounts[item.id] = n } }
        for entry in listing.entries where repeats(entry) && allItems[entry.item.id]?.completedCount == nil {
            if let n = entry.completedCount { repeatCounts[entry.item.id] = max(repeatCounts[entry.item.id] ?? 0, n) }
        }
        counts.todoistRepeatCount = repeatCounts.isEmpty ? nil : repeatCounts.values.reduce(0, +)

        var last: [String: TodoistCompletedEntry] = [:]
        for entry in listing.entries where !repeats(entry) {
            if let held = last[entry.item.id], (held.completedAt, held.completedAtText) >= (entry.completedAt, entry.completedAtText) { continue }
            last[entry.item.id] = entry
        }
        var listedTitles: [String: String] = [:]
        for entry in listing.entries where listedTitles[entry.item.id] == nil { listedTitles[entry.item.id] = entry.item.content }
        var projectNames: [String: String] = [:]
        for project in account.projects { projectNames[project.id] = project.name }
        for (id, name) in archived { projectNames[id] = name }
        let sections = Dictionary(account.sections.filter { !$0.isDeleted }.map { ($0.id, $0) }) { first, _ in first }
        let comingOpen = Set(plan.tasks.compactMap(\.todoistID) + plan.tasks.flatMap(\.checklistTodoistIDs))

        var labelsNotHere: [String] = []
        var labelsNotHereKeys = Set<String>()
        let ordered = listing.entries.sorted { ($0.completedAt, $0.item.id) < ($1.completedAt, $1.item.id) }
        var standIns: [TodoistExisting.CompletedTask: Int] = [:]
        for task in existing.completedTasks { standIns[task] = max(1, existing.completedTaskCounts[task] ?? 1) }
        for entry in ordered {
            let item = entry.item
            if item.isDeleted {
                counts.deletedInTodoist += 1
                continue
            }
            if let by = entry.completedByUID, let me = account.user?.id, !me.isEmpty, by != me {
                counts.byOthers += 1
                continue
            }
            let isRepeat = repeats(entry)
            if !isRepeat, last[item.id] != entry {
                counts.completedAgain += 1
                continue
            }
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
            let here = TodoistExisting.CompletedTask(title: Self.key(named.title), second: TodoistCompleted.second(of: entry.completedAt))
            if let left = standIns[here], left > 0 {
                standIns[here] = left - 1
                counts.sameTitleAndMoment += 1
                continue
            }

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
            if let parentID = item.parentID, parentID != item.id, let parent = allItems[parentID]?.content ?? listedTitles[parentID] {
                first.append("Under: \(TaskLimits.clampedTitle(TaskLimits.singleLine(parent)))")
            }
            if let description = Self.description(of: item) { notes.append(description) }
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
        if existing.brought.isEmpty, counts.sameTitleAndMoment > 0 { plan.account?.secondDevice = true }
    }


    mutating func planFilters() {
        var projects: [String: [String?]] = [:]
        var trees: [String: [String?]] = [:]
        func groups(under id: String) -> [String?] {
            (groupOf[id].map { [$0] } ?? []) + (projectChildren[id] ?? []).flatMap { groups(under: $0.id) }
        }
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
        context.tasksWearSectionLabels = options.sectionsAsLabels
            && openItems.values.contains { $0.sectionID.map { sectionsByID[$0] != nil } ?? false }
        var names = Set<String>()
        let live = account.filters.filter { !$0.isDeleted }
        let ordered = Mapping0923.ordered(live.filter { !$0.isWorkspace }) { ($0.order, $0.orderKey, $0.id) }
            + Mapping0923.ordered(live.filter(\.isWorkspace)) { ($0.order, $0.orderKey, $0.id) }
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
        report.secondDevice = existing.brought.isEmpty && !plan.skipped.isEmpty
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
