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
/// What was asked is read by core's `ClaudeAskRequest`; what is answered is written by `ClaudeAskReply` from the
/// connector's own JSON.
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
            return try Conversation(handler: handler, settings: settings)
                .answer(ClaudeAskRequest(request, now: handler.now, calendar: handler.calendar))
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
            return give(reply.help(today.items, total: today.total, nothingIsShared: try nothingIsShared(today.total)), today)
        case .list(let list):
            guard let listed = try listed(list) else { return reply.unreadableFilter }
            return give(reply.list(list, listed.items, total: listed.total, nothingIsShared: try nothingIsShared(listed.total)), listed)
        case .more: return more()
        case .find(let words): return try found(words, isAWildGuess: false)
        case .words(let words): return try found(words, isAWildGuess: true)
        case .add(let text, let description): return add(text, description)
        case .severalAtOnce(let verb): return reply.oneAtATime(verb)
        case .done(let target): return try with(target, to: .done, complete)
        case .show(let target): return try with(target, to: .show) { item, _ in show(item) }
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
        return Listed(items: items(Array(tasks.prefix(ClaudeTools.maxLimit))), total: tasks.count)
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

    /// Every word in a task's title or description, sub-tasks and switches too. `isAWildGuess`: what was asked was no
    /// request HITList knows, so finding nothing says what is.
    private func found(_ text: String, isAWildGuess: Bool) throws -> String {
        let words = TaskOrdering.searchWords(ClaudeAskRequest.lookedFor(in: text))
        let matches = try handler.visibleTasks().filter { TaskOrdering.matchesSearch($0, words: words) }
        guard !matches.isEmpty || !isAWildGuess else { return reply.unknown }
        let open = inOrder(matches.filter { !$0.isCompleted })
        let listed = Listed(items: items(Array(open.prefix(ClaudeTools.maxLimit))), total: open.count)
        return give(reply.found(listed.items, total: listed.total, completed: matches.count - open.count), listed)
    }

    // MARK: Which task

    /// The open tasks Claude may see, in the filters' order: the store gives them in none, and the tasks a title may mean
    /// are numbered.
    private func openTasks() throws -> [TaskItem] { inOrder(try handler.visibleTasks(openOnly: true)) }

    private func inOrder(_ tasks: [TaskItem]) -> [TaskItem] {
        FilterQuery.defaultSort(tasks, now: handler.now, calendar: handler.calendar, flipboardRule: false)
    }

    /// Does `action` with the one task `target` means, or answers why there is no one: several, only like ones, none, or a
    /// number that means nothing.
    private func with(_ target: ClaudeAskTarget, to verb: ClaudeAskVerb,
                      _ action: (ClaudeAskItem, ClaudeAskLastList.Entry?) -> String) throws -> String {
        if target.isOnlyANumber, let number = target.number { return numbered(number, to: verb, action) }
        let open = try openTasks()
        switch match(target, among: open) {
        case .one(let index): return with(open[index], action)
        case .several(let indices): return pick(indices.map { open[$0] }, for: verb, isExact: true)
        case .near(let indices):
            if let number = target.number { return numbered(number, to: verb, action) }
            if let answer = try completed(target, verb, action) { return answer }
            // Looking at the one task that comes close does no harm; changing it might.
            if verb == .show, indices.count == 1 { return with(open[indices[0]], action) }
            return pick(indices.map { open[$0] }, for: verb, isExact: false)
        case .none:
            if let number = target.number { return numbered(number, to: verb, action) }
            return try completed(target, verb, action) ?? reply.noSuchTask(for: verb)
        }
    }

    private func with(_ task: TaskItem, _ action: (ClaudeAskItem, ClaudeAskLastList.Entry?) -> String) -> String {
        items([task]).first.map { action($0, nil) } ?? ClaudeAskReply.failed
    }

    /// A completed task of that very title: "done" says it is done, "show" shows it. By the title itself only: there may
    /// be thousands of them.
    private func completed(_ target: ClaudeAskTarget, _ verb: ClaudeAskVerb,
                           _ action: (ClaudeAskItem, ClaudeAskLastList.Entry?) -> String) throws -> String? {
        guard verb == .done || verb == .show else { return nil }
        // The one completed last, when several were.
        let tasks = try handler.visibleTasks().filter(\.isCompleted).sorted {
            ($0.completedAt ?? .distantPast, $0.createdAt) > ($1.completedAt ?? .distantPast, $1.createdAt)
        }
        switch ClaudeAskMatch.of(target.titles, among: tasks.map(\.title)) {
        case .one(let index): return with(tasks[index], action)
        case .several(let indices): return with(tasks[indices[0]], action)
        case .near, .none: return nil
        }
    }

    /// By the title itself, else by the title as a reply shows it, masked and cut (`ClaudeAskMask`): all Claude has seen
    /// of it.
    private func match(_ target: ClaudeAskTarget, among tasks: [TaskItem]) -> ClaudeAskMatch {
        let match = ClaudeAskMatch.of(target.titles, among: tasks.map(\.title))
        guard !match.isExact else { return match }
        let masked = tasks.map { ClaudeAskMask.plain($0.title) }
        for length in ClaudeAskReply.titleLengths {
            let shown = ClaudeAskMatch.of(target.titles, among: masked.map { ClaudeAskMask.cut($0, to: length) })
            if shown.isExact { return shown }
        }
        return match
    }

    private func pick(_ tasks: [TaskItem], for verb: ClaudeAskVerb, isExact: Bool) -> String {
        let listed = Listed(items: items(tasks), total: tasks.count)
        return give(reply.pick(listed.items, for: verb, isExact: isExact), listed)
    }

    private func numbered(_ number: Int, to verb: ClaudeAskVerb, _ action: (ClaudeAskItem, ClaudeAskLastList.Entry?) -> String) -> String {
        switch settings.lastList?.entry(number, at: handler.now) {
        case nil, .stale: reply.noList(for: verb)
        case .beyond(let last): reply.beyondTheList(last, for: verb)
        case .entry(let entry):
            // Done since the list was given: there is nothing left to complete, move or rename.
            item(withID: entry.id).map { verb != .show && $0.isCompleted ? reply.alreadyDone($0) : action($0, entry) }
                ?? reply.numberIsGone(for: verb)
        }
    }

    // MARK: One task

    private func show(_ item: ClaudeAskItem) -> String {
        self.item(withID: item.id).map(reply.shown) ?? reply.noSuchTask(for: .show)
    }

    private func complete(_ item: ClaudeAskItem, _ entry: ClaudeAskLastList.Entry?) -> String {
        guard !item.isCompleted else { return reply.alreadyDone(item) }
        // A number asked for twice, or after the task was done in HITList, must not do a repeating task's next one too.
        if let entry, item.repeats != nil, entry.due != item.dueText {
            return item.side == .green ? reply.alreadyFlipped : reply.movedOn(item)
        }
        let result = handler.call(ClaudeTools.completeTask, ["id": .string(item.id)])
        guard !result.isError, let json = try? JSONValue.decode(Data(result.text.utf8)) else {
            return result.text == ClaudeToolHandler.ToolError.alreadyFlipped.message ? reply.alreadyFlipped : ClaudeAskReply.failed
        }
        return reply.completed(json)
    }

    // MARK: Changes

    private func add(_ text: String, _ description: String?) -> String {
        var arguments: [String: JSONValue] = ["text": .string(text)]
        if let description { arguments["description"] = .string(description) }
        let result = handler.call(ClaudeTools.addTask, arguments)
        guard !result.isError, let json = try? JSONValue.decode(Data(result.text.utf8)), let added = item(json["added"]) else {
            return result.text == ClaudeToolHandler.ToolError.onlySyntax.message ? reply.needsATitle : ClaudeAskReply.failed
        }
        // The connector's note is there only when the task carries the label that hides it.
        return reply.added(added, isHidden: json["note"] != nil)
    }

    private func move(_ changes: [ClaudeAskChange]) throws -> String {
        let readable = changes.filter { (try? handler.parseDue(.string($0.value))) != nil }
        guard let change = try reading(of: readable) else { return reply.unreadableDate }
        return try with(change.target, to: .move) { before, _ in
            guard before.parent == nil else { return reply.subtaskHasNoDate }
            let json = call(ClaudeTools.updateTask, ["id": .string(before.id), "due": .string(change.value)])
            return item(json?["updated"]).map { reply.moved(before, to: $0) } ?? ClaudeAskReply.failed
        }
    }

    private func rename(_ changes: [ClaudeAskChange]) throws -> String {
        guard let change = try reading(of: changes) else { return reply.incomplete(.rename) }
        guard !ClaudeAskMask.holdsAMask(change.value) else { return reply.holdsAMask }
        return try with(change.target, to: .rename) { before, _ in
            let json = call(ClaudeTools.updateTask, ["id": .string(before.id), "title": .string(change.value)])
            return item(json?["updated"]).map { reply.renamed(before, to: $0) } ?? ClaudeAskReply.failed
        }
    }

    /// Where "A to B" was split: at the "to" before which a task's whole title stands ("move Drive to Boston to
    /// friday"), the longest title first; else at the last one.
    private func reading(of changes: [ClaudeAskChange]) throws -> ClaudeAskChange? {
        guard changes.count > 1 else { return changes.first }
        let open = try openTasks()
        return changes.first { match($0.target, among: open).isExact } ?? changes.first
    }
}
