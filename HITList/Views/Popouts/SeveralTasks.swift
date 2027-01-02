import Foundation
import SwiftData
import HITListCore

/// The tasks that pasted lines became, for the toast and its Undo (round 44, brief 237).
struct SeveralTasks: Equatable {
    var tasks: [UUID] = []
    var shared: [SharedTaskRef] = []
    /// Made for them, by a name that was on nothing yet.
    var groups: [UUID] = []
    var labels: [UUID] = []

    var count: Int { tasks.count + shared.count }

    /// Adds a task for each draft, all with one save: a list drawn once, not once for each line. All of them or, where one can't be
    /// saved, none. `place`: where they went, by name; nil when not all went to one place.
    @MainActor
    static func add(_ drafts: [QuickAddDraft], parser: QuickAddParser, groups: [String], in context: ModelContext,
                    shared rows: SharedRows = .shared) throws -> (added: SeveralTasks, place: String?) {
        var added = SeveralTasks()
        var places: Set<String> = []
        let waiting = Set(context.insertedModelsArray.map(\.persistentModelID))
        do {
            try TaskActions.savingOnce {
                for draft in drafts {
                    let result = draft.resultWithATitle(parser)
                    let notes = TaskLimits.clampedNotes(TaskNotes.savedParts(draft.notes).kept)
                    if SharedTasksGroup.resolve(result.projectName, groups: groups) == .sharedTasks {
                        let row = try TaskActions.createShared(from: result, notes: notes, subtasks: draft.subtaskTitles, in: rows)
                        added.shared.append(SharedTaskRef(row))
                        places.insert(SharedTasksGroup.name)
                    } else {
                        let task = try TaskActions.create(from: result, defaultProject: nil, defaultLabel: nil, in: context)
                        if !notes.isEmpty { task.notes = notes }
                        try TaskActions.addSubtasks(draft.subtaskTitles, to: task, in: context)
                        added.tasks.append(task.id)
                        places.insert(Flipboard.isMember(task) ? "Flipboard" : task.project?.name ?? InboxGroup.name)
                    }
                }
            }
            // What was made for them waits for its first save, as they do. (Found until 1.0.4 by reading all Groups and labels before and
            // after: with every one of them come the ids of all its tasks.)
            for made in context.insertedModelsArray where !waiting.contains(made.persistentModelID) {
                if let group = made as? Project { added.groups.append(group.id) }
                if let label = made as? TaskLabel { added.labels.append(label.id) }
            }
            try TapWatch.shared.piece("save") { try context.save() }
        } catch {
            context.takeBackNew(since: waiting)
            for ref in added.shared { rows.row(ref.taskID).map { try? rows.delete($0) } }
            throw error
        }
        return (added, places.count == 1 ? places.first : nil)
    }

    /// The toast's Undo: exactly these tasks go, those that are still there, and what was made for them if nothing else uses it.
    @MainActor
    func takeBack(in context: ModelContext, shared rows: SharedRows) {
        TaskActions.savingOnce {
            for id in tasks {
                if let task = TaskActions.task(withID: id, in: context) { TaskActions.delete(task, in: context) }
            }
        }
        let gone = Set(tasks)
        let isUnused: ([TaskItem]?) -> Bool = { ($0 ?? []).allSatisfy { gone.contains($0.id) } }
        let made = (try? context.fetch(FetchDescriptor<Project>())) ?? [], named = (try? context.fetch(FetchDescriptor<TaskLabel>())) ?? []
        for group in made where groups.contains(group.id) && isUnused(group.tasks) { context.delete(group) }
        for label in named where labels.contains(label.id) && isUnused(label.tasks) { context.delete(label) }
        do { try context.save() } catch { context.takeBack() }
        for ref in shared { rows.row(ref.taskID).map { try? rows.delete($0) } }
    }
}

/// Lines pasted into the title that wait for an answer: "Add 7 tasks" or "Keep as one".
struct PastedQuestion: Equatable {
    /// As it was pasted, for "Keep as one".
    let text: String
    let pasted: PastedTasks
    /// The card as it stood, and where in its title the lines would have gone.
    let card: QuickAddDraft
    let range: NSRange
    /// The first tasks as they would be.
    let first: [Shown]

    struct Shown: Equatable {
        var title: String
        /// Its day and time, as a row says them.
        var due: Date?
        var hasTime = false
        var labels: [String] = []
    }

    static let shown = 3

    /// Nil when there is nothing to ask (`PastedTasks`).
    init?(_ text: String, into card: QuickAddDraft, at range: NSRange, parser: QuickAddParser) {
        guard let pasted = PastedTasks(text) else { return nil }
        self.text = text
        self.pasted = pasted
        self.card = card
        let length = (card.text as NSString).length
        self.range = NSMaxRange(range) <= length ? range : NSRange(location: length, length: 0)
        let range = self.range
        first = pasted.lines.prefix(Self.shown).map {
            let task = card.typing($0, at: range).resultWithATitle(parser)
            return Shown(title: task.title, due: task.dueDate, hasTime: task.hasDueTime, labels: task.labelNames)
        }
    }

    var add: String { pasted.lines.count == 1 ? "Add 1 task" : "Add \(pasted.lines.count) tasks" }

    /// Under them: "and 4 more, 2 ticked left out". Nil when they are all there is.
    var rest: String? {
        let more = pasted.lines.count - first.count
        let parts = [more > 0 ? "and \(more) more" : nil, pasted.ticked > 0 ? "\(pasted.ticked) completed left out" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The card once for each line, with that line typed where they were pasted: what the card holds, a Group picked or a day typed,
    /// counts for every one, and a line's own date wins over it.
    var drafts: [QuickAddDraft] { pasted.lines.map { card.typing($0, at: range) } }
}

extension QuickAddDraft {
    /// This card with `words` typed at `range` of its title (UTF-16).
    func typing(_ words: String, at range: NSRange) -> QuickAddDraft {
        let title = text as NSString
        let parts = [title.substring(to: range.location), words, title.substring(from: NSMaxRange(range))]
        var draft = self
        draft.text = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return draft
    }

    /// `result(_:)`, for a line that has to become a task: one that is nothing but a date or a priority ("Tomorrow") is a title of those
    /// words.
    func resultWithATitle(_ parser: QuickAddParser) -> QuickAddResult {
        var draft = self
        var result = draft.result(parser)
        // A phrase switched off can uncover another in the same words: once more for each, a few times at most.
        for _ in 0..<4 where result.title.isEmpty {
            draft.parsed(parser, .final).tokens.forEach { draft.disable($0) }
            result = draft.result(parser)
        }
        return result
    }
}
