import Foundation
import SwiftData
import HITListCore

/// "Ask HITList" (brief 216): a request in plain words in, a short plain answer out. The one Shortcuts action
/// (`AskHITListIntent`) through which Claude Duet reaches HITList on a Mac.
///
/// It is the connector with other words around it. Every read and every write goes through `ClaudeToolHandler`, made
/// for each request with Settings → Claude's rule as it is at that moment: the same tasks hidden, the same writes, the
/// same lines in the sync log and the same Undo toast as for Claude Desktop. There is no other way from here to the
/// store. With Claude integration off, nothing is read, kept or logged.
///
/// What was asked is read by core's `ClaudeAskRequest`; which task a title means is core's `ClaudeAskMeaning`; what is
/// answered is written by `ClaudeAskReply` from the connector's own JSON.
///
/// The rule above all (second round): a request that names a task changes that very task or nothing. A title is taken only
/// when it is the same text; what is like it is offered by number. What was done from here within the hour is remembered
/// (`ClaudeSettings.lastWrites`), so that the same request asked again is told so and never done to another task.
@MainActor
struct ClaudeAsk {
    let settings: ClaudeSettings
    /// The handler for a rule, on the app's store; throws when the app has none to give (`IntentFailure`).
    let handler: @MainActor (ClaudeAccessRule) throws -> ClaudeToolHandler

    init(settings: ClaudeSettings = ClaudeSettings(),
         handler: @escaping @MainActor (ClaudeAccessRule) throws -> ClaudeToolHandler = { rule in
             .live(context: try IntentStore.context(), rule: rule, door: .shortcut)
         }) {
        self.settings = settings
        self.handler = handler
    }

    /// Always an answer in words, trouble too: an assistant told only that a shortcut stopped with an error says it may
    /// have done part of its work.
    func answer(_ request: String?) -> String {
        guard settings.isAllowed else { return ClaudeAskReply.off }
        do {
            let handler = try self.handler(settings.rule)
            let answer = try Conversation(handler: handler, settings: settings)
                .answer(ClaudeAskRequest(request, now: handler.now, calendar: handler.calendar))
            return ClaudeAskReply.given(answer)
        } catch let failure as IntentFailure {
            return String(localized: failure.localizedStringResource)
        } catch {
            return ClaudeAskReply.failed
        }
    }
}

/// One request answered.
@MainActor
private struct Conversation {
    let handler: ClaudeToolHandler
    let settings: ClaudeSettings
    let reply: ClaudeAskReply

    init(handler: ClaudeToolHandler, settings: ClaudeSettings) {
        self.handler = handler
        self.settings = settings
        reply = ClaudeAskReply(rule: handler.rule, now: handler.now, calendar: handler.calendar)
    }

    func answer(_ request: ClaudeAskRequest) throws -> String {
        // An hour on, the last list is not only refused but gone.
        if let last = settings.lastList, !last.isFresh(at: handler.now) { settings.lastList = nil }
        switch request {
        case .help:
            let today = try rows(of: .today)
            return give(reply.help(today.items, total: today.total, late: today.late, nothingIsShared: try nothingIsShared(today.total)), today)
        case .list(let list, let words): return try listed(list, orWords: words)
        case .more: return more()
        // An empty search is a list too: a number then means nothing, not a task of the list before.
        case .find(let words): return try found(words) ?? give(reply.found([], total: 0, completed: 0), Listed(items: [], total: 0))
        case .words(let words): return try found(words) ?? reply.unknown
        case .add(let text, let description): return add(text, description)
        case .severalAtOnce(let verb): return reply.oneAtATime(verb)
        case .done(let target): return try change(target, to: .done, complete)
        case .show(let target): return try show(target)
        case .move(let changes): return try move(changes)
        case .rename(let changes): return try rename(changes)
        case .incomplete(let verb): return reply.incomplete(verb)
        case .refused: return reply.neverFromHere
        }
    }

    // MARK: Through the connector

    /// A tool's answer; nil when it refused.
    private func call(_ tool: String, _ arguments: [String: JSONValue]) -> JSONValue? {
        let result = handler.call(tool, arguments)
        return result.isError ? nil : try? JSONValue.decode(Data(result.text.utf8))
    }

    private func item(_ json: JSONValue?) -> ClaudeAskItem? { json.flatMap { ClaudeAskItem($0, calendar: handler.calendar) } }

    /// The task with this id in full, or nil: gone, or hidden from Claude, which look alike.
    private func item(withID id: String) -> ClaudeAskItem? { item(call(ClaudeTools.getTask, ["id": .string(id)])) }

    private func items(_ tasks: [TaskItem]) -> [ClaudeAskItem] { tasks.compactMap { item(handler.json($0, full: false)) } }

    // MARK: Lists

    /// A list's tasks, as many as one list keeps, and how many there are.
    private struct Listed {
        var items: [ClaudeAskItem]
        var total: Int
        /// Of all of them, how many are overdue.
        var late: Int?
    }

    /// `words`: the list was asked for with "find" or "show", so its words may be a title's too. With nothing in the list
    /// they are looked for before anything is said to be missing; with something, it is said that titles have them.
    private func listed(_ list: ClaudeAskList, orWords words: String?) throws -> String {
        guard let listed = try listed(list) else { return reply.unreadableFilter }
        var inWords = 0
        if let words {
            if listed.total == 0, let found = try found(words) { return found }
            let ids = Set(listed.items.map(\.id))
            // Past the longest list there is, which of them are in it is not known.
            if listed.total == listed.items.count { inWords = try openTasks().filter { !ids.contains($0.id.uuidString) && hasWords(words, $0) }.count }
        }
        return give(reply.list(list, listed.items, total: listed.total, late: listed.late,
                               nothingIsShared: try nothingIsShared(listed.total), inWords: inWords), listed)
    }

    private func listed(_ list: ClaudeAskList) throws -> Listed? {
        guard case .filter(let filter) = list else { return try rows(of: list) }
        guard let json = call(ClaudeTools.listTasks, ["filter": .string(filter), "limit": .int(ClaudeTools.maxLimit)]) else { return nil }
        return Listed(items: json["tasks"]?.arrayValue?.compactMap(item) ?? [], total: json["total"]?.intValue ?? 0)
    }

    /// One of the app's own screens, of the tasks Claude may see: the screen's tasks in its order, so a Flipboard switch
    /// is on it only where the app lists it.
    private func rows(of list: ClaudeAskList) throws -> Listed {
        let open = try handler.visibleTasks(openOnly: true), now = handler.now, calendar = handler.calendar
        func filtered(_ query: String, _ tasks: [TaskItem]) throws -> [TaskItem] {
            try FilterQuery(query, calendar: calendar, now: now).apply(to: tasks, now: now, calendar: calendar)
        }
        let tasks: [TaskItem]
        switch list {
        case .today:
            let today = TaskOrdering.today(open, now: now, calendar: calendar)
            tasks = today.overdue + today.today
        case .overdue: tasks = try filtered("overdue", open)
        case .inbox: tasks = TaskOrdering.inbox(open, now: now, calendar: calendar)
        case .upcoming:
            tasks = try filtered("today | due after: today", open.filter { UpcomingDays.isScheduled($0, now: now, calendar: calendar) })
        case .filter(let filter): tasks = try filtered(filter, open)
        }
        return Listed(items: items(Array(tasks.prefix(ClaudeTools.maxLimit))), total: tasks.count, late: tasks.filter(isLate).count)
    }

    /// What a row calls "overdue since": a day before today, or a time today that has gone by; never a switch.
    private func isLate(_ task: TaskItem) -> Bool {
        guard let due = task.dueDate, !task.isCompleted, Flipboard.side(of: task, now: handler.now, calendar: handler.calendar) == nil else { return false }
        return task.hasDueTime ? due < handler.now : handler.calendar.startOfDay(for: due) < handler.calendar.startOfDay(for: handler.now)
    }

    /// In "Only tasks with @claude", whether an empty list is empty because no open task has the label.
    private func nothingIsShared(_ total: Int) throws -> Bool {
        try total == 0 && handler.rule.mode == .onlyShared && handler.visibleTasks(openOnly: true).isEmpty
    }

    /// Gives a page and keeps its list, so that a number and "more" mean it from now on. An empty list is one too: a
    /// number then means nothing, not a task of the list before.
    private func give(_ page: ClaudeAskReply.Page, _ listed: Listed) -> String {
        settings.lastList = ClaudeAskLastList(entries: listed.items.map(ClaudeAskLastList.Entry.init), shown: page.shown,
                                              total: listed.total, madeAt: handler.now)
        return page.text
    }

    private func more() -> String {
        guard var last = settings.lastList else { return reply.noListToGoOnWith }
        // A hundred of the shortest rows there are would not fit on a page.
        let next = last.entries.enumerated().dropFirst(last.shown).prefix(100)
        let page = reply.more(next.compactMap { entry in item(withID: entry.element.id).map { (entry.offset + 1, $0) } },
                              stored: last.entries.count, total: last.total)
        if page.shown > 0 {
            last.shown = page.shown
            last.madeAt = handler.now
            settings.lastList = last
        }
        return page.text
    }

    /// The tasks with every word of `text` in their title or description, sub-tasks and switches too; nil for none, open
    /// or completed.
    private func found(_ text: String) throws -> String? {
        let words = ClaudeAskRequest.lookedFor(in: text), open = try matching(words, in: openTasks())
        let completed = try matching(words, in: handler.visibleTasks().filter(\.isCompleted)).count
        guard !open.isEmpty || completed > 0 else { return nil }
        let listed = Listed(items: items(Array(open.prefix(ClaudeTools.maxLimit))), total: open.count)
        return give(reply.found(listed.items, total: listed.total, completed: completed), listed)
    }

    private func hasWords(_ text: String, _ task: TaskItem) -> Bool {
        TaskOrdering.matchesSearch(task, words: TaskOrdering.searchWords(text))
    }

    private func matching(_ text: String, in tasks: [TaskItem]) -> [TaskItem] {
        let words = TaskOrdering.searchWords(text)
        guard !words.isEmpty else { return [] }
        let matches = tasks.filter { TaskOrdering.matchesSearch($0, words: words) }
        guard matches.isEmpty else { return matches }
        // Claude may look for what a reply showed: "26 Dec 2026" for "2026-12-26". Only open ones: there may be thousands of
        // the others.
        return tasks.filter { task in
            guard !task.isCompleted else { return false }
            let shown = ClaudeAskMask.plain(task.title)
            return shown != task.title && words.allSatisfy { TaskOrdering.searchFinds($0, in: shown) }
        }
    }

    // MARK: Which task

    /// The open tasks Claude may see, in the filters' order: the store gives them in none, and the tasks a title may mean
    /// are numbered.
    private func openTasks() throws -> [TaskItem] {
        FilterQuery.defaultSort(try handler.visibleTasks(openOnly: true), now: handler.now, calendar: handler.calendar, flipboardRule: false)
    }

    /// What this action did within the hour.
    private var lastWrites: [ClaudeAskWrite] { settings.lastWrites.filter { !$0.isLate(at: handler.now) } }

    private enum Meant {
        case one(TaskItem)
        case choose([TaskItem])
        case done(TaskItem)
        case changed(ClaudeAskWrite)
        case near([TaskItem])
        case none
    }

    /// The task a title means (`ClaudeAskMeaning`), of the ones Claude may see.
    private func meaning(of title: String) throws -> Meant {
        func candidates(_ tasks: [TaskItem]) -> [ClaudeAskMeaning.Candidate] { tasks.map { .init(id: $0.id.uuidString, title: $0.title) } }
        let open = try openTasks(), lately = try handler.visibleTasks(doneSince: handler.now.addingTimeInterval(-ClaudeAskWrite.lifetime))
        var completed: [TaskItem] = []
        let meaning = try ClaudeAskMeaning.of(title, open: candidates(open), lately: candidates(lately), writes: lastWrites,
                                                isSeen: { item(withID: $0.id) != nil }) {
            // The one completed last, when several were.
            completed = try handler.visibleTasks().filter(\.isCompleted).sorted {
                ($0.completedAt ?? .distantPast, $0.createdAt) > ($1.completedAt ?? .distantPast, $1.createdAt)
            }
            return candidates(completed)
        }
        return switch meaning {
        case .one(let index): .one(open[index])
        case .choose(let indices): .choose(indices.map { open[$0] })
        case .done(let index): .done(completed[index])
        case .changed(let write): .changed(write)
        case .near(let indices): .near(indices.map { open[$0] })
        case .none: .none
        }
    }

    /// Does `action` with the very task `target` names, or answers why nothing changed: it is done already, several have
    /// the title, others only come close, none has it, or its number means nothing. `title`: the one a rename would give.
    private func change(_ target: ClaudeAskTarget, to verb: ClaudeAskVerb, title: String? = nil,
                        _ action: (ClaudeAskItem, Int?) -> String) throws -> String {
        if target.isOnlyANumber, let number = target.number { return numbered(number, to: verb, action) }
        if ClaudeAskMask.holdsAMask(target.title) {
            let open = try openTasks()
            let near = ClaudeAskMeaning.near(target.title, among: open.map(\.title)).map { open[$0] }
            return near.isEmpty ? reply.useItsNumber(verb) : pick(near, for: verb, .masked)
        }
        switch try meaning(of: target.title) {
        case .one(let task): return with(task, action)
        case .choose(let tasks): return pick(tasks, for: verb, .sameTitle)
        case .done(let task): return with(task) { item, _ in reply.alreadyDone(item) }
        case .changed(let write):
            guard let item = item(withID: write.id) else { return reply.noSuchTask(for: verb) }
            if item.isCompleted { return reply.alreadyDone(item) }
            return title.map { ClaudeAskTitle($0) == ClaudeAskTitle(item.title) } == true ? reply.hasThatTitle(item) : reply.isCalledNow(item)
        case .near(let tasks):
            // "Task 2" is on no task: it is the second of the list.
            if let number = target.number { return numbered(number, to: verb, action) }
            return pick(tasks, for: verb, .close)
        case .none:
            if let number = target.number { return numbered(number, to: verb, action) }
            return reply.noSuchTask(for: verb)
        }
    }

    private func with(_ task: TaskItem, _ action: (ClaudeAskItem, Int?) -> String) -> String {
        items([task]).first.map { action($0, nil) } ?? ClaudeAskReply.failed
    }

    private func pick(_ tasks: [TaskItem], for verb: ClaudeAskVerb, _ choice: ClaudeAskReply.Choice) -> String {
        let listed = Listed(items: items(tasks), total: tasks.count)
        return give(reply.pick(listed.items, for: verb, choice), listed)
    }

    private func numbered(_ number: Int, to verb: ClaudeAskVerb, _ action: (ClaudeAskItem, Int?) -> String) -> String {
        switch settings.lastList?.entry(number, at: handler.now) {
        case nil, .stale: reply.noList(for: verb)
        case .beyond(let last): reply.beyondTheList(last, for: verb)
        case .entry(let entry):
            // Done since the list was given: there is nothing left to complete, move or rename.
            item(withID: entry.id).map { verb != .show && $0.isCompleted ? reply.alreadyDone($0) : action($0, number) }
                ?? reply.numberIsGone(for: verb)
        }
    }

    // MARK: One task

    /// Looking does no harm: one that comes close is shown, and with none the words are looked for.
    private func show(_ target: ClaudeAskTarget) throws -> String {
        if target.isOnlyANumber, let number = target.number { return numbered(number, to: .show) { item, _ in inFull(item) } }
        switch try meaning(of: target.title) {
        case .one(let task), .done(let task): return with(task) { item, _ in inFull(item) }
        case .choose(let tasks) where tasks.count > 1: return pick(tasks, for: .show, .sameTitle)
        case .choose(let tasks): return with(tasks[0]) { item, _ in inFull(item) }
        case .changed(let write): return item(withID: write.id).map(inFull) ?? reply.noSuchTask(for: .show)
        case .near(let tasks) where target.number == nil:
            return tasks.count == 1 ? with(tasks[0]) { item, _ in inFull(item) } : pick(tasks, for: .show, .close)
        case .near, .none:
            if let number = target.number { return numbered(number, to: .show) { item, _ in inFull(item) } }
            return try found(target.title) ?? reply.noSuchTask(for: .show)
        }
    }

    private func inFull(_ item: ClaudeAskItem) -> String {
        self.item(withID: item.id).map(reply.shown) ?? reply.noSuchTask(for: .show)
    }

    private func complete(_ item: ClaudeAskItem, _ number: Int?) -> String {
        guard !item.isCompleted else { return reply.alreadyDone(item) }
        guard item.side != .green else { return reply.alreadyFlipped(item) }
        if item.repeats != nil, let refusal = askedBefore(item, number) { return refusal }
        let result = handler.call(ClaudeTools.completeTask, ["id": .string(item.id)])
        guard !result.isError, let json = try? JSONValue.decode(Data(result.text.utf8)) else { return ClaudeAskReply.failed }
        remember(.done, item)
        if let number { use(number) }
        return reply.completed(json)
    }

    /// Why "done" is not done again to a task that repeats and is still there after it.
    private func askedBefore(_ item: ClaudeAskItem, _ number: Int?) -> String? {
        let entry = number.flatMap { settings.lastList?.entries[$0 - 1] }
        // A charger takes one flip after another, but one from a number: Duet may ask twice.
        guard item.side == nil else { return entry?.isUsed == true ? reply.numberIsUsed(item) : nil }
        // On the date it had, it was put back by Undo, and may be done again.
        if let last = lastWrites.last(where: { $0.id == item.id && $0.kind == .done }), last.due != item.dueText { return reply.doneJustNow(item) }
        // Done in HITList since the list was given.
        if let entry, entry.due != item.dueText { return reply.movedOn(item) }
        return nil
    }

    private func remember(_ kind: ClaudeAskWrite.Kind, _ before: ClaudeAskItem) {
        settings.lastWrites = ClaudeAskWrite.adding(ClaudeAskWrite(kind, id: before.id, title: before.title, due: before.dueText, at: handler.now),
                                                    to: settings.lastWrites, at: handler.now)
    }

    private func use(_ number: Int) {
        guard var last = settings.lastList, last.entries.indices.contains(number - 1) else { return }
        last.entries[number - 1].isUsed = true
        settings.lastList = last
    }

    // MARK: Changes

    private func add(_ text: String, _ description: String?) -> String {
        guard !ClaudeAskMask.holdsAMask(text), description.map(ClaudeAskMask.holdsAMask) != true else { return reply.holdsAMask(.add) }
        var arguments: [String: JSONValue] = ["text": .string(text)]
        if let description { arguments["description"] = .string(description) }
        let result = handler.call(ClaudeTools.addTask, arguments)
        guard !result.isError, let json = try? JSONValue.decode(Data(result.text.utf8)), let added = item(json["added"]) else {
            return switch result.text {
            case ClaudeToolHandler.ToolError.onlySyntax.message: reply.needsATitle
            case ClaudeToolHandler.ToolError.sharedTasks.message: reply.sharedTasks
            default: ClaudeAskReply.failed
            }
        }
        // The connector's note is there only when the task carries the label that hides it.
        return reply.added(added, isHidden: json["note"] != nil,
                           unseen: json["not_seen_before"]?.arrayValue?.compactMap(\.stringValue) ?? [])
    }

    private func move(_ changes: [ClaudeAskChange]) throws -> String {
        var readable: [(change: ClaudeAskChange, due: ClaudeToolHandler.Due)] = [], holdsMore = false
        for change in changes {
            do {
                readable.append((change, try handler.parseDue(.string(change.value))))
            } catch let error as ClaudeToolHandler.ToolError {
                holdsMore = holdsMore || error.message == ClaudeToolHandler.ToolError.notOnlyADate.message
            }
        }
        // "move Plan to every monday to friday": which "to" is meant is not ours to say.
        guard readable.count < 2 else { return reply.moreThanOneWay(.move) }
        guard let (change, due) = readable.first else { return holdsMore ? reply.notOnlyADate : reply.unreadableDate }
        return try self.change(change.target, to: .move) { before, _ in
            guard before.parent == nil else { return reply.subtaskHasNoDate }
            if let task = try? handler.task(.string(before.id)), handler.isAlready(task, on: due) { return reply.isThereAlready(before) }
            let json = call(ClaudeTools.updateTask, ["id": .string(before.id), "due": .string(change.value)])
            guard let after = item(json?["updated"]) else { return ClaudeAskReply.failed }
            remember(.moved, before)
            return reply.moved(before, to: after)
        }
    }

    private func rename(_ changes: [ClaudeAskChange]) throws -> String {
        // "rename Drive to Boston to Drive to Salem", with a task "Drive" too.
        guard changes.count == 1, let change = changes.first else { return reply.moreThanOneWay(.rename) }
        guard !ClaudeAskMask.holdsAMask(change.value) else { return reply.holdsAMask(.rename) }
        return try self.change(change.target, to: .rename, title: change.value) { before, _ in
            guard before.title != change.value else { return reply.hasThatTitle(before) }
            let json = call(ClaudeTools.updateTask, ["id": .string(before.id), "title": .string(change.value)])
            guard let after = item(json?["updated"]) else { return ClaudeAskReply.failed }
            remember(.renamed, before)
            return reply.renamed(before, to: after)
        }
    }
}
