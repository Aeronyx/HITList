import Foundation
import SwiftData
import HITListCore

/// The three tools that only read (brief 222): get_overview, find_tasks, get_tasks.
///
/// Most of a grown store is completed tasks (George's holds 4,774), so none of them reads those to answer about the open
/// ones, and a page of completed tasks reads that page: which of them Claude may see is told from the tasks of the label the
/// rule goes by (`Seen`), and the rule itself is asked again of each one shown.
extension ClaudeToolHandler {
    // MARK: get_overview

    func getOverview(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        _ = try ClaudeArguments.given(arguments, to: ClaudeTools.getOverview)
        return .answer(.object(Self.fitted(overview: try overview(of: try visibleTasks(openOnly: true)))))
    }

    /// `open`: every open task Claude may see, sub-tasks among them.
    func overview(of open: [TaskItem]) throws -> ClaudeAnswer.Fields {
        let tasks = open.filter { !$0.isSubtask }
        var answer: ClaudeAnswer.Fields = [
            "now": .string(ClaudeDates.moment(now, calendar: calendar)),
            "weekday": .string(ClaudeDates.weekday(now, calendar: calendar)),
            "time_zone": .string(calendar.timeZone.identifier),
            "week_starts": .string(RepeatWords.weekdays[max(1, min(7, weekStart)) - 1]),
        ]
        if rule.mode == .onlyShared {
            answer["you_see"] = .string("only tasks with the label @\(rule.sharedLabel): the user chose this, and what you add gets it"
                + (open.isEmpty ? ". No open task has it yet" : ""))
        }
        answer["open_tasks"] = .object(counts(of: tasks))
        let switches = tasks.filter(Flipboard.isMember)
        if !switches.isEmpty {
            let due = switches.filter { Flipboard.side(of: $0, now: now, calendar: calendar) == .red }.count
            answer["flipboard"] = ["due": .int(due), "done_for_now": .int(switches.count - due)]
        }
        let known = try known(open: open)
        answer["groups"] = .array(try groupRows(tasks, known))
        let labels = try labelRows(tasks, known)
        if !labels.isEmpty { answer["labels"] = .array(labels) }
        let filters = try visibleFilters(known).map { filter in
            Self.listRow(filter.name, ["query": .string(filter.query)], color: filter.colorHex, id: filter.id)
        }
        if !filters.isEmpty { answer["filters"] = .array(filters) }
        let boards = try boardRows()
        if !boards.isEmpty { answer["switchboards"] = .array(boards) }
        answer["may_delete_and_organize"] = .bool(mayOrganize)
        return answer
    }

    /// As find_tasks would count them. No task is in two of the first: one due at 9 this morning is overdue, and not due today too.
    /// A deadline is told only where one has passed or is near, as no list by date has it.
    private func counts(of tasks: [TaskItem]) -> ClaudeAnswer.Fields {
        func count(_ filter: String) -> ClaudeAnswer {
            let query = try? FilterQuery(filter, calendar: calendar, now: now)
            return .int(query?.apply(to: tasks, now: now, calendar: calendar).count ?? 0)
        }
        var counts: ClaudeAnswer.Fields = ["total": count("all"), "overdue": count("overdue"), "due_today": count("today & !overdue"),
                                           "no_date": count("no date")]
        for (name, filter) in [("deadline_passed", "deadline before: today"), ("deadline_within_7_days", "deadline: today..+7 days")] {
            let deadlines = count(filter)
            if deadlines != 0 { counts[name] = deadlines }
        }
        return counts
    }

    /// Whether the app's lists show it as a task (a Flipboard switch only once it is one of today's).
    private func isListed(_ task: TaskItem) -> Bool {
        FlipboardSwitch.listing(for: task, now: now, calendar: calendar) != .hidden
    }

    /// The Inbox, then the Groups Claude may know of, in the app's order.
    private func groupRows(_ tasks: [TaskItem], _ known: Known) throws -> [ClaudeAnswer] {
        var counts: [UUID: Int] = [:], inbox = 0
        for task in tasks where isListed(task) {
            if let id = task.project?.id { counts[id, default: 0] += 1 } else { inbox += 1 }
        }
        let rows = try groups().filter { known.groups.contains($0.id) }.map { group in
            Self.listRow(group.name, ["open": .int(counts[group.id] ?? 0)], color: group.colorHex, id: group.id)
        }
        return [["name": .string(InboxGroup.name), "open": .int(inbox)]] + rows
    }

    private func labelRows(_ tasks: [TaskItem], _ known: Known) throws -> [ClaudeAnswer] {
        var counts: [UUID: Int] = [:]
        for task in tasks {
            let listed = isListed(task)
            // The Flipboard's own label counts every switch, as its list in the app shows them all.
            for label in task.labels ?? [] where listed || FlipboardSwitch.hasLabel([label.name]) { counts[label.id, default: 0] += 1 }
        }
        return try labels().filter { known.labels.contains($0.id) }.map { label in
            Self.listRow(label.name, ["open": .int(counts[label.id] ?? 0)], color: label.colorHex, id: label.id)
        }
    }

    /// A list of the overview: its color where it has one, and not the gray that is none.
    private static func listRow(_ name: String, _ more: ClaudeAnswer.Fields, color hex: String, id: UUID) -> ClaudeAnswer {
        var row: ClaudeAnswer.Fields = ["name": .string(name)]
        row.add(more)
        let color = colorName(hex)
        if color != "gray" { row["color"] = .string(color) }
        row["id"] = .string(id.uuidString)
        return .object(row)
    }

    private func boardRows() throws -> [ClaudeAnswer] {
        try visibleBoards().map { board in
            let switches = Flipboard.switches(on: board).filter(isVisible)
            var row = settings(of: board)
            row["switches"] = .int(switches.count)
            row["due"] = .int(switches.filter { Flipboard.side(of: $0, now: now, calendar: calendar) == .red }.count)
            row["id"] = .string(board.id.uuidString)
            return .object(row)
        }
    }

    /// An overview stays under the limit too: nobody has so many labels, and should they, the last are left out and counted.
    static func fitted(overview: ClaudeAnswer.Fields) -> ClaudeAnswer.Fields {
        var overview = overview
        func isTooLong() -> Bool { ClaudeAnswer.length(ClaudeAnswer.object(overview).text) > ClaudeAnswer.limit }
        for name in ["labels", "filters", "groups", "switchboards"] {
            var left = 0
            while isTooLong(), case .array(let rows)? = overview[name], !rows.isEmpty {
                let kept = rows.count / 2
                left += rows.count - kept
                overview[name] = .array(Array(rows.prefix(kept)))
                overview["\(name)_left_out"] = .int(left)
            }
        }
        return overview
    }

    // MARK: What Claude may know of

    /// The Groups in the app's order; those of one place by name, so that every answer has the same.
    func groups() throws -> [Project] {
        try context.fetch(FetchDescriptor<Project>()).sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    func labels() throws -> [TaskLabel] {
        try context.fetch(FetchDescriptor<TaskLabel>()).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The saved filters in the app's order, those Claude may not know of among them (`visibleFilters`).
    func filters() throws -> [SavedFilter] {
        try context.fetch(FetchDescriptor<SavedFilter>()).sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    func visibleBoards() throws -> [Switchboard] { try Flipboard.switchboards(in: context).filter { isSeen($0.switches) } }

    /// The Groups and labels Claude may know of (`isSeen`), by their ids. Most have an open task it sees; only of the others are
    /// the tasks looked at.
    struct Known {
        var groups: Set<UUID>
        var labels: Set<UUID>
    }

    func known(open given: [TaskItem]? = nil) throws -> Known {
        let open = try given ?? visibleTasks(openOnly: true)
        var known = Known(groups: Set(open.compactMap { $0.project?.id }), labels: Set(open.flatMap { ($0.labels ?? []).map(\.id) }))
        for group in try groups() where !known.groups.contains(group.id) && isSeen(group.tasks) { known.groups.insert(group.id) }
        for label in try labels() where !known.labels.contains(label.id) && isSeen(label.tasks) { known.labels.insert(label.id) }
        return known
    }

    /// The saved filters that speak of nothing Claude can't see: neither the query nor the name has a Group or a label in it
    /// that holds only hidden tasks. One that Claude deleted, and that stays for such tasks, is no secret by its name: Claude was told
    /// which filters ask for it, and "no such filter" was the answer when it went on to mend one.
    func visibleFilters(_ known: Known) throws -> [SavedFilter] {
        let hiddenGroups = try groups().filter { !known.groups.contains($0.id) }.map(\.name)
        let hiddenLabels = try labels().filter { !known.labels.contains($0.id) }.map(\.name) + [rule.hiddenLabel]
        // Read only where a filter speaks of a hidden one.
        lazy var stayed = deleted.stayed(now: now)
        func isSecret(_ name: String, _ kind: ClaudeListFields.Kind) -> Bool {
            if kind == .label, rule.hides(label: name) { return true }
            return !stayed.contains { $0.kind == kind.rawValue && Self.isSameName($0.name, name) }
        }
        func tells(_ filter: SavedFilter, _ hidden: [String], _ kind: ClaudeListFields.Kind, askedFor patterns: [String]) -> Bool {
            hidden.contains { name in
                let isSpokenOf = patterns.contains { FilterQuery.isNamed(name, by: $0) }
                    || Self.speaks(of: name, filter.name) || Self.speaks(of: name, filter.query)
                return isSpokenOf && isSecret(name, kind)
            }
        }
        return try filters().filter { filter in
            let names = try? FilterQuery(filter.query, calendar: calendar, now: now).namesInIt
            return !tells(filter, hiddenGroups, .group, askedFor: names?.groups ?? [])
                && !tells(filter, hiddenLabels, .label, askedFor: names?.labels ?? [])
        }
    }

    /// Whether `name` stands in `text` as words of its own, whatever its case.
    static func speaks(of name: String, _ text: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        var rest = text[...]
        while let found = rest.range(of: name, options: [.caseInsensitive, .diacriticInsensitive]) {
            let before = found.lowerBound == text.startIndex ? nil : text[text.index(before: found.lowerBound)]
            let after = found.upperBound == text.endIndex ? nil : text[found.upperBound]
            func isPartOfAWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
            if !isPartOfAWord(before), !isPartOfAWord(after) { return true }
            rest = text[text.index(after: found.lowerBound)...]
        }
        return false
    }

    /// Which tasks Claude may see, without reading them: told from the tasks of the labels the rule goes by, which are few
    /// beside all there are. What is under a task goes with it.
    struct Seen {
        fileprivate let ids: Set<PersistentIdentifier>
        /// `ids` are the ones seen; else the ones hidden.
        fileprivate let areSeen: Bool

        func contains(_ id: PersistentIdentifier) -> Bool { ids.contains(id) == areSeen }
    }

    func seen() throws -> Seen {
        let labels = try context.fetch(FetchDescriptor<TaskLabel>())
        func withAllBelow(_ tasks: [TaskItem], except hidden: Set<PersistentIdentifier> = []) -> Set<PersistentIdentifier> {
            var ids = Set<PersistentIdentifier>(), left = tasks
            while let task = left.popLast() {
                guard !hidden.contains(task.persistentModelID), ids.insert(task.persistentModelID).inserted else { continue }
                left += task.subtasks ?? []
            }
            return ids
        }
        let hidden = withAllBelow(labels.filter { rule.hides(label: $0.name) }.flatMap { $0.tasks ?? [] })
        guard rule.mode == .onlyShared else { return Seen(ids: hidden, areSeen: false) }
        let shared = labels.filter { ClaudeAccessRule.isSameLabel($0.name, rule.sharedLabel) }.flatMap { $0.tasks ?? [] }
        return Seen(ids: withAllBelow(shared.filter { $0.parent == nil }, except: hidden), areSeen: true)
    }

    // MARK: find_tasks

    /// What find_tasks was asked.
    private struct Question {
        enum Scope: String { case open, completed, any }
        /// By due date, and what is completed by when it was; the same within each priority; or by when a task was added.
        enum Sort: String { case due, priority, oldest, newest }

        var query: FilterQuery?
        var sort = Sort.due
        /// The query as it was given.
        var filter = ""
        /// The words to look for, and the search as it was given.
        var words: [String] = []
        var search = ""
        var scope = Scope.open
        /// Nobody said which: with a search, what is completed is then pointed at.
        var isScopeGiven = false
        /// When a completed task was completed, and those two as they were read.
        var from: Date?
        var before: Date?
        var period: ClaudeAnswer.Fields = [:]
        var limit = ClaudeTools.defaultLimit
        var offset = 0
    }

    func findTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let given = try ClaudeArguments.given(arguments, to: ClaudeTools.findTasks)
        let question = try question(given)
        let (open, unlisted) = question.scope == .completed ? ([], 0) : try openMatches(question)
        let completed = question.scope == .open ? Completed() : try completedMatches(question)
        let total = open.count + completed.count

        var answer: ClaudeAnswer.Fields = [
            "today": .string(ClaudeDates.weekday(now, calendar: calendar) + " " + ClaudeDates.day(now, calendar: calendar)),
        ]
        answer.add(question.period)
        answer["total"] = .int(total)
        let last = min(total, question.offset + question.limit)
        var page = Array(open.dropFirst(question.offset).prefix(question.limit))
        if last > open.count {
            let range = max(0, question.offset - open.count)..<(last - open.count)
            page += try completed.tasks(range, in: context).filter(isVisible)
        }
        // Said before the rows, and taken from their room: a filter may be long, and its names many.
        answer["not_found"] = try question.query.flatMap { try notFound(in: $0) }
        var notes = question.offset == 0 ? try notes(on: question, found: total) : []
        if unlisted > 0, question.offset == 0 { notes.append(Self.note(onUnlisted: unlisted, filter: question.filter)) }
        var rows: [ClaudeAnswer] = [], shown = 0
        var room = Self.room - ClaudeAnswer.length(ClaudeAnswer.object(answer).text) - notes.reduce(0) { $0 + Self.size($1) }
        for task in page {
            var fields = row(task)
            if question.sort == .oldest || question.sort == .newest { fields["added"] = .string(ClaudeDates.day(task.createdAt, calendar: calendar)) }
            let row = ClaudeAnswer.object(fields)
            room -= ClaudeAnswer.length(row.text) + 1
            guard room > 0 else { break }
            rows.append(row)
            shown += 1
        }
        // One hidden since its id was told off is passed over, never shown and never waited for.
        let next = shown < page.count ? question.offset + shown : last
        if question.offset > 0 || next < total {
            answer["shown"] = .string(rows.isEmpty ? "none" : "\(question.offset + 1) to \(question.offset + rows.count)")
        }
        if next < total { answer["next_offset"] = .int(next) }
        if !notes.isEmpty { answer["note"] = .string(notes.joined(separator: " ")) }
        answer["tasks"] = .array(rows)
        return .answer(.object(answer))
    }

    private func question(_ given: [String: JSONValue]) throws -> Question {
        var question = Question()
        if let value = given["filter"] {
            guard let filter = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                throw ToolError("filter is text, such as \"today | overdue\".")
            }
            guard filter.count <= 2_000 else { throw ToolError("filter is \(filter.count) characters long; at most 2,000 are read.") }
            question.query = filter.isEmpty ? nil : try query(filter)
            question.filter = filter
        }
        if let value = given["search"] {
            guard let words = value.stringValue else { throw ToolError("search is text: the words to look for.") }
            // Quotes stand round what is looked for, and are no letters of it.
            let quotes = CharacterSet(charactersIn: "\"“”„«»'‘’`")
            question.search = words
            question.words = TaskOrdering.searchWords(words.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: quotes) }.joined(separator: " "))
        }
        if let value = given["sort"] {
            guard let sort = Question.Sort(rawValue: value.stringValue?.trimmingCharacters(in: .whitespaces).lowercased() ?? "") else {
                throw ToolError("sort is \"due\", \"priority\", \"oldest\" or \"newest\".")
            }
            question.sort = sort
        }
        if let value = given["completed"] {
            // "completed": true, as another list's tool has it.
            let word = value.boolValue.map { $0 ? "completed" : "open" } ?? value.stringValue ?? ""
            guard let scope = Question.Scope(rawValue: word.trimmingCharacters(in: .whitespaces).lowercased()) else {
                throw ToolError("completed is \"open\", \"completed\" or \"any\".")
            }
            question.scope = scope
            question.isScopeGiven = true
        }
        for name in ["completed_from", "completed_to"] {
            guard let value = given[name] else { continue }
            let day = try day(value, name)
            if name == "completed_from" { question.from = day.start } else { question.before = day.end }
            question.period[name] = .string(dateText(day.start, hasTime: day.hasTime))
        }
        if question.from != nil || question.before != nil {
            guard !question.isScopeGiven || question.scope != .open else {
                throw ToolError("completed_from and completed_to are about completed tasks: leave out completed, or give \"completed\" "
                    + "or \"any\".")
            }
            if !question.isScopeGiven { question.scope = .completed }
            question.isScopeGiven = true
            if let from = question.from, let before = question.before, from >= before {
                throw ToolError("completed_from is after completed_to.")
            }
        } else if !question.isScopeGiven, question.query?.mentionsCompleted == true {
            // "completed & #Work" says it in the filter.
            question.scope = .any
            question.isScopeGiven = true
        }
        if let value = given["limit"] {
            guard let limit = value.intValue, limit >= 1 else { throw ToolError("limit is a number from 1 to \(ClaudeTools.maxLimit).") }
            question.limit = min(limit, ClaudeTools.maxLimit)
        }
        if let value = given["offset"] {
            guard let offset = value.intValue, offset >= 0 else { throw ToolError("offset is a number, 0 for the first row.") }
            question.offset = offset
        }
        return question
    }

    /// A filter read by the app's parser, or its own words on why it can't be.
    func query(_ filter: String) throws -> FilterQuery {
        do {
            return try FilterQuery(filter, calendar: calendar, now: now)
        } catch let error as FilterQueryError {
            // The parser says why; here there is another way.
            if error.message.hasPrefix("Sub-tasks stay inside their task") {
                throw ToolError("A filter can't ask for sub-tasks, which stay inside their task: a search finds them, and get_tasks gives a task's own.")
            }
            throw ToolError("The filter can't be read: \(error.message). It looks like \"(today | overdue) & p1\" or \"#Work & 7 days\".")
        }
    }

    /// The day or the moment a completion is asked for by: from its start, and up to its end.
    private func day(_ value: JSONValue, _ name: String) throws -> (start: Date, end: Date, hasTime: Bool) {
        let words = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", given = "\"\(ClaudeArguments.shown(words))\""
        let parser = DateExpressionParser(calendar: calendar, now: now, weekStart: weekStart)
        guard let phrase = ClaudeDates.quickAddWords(words, calendar: calendar), let read = parser.parse(phrase.lowercased()) else {
            throw ToolError("\(name) can't be read: \(given). Give a day such as \"2026-12-21\", \"yesterday\" or \"last monday\".")
        }
        let start = read.hasTime ? read.date : calendar.startOfDay(for: read.date)
        // Words mean the next one, as they do of a date to come: "monday", "dec 21" once it is past. Only a year said with it
        // makes a day still to come the end of a time that was meant: "2026-12-31", for all of December.
        guard start <= now || (name == "completed_to" && words.contains(#/\d{4}/#)) else {
            throw ToolError("\(name) is still to come: \(given) is \(dateText(read.date, hasTime: read.hasTime)) here. Give a day that has "
                + "been, such as \"2026-12-21\" or \"last monday\".")
        }
        let end = read.hasTime ? read.date.addingTimeInterval(60) : calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return (start, end, read.hasTime)
    }

    /// The open tasks that match, in the filters' order; and how many Flipboard switches match too but are not listed.
    private func openMatches(_ question: Question) throws -> (listed: [TaskItem], unlisted: Int) {
        let open = try visibleTasks(openOnly: true)
        let tasks = open.filter { !$0.isSubtask }
        guard !question.words.isEmpty else {
            // The app's own rule for a list: a Flipboard switch is in it only where the filter names the Flipboard.
            let found = question.query.map { $0.apply(to: tasks, now: now, calendar: calendar) }
                ?? FilterQuery.defaultSort(tasks.filter(isListed), now: now, calendar: calendar)
            let listed = Self.sorted(found, question.sort)
            let switches = tasks.filter(Flipboard.isMember)
            let matching = question.query.map { $0.apply(to: switches, now: now, calendar: calendar, flipboardRule: false) } ?? switches
            let ids = Set(listed.map(\.persistentModelID))
            return (listed, matching.filter { !ids.contains($0.persistentModelID) }.count)
        }
        // A search looks through switches and sub-tasks too: what the person speaks of is there, wherever it is kept.
        let matching = question.query.map { $0.apply(to: tasks, now: now, calendar: calendar, flipboardRule: false) } ?? tasks
        let ids = Set(matching.map(\.persistentModelID))
        let below = open.filter { task in task.parent.map { question.query == nil || ids.contains($0.persistentModelID) } ?? false }
        let found = (matching + below).filter { TaskOrdering.matchesSearch($0, words: question.words) }
        return (Self.sorted(FilterQuery.defaultSort(found, now: now, calendar: calendar, flipboardRule: false), question.sort), 0)
    }

    /// By priority or by when they were added, those of one priority or one moment by their due dates still.
    private static func sorted(_ tasks: [TaskItem], _ sort: Question.Sort) -> [TaskItem] {
        guard sort != .due else { return tasks }
        let places = tasks.enumerated().sorted { a, b in
            if sort == .priority {
                guard a.element.priority != b.element.priority else { return a.offset < b.offset }
                return a.element.priority < b.element.priority
            }
            guard a.element.createdAt != b.element.createdAt else { return a.offset < b.offset }
            return (a.element.createdAt < b.element.createdAt) == (sort == .oldest)
        }
        return places.map(\.element)
    }

    /// "Today" has its routines too, on the Flipboard: a list that leaves them out says so, and how to have them.
    private static func note(onUnlisted count: Int, filter: String) -> String {
        let theirs = filter.isEmpty ? "@\(Flipboard.labelName)" : "(\(filter)) & @\(Flipboard.labelName)"
        guard count > 1 else { return "A Flipboard switch matches too and is not in this list: the filter \(theirs) has it." }
        return "\(count) Flipboard switches match too and are not in this list: the filter \(theirs) has them."
    }

    /// The completed tasks that match, the last completed first: known by their ids, read a page at a time.
    private struct Completed {
        var ids: [PersistentIdentifier] = []
        var count: Int { ids.count }

        @MainActor
        func tasks(_ range: Range<Int>, in context: ModelContext) throws -> [TaskItem] {
            let page = Array(ids[range.clamped(to: 0..<ids.count)])
            var wanted = FetchDescriptor<TaskItem>(predicate: #Predicate { page.contains($0.persistentModelID) })
            wanted.relationshipKeyPathsForPrefetching = [\.labels, \.parent, \.project, \.subtasks]
            let tasks = Dictionary(try context.fetch(wanted).map { ($0.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
            return page.compactMap { tasks[$0] }
        }
    }

    /// `subtasks`: the sub-tasks alone, which are in a list only where words are looked for.
    private func completedMatches(_ question: Question, subtasks: Bool = false) throws -> Completed {
        var order = [SortDescriptor(\TaskItem.completedAt, order: .reverse), SortDescriptor(\TaskItem.createdAt, order: .reverse)]
        switch question.sort {
        case .due: break
        case .priority: order.insert(SortDescriptor(\TaskItem.priority), at: 0)
        case .oldest, .newest: order = [SortDescriptor(\TaskItem.createdAt, order: question.sort == .oldest ? .forward : .reverse)]
        }
        var wanted = FetchDescriptor<TaskItem>(predicate: Self.completed(question, subtasks: subtasks), sortBy: order)
        // Ids in an order are the store's to give, not those of rows still to be saved; the app saves each as it is made.
        wanted.includePendingChanges = false
        let seen = try seen()
        guard let query = question.query else {
            return Completed(ids: try context.fetchIdentifiers(wanted).filter(seen.contains))
        }
        // A filter is judged in memory, as the app judges it. These have to be read.
        wanted.relationshipKeyPathsForPrefetching = [\.labels, \.parent, \.project]
        let tasks = try context.fetch(wanted).filter { seen.contains($0.persistentModelID) }
        let matching = tasks.filter { query.matches($0.parent ?? $0, now: now, calendar: calendar, flipboardRule: false) }
        return Completed(ids: matching.map(\.persistentModelID))
    }

    /// Completed, in its own right unless words are looked for, holding every word, and completed in this time. In small steps:
    /// one long expression is more than GitHub's compiler checks.
    private static func completed(_ question: Question, subtasks: Bool) -> Predicate<TaskItem> {
        var predicate = #Predicate<TaskItem> { task in task.isCompleted }
        if subtasks {
            predicate = #Predicate<TaskItem> { task in task.isCompleted && task.parent != nil }
        } else if question.words.isEmpty {
            predicate = #Predicate<TaskItem> { task in task.isCompleted && task.parent == nil }
        }
        for word in question.words {
            let earlier = predicate
            predicate = #Predicate<TaskItem> { task in
                earlier.evaluate(task) && (task.title.localizedStandardContains(word) || task.notes.localizedStandardContains(word))
            }
        }
        let never = Date.distantFuture, ever = Date.distantPast
        if let from = question.from {
            let earlier = predicate
            predicate = #Predicate<TaskItem> { task in earlier.evaluate(task) && (task.completedAt ?? ever) >= from }
        }
        if let before = question.before {
            let earlier = predicate
            predicate = #Predicate<TaskItem> { task in earlier.evaluate(task) && (task.completedAt ?? never) < before }
        }
        return predicate
    }

    /// The Groups and labels a filter names that Claude sees no such of, as they are written in a filter. One with only hidden
    /// tasks in it is among them, like one that never was. Nil for none.
    func notFound(in query: FilterQuery, _ known: Known? = nil) throws -> ClaudeAnswer? {
        let names = query.namesInIt
        // The name first: only of one that has it are the tasks looked at.
        let groups = names.groups.isEmpty ? [] : try groups(), labels = names.labels.isEmpty ? [] : try labels()
        func isThere(_ pattern: String, _ group: Project) -> Bool {
            FilterQuery.isNamed(group.name, by: pattern) && known.map { $0.groups.contains(group.id) } ?? isSeen(group.tasks)
        }
        func isThere(_ pattern: String, _ label: TaskLabel) -> Bool {
            FilterQuery.isNamed(label.name, by: pattern) && known.map { $0.labels.contains(label.id) } ?? isSeen(label.tasks)
        }
        let missing = names.groups.filter { name in !groups.contains { isThere(name, $0) } }.map { "#" + $0 }
            + names.labels.filter { name in !labels.contains { isThere(name, $0) } }.map { "@" + $0 }
        return missing.isEmpty ? nil : .array(missing.map(ClaudeAnswer.string))
    }

    /// The days of a filter that were given without a year, as they were read: "due before: oct 27", asked in December, is about the
    /// October to come and finds all that is late, and that was taken for what October left undone.
    func note(onDaysOf query: FilterQuery?) -> String? {
        let days = query?.daysWithoutAYear(now: now, calendar: calendar) ?? []
        guard !days.isEmpty else { return nil }
        let read = days.map { words, day in
            // Of a month the day is its first.
            let isAMonth = !words.contains(where: \.isNumber)
            return "\"\(words)\" is \(ClaudeDates.day(day, calendar: calendar).prefix(isAMonth ? 7 : 10))"
        }
        return read.joined(separator: " and ") + " here: give the year for another."
    }

    /// What the rows alone would leave a reader to guess, and only where it is so. `found`: how many tasks match.
    private func notes(on question: Question, found: Int) throws -> [String] {
        var notes = [note(onDaysOf: question.query)].compactMap { $0 }
        if let meant = FilterQuery.withoutCommas(question.filter) {
            notes.append("A comma means \"and\" here. For \"or\" the filter is: \(meant)")
        } else if let groups = question.query?.groupsAtOnce, !groups.isEmpty {
            notes.append("A task is in one Group at most, so nothing matches \(groups.joined(separator: " & ")): | is or, as in \(groups.joined(separator: " | ")).")
        }
        if found == 0, let meant = FilterQuery.meant(bySearch: question.search) {
            notes.append("In search, | and & are letters to look for. As a filter it is: \(meant)")
        }
        if question.scope != .open, question.from == nil, question.before == nil, question.query?.asksForDueDays == true {
            notes.append("A day in the filter is a due date: completed_from and completed_to ask for when a task was completed.")
        }
        if question.scope == .completed { notes += try unlisted(of: question) }
        if !question.words.isEmpty, !question.isScopeGiven {
            var asked = question
            asked.scope = .completed
            let count = try completedMatches(asked).count
            if count == 1 { notes.append("A completed task matches too: completed \"any\" lists it.") }
            if count > 1 { notes.append("\(count) completed tasks match too: completed \"any\" lists them.") }
        }
        return notes
    }

    /// What was done and is not among the completed tasks: sub-tasks, and all that repeats, of those Claude sees.
    private func unlisted(of question: Question) throws -> [String] {
        let subtasks = question.words.isEmpty ? try completedMatches(question, subtasks: true).count : 0
        let repeating = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted && $0.recurrence != nil })).filter(isVisible)
        var missing: [String] = []
        if subtasks > 0 { missing.append("\(subtasks) completed sub-task\(subtasks == 1 ? "" : "s") (a search finds \(subtasks == 1 ? "it" : "them"))") }
        if !repeating.isEmpty { missing.append("tasks and switches that repeat (done, they move on, and HITList keeps no record of it)") }
        guard !missing.isEmpty else { return [] }
        let isASwitchDone = repeating.contains { Flipboard.side(of: $0, now: now, calendar: calendar) == .green }
        return ["Not in this list: " + missing.joined(separator: ", and ") + "."
            + (isASwitchDone ? " The filter @\(Flipboard.labelName) has the switches that are done for now." : "")]
    }

    // MARK: get_tasks

    func getTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let given = try ClaudeArguments.given(arguments, to: ClaudeTools.getTasks)
        let ids = try ClaudeArguments.items(given["ids"], of: ClaudeTools.getTasks, "ids", "ids")
        guard !ids.isEmpty else { throw ToolError("get_tasks needs at least one id, from find_tasks.") }
        var found = 0
        let rows = ids.map { value -> ClaudeAnswer.Fields in
            do {
                let task = try visibleTask(value)
                found += 1
                return whole(task)
            } catch {
                return ["id": .string(ClaudeArguments.shown(value.stringValue ?? "")), "error": .string(Self.message(of: error))]
            }
        }
        return .answer(["tasks": .array(Self.fitted(rows).map(ClaudeAnswer.object))], isError: found == 0)
    }

    // MARK: One task by its id

    /// The visible task with this id; a hidden one is "no task", exactly like a missing one.
    func visibleTask(_ value: JSONValue?) throws -> TaskItem { try visibleTask(try ClaudeArguments.id(value)) }

    func visibleTask(_ id: UUID) throws -> TaskItem {
        guard let task = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first(where: isVisible) else {
            throw ToolError.noTaskThere
        }
        return task
    }
}
