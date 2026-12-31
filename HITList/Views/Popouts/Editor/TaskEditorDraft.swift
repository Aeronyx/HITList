import Foundation
import SwiftData
import HITListCore

/// What the task editor holds until Confirm: the typing. The title, the description, the open "Add
/// Sub-task" field and a sub-task being renamed wait here; Confirm (`commit`) saves them all and the
/// editor closes in the same tap. × and Esc ask Discard first, then drop them (brief 41). Everything picked
/// rather than typed (date, Group, priority, labels, reminder, repeat, deadline, location, ticking a sub-task)
/// lands at once, as before.
///
/// The title reads quick-add phrases as the quick-add card does (brief 65, George on 0.8.1: "It also doesn't
/// respect quickadd"), but only those typed in this editing session: the stored title's words stay plain text
/// until they are typed again (`untouched`), save a reminder before the due time once the task has a time
/// (brief 127, `parsed(_:for:_:)`). A highlight clicked, tapped or backspaced stays text too
/// (`switchedOff`). Confirm saves the title without its phrases and the fields with their values (`TitlePhrases`).
struct TaskEditorDraft: Equatable {
    /// A sub-task's title being edited in place. `opened`: what it read then. Only a name somebody typed in is saved: the one it
    /// was given on another device meanwhile stands (as `openedTitle` does for the task's own).
    struct Rename: Equatable {
        let id: UUID
        var text: String
        var opened: String

        var isTyped: Bool { text != opened }
    }

    var title: String {
        didSet {
            let isSame = EditedWords.isSame(title, oldValue)
            guard !isSame || TitleUndo.way != nil else { return }
            history.leave(.init(title: oldValue, untouched: untouched, switchedOff: switchedOff))
            // Undo types nothing: it brings back a title that was here, its words as they were then.
            if let way = TitleUndo.way ?? (guessesUndo && title.count > oldValue.count + 1 ? .undo : nil),
               let then = history.go(way, to: title) {
                untouched = then.untouched
                switchedOff = then.switchedOff
                return
            }
            guard !isSame else { return }
            untouched = Self.carried(untouched, from: oldValue, to: title)
            if !switchedOff.isEmpty { switchedOff = QuickAddDisabledPhrase.carried(switchedOff, from: oldValue, to: title) }
            history.add(.init(title: title, untouched: untouched, switchedOff: switchedOff))
        }
    }
    var notes: String
    /// The "Add Sub-task" row is a text field.
    var isAddingSubtask = false
    var newSubtask = ""
    var renaming: Rename?
    /// The stretches of the stored title (UTF-8 offsets into `title`) not typed over in this editing session: a
    /// phrase that lies inside one is plain text. The whole title when the editor opens; typing splits and moves
    /// them (`carried(_:from:to:)`).
    private(set) var untouched: [Range<Int>]
    /// The title at each step of this editing session with what its words were then, in order, for Undo and Redo: the same text
    /// can stand in it twice, its day a stored word the first time and a typed one the second. No part of what the draft is: two
    /// drafts with the same words are equal however they got there.
    private struct History: Equatable {
        struct Step {
            var title: String
            var untouched: [Range<Int>]
            var switchedOff: Set<QuickAddDisabledPhrase>
        }

        private var steps: [Step] = []
        /// Where in it the title is.
        private var place = 0

        /// The title goes on from here, as it stands now (a highlight may have been switched off since it came).
        mutating func leave(_ now: Step) {
            if steps.isEmpty { steps = [now] } else { steps[place] = now }
        }

        /// A new title: whatever had been undone is gone. The first step stays however long the session.
        mutating func add(_ next: Step) {
            steps.removeSubrange((place + 1)...)
            steps.append(next)
            if steps.count > 500 { steps.remove(at: 1) }
            place = steps.count - 1
        }

        /// The nearest step that way with this title, else the nearest the other way; nil for a title that never was.
        mutating func go(_ way: TitleUndo.Way, to title: String) -> Step? {
            let back = steps[..<place].lastIndex { EditedWords.isSame($0.title, title) }
            let ahead = steps[(place + 1)...].firstIndex { EditedWords.isSame($0.title, title) }
            guard let found = way == .undo ? back ?? ahead : ahead ?? back else { return nil }
            place = found
            return steps[found]
        }

        static func == (a: History, b: History) -> Bool { true }
    }

    private var history = History()
    /// SwiftUI's own field (Review Inbox's) does not say that it is Undo, as the editor's does (`TitleUndo`): several letters
    /// coming back at once to a title that was here are taken for it.
    var guessesUndo = false
    /// Phrases kept as text by a click, a tap or Backspace, where they sit (as in the quick-add card, brief 41).
    private(set) var switchedOff: Set<QuickAddDisabledPhrase> = []

    /// The title and the description as they were when the editor opened (or last saved). A field is saved only
    /// if the person changed it from these: the task may change under an open editor (another device's edit
    /// arriving), and a field nobody typed in must not be written back over that with what the editor happened to
    /// be showing (round 28, the sync review's finding 5: a title-only Confirm put the old notes back on every
    /// device).
    private let openedTitle: String
    private let openedNotes: String

    init(task: TaskItem) {
        title = task.title
        notes = task.notes
        openedTitle = task.title
        openedNotes = task.notes
        let length = task.title.utf8.count
        untouched = length > 0 ? [0..<length] : []
    }

    /// Whether the person changed the title in this editing session.
    private var titleWasEdited: Bool { title != openedTitle }

    /// The title as Confirm saves it: one line, capped; nil keeps the stored one (left blank, or unchanged).
    static func titleToSave(_ edited: String, current: String) -> String? {
        let title = TaskLimits.clampedTitle(TaskLimits.singleLine(edited))
        return title.isEmpty || title == current ? nil : title
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func notesToSave(for task: TaskItem) -> String? {
        Self.notesToSave(notes, opened: openedNotes, current: task.notes)
    }

    /// The description as Confirm saves it, without the blank space and the empty items of a list at its end (`TaskNotes.savedParts`); nil
    /// for one nobody typed in: whatever the task holds now stands. What another device or Claude wrote in it since it was opened stands
    /// beside what was typed (`TaskNotes.merged`; until 1.0.3 it was written over). A task's and a shared task's.
    static func notesToSave(_ edited: String, opened: String, current: String) -> String? {
        let typed = TaskNotes.savedParts(edited).kept
        guard edited != opened, typed != TaskNotes.savedParts(opened).kept else { return nil }
        let both = current == opened ? typed : TaskNotes.savedParts(TaskNotes.merged(typed, with: current, from: opened)).kept
        // Cut to the limit a record can carry (round 32, brief 157; `TaskLimits.notesCharacters`).
        let notes = TaskLimits.clampedNotes(both)
        return notes == TaskNotes.savedParts(current).kept ? nil : notes
    }

    private func renameToSave(for task: TaskItem) -> (subtask: TaskItem, title: String)? {
        guard let renaming, renaming.isTyped, let subtask = (task.subtasks ?? []).first(where: { $0.id == renaming.id }),
              let title = Self.titleToSave(renaming.text, current: subtask.title) else { return nil }
        return (subtask, title)
    }

    /// Whether Confirm would save anything.
    func hasPendingChanges(for task: TaskItem) -> Bool {
        (titleWasEdited && Self.titleToSave(title, current: task.title) != nil) || notesToSave(for: task) != nil
            || !Self.trimmed(newSubtask).isEmpty || renameToSave(for: task) != nil
    }

    /// A swipe down on the iPhone sheet (brief 36): with typing Confirm would save, the sheet stays and asks
    /// Discard (George's rule for the quick-add card: "tapping away asks Discard whenever the card has any
    /// content"); otherwise it just closes. Picked values have already landed and never count.
    func asksBeforeSwipeClose(for task: TaskItem) -> Bool {
        hasPendingChanges(for: task)
    }

    /// What × (and Esc on the Mac) does (brief 41, George: "'X' should still ask Discard").
    enum CloseStep: Equatable {
        /// Show "Discard" above the footer; the typing stays until it is tapped.
        case askDiscard
        /// Close, dropping any typing.
        case close
    }

    /// × with typing Confirm would save asks Discard first, on the iPhone and the Mac alike; × again while
    /// asking is the Discard. With no typing it closes at once.
    func closeStep(for task: TaskItem, asking: Bool) -> CloseStep {
        !asking && hasPendingChanges(for: task) ? .askDiscard : .close
    }

    /// Confirm: saves what was typed. True if anything changed. The title's phrases leave it and set their
    /// fields (brief 65); the sub-task field's text becomes a sub-task; the field closes. `parser` reads the
    /// title (the editor passes the one it highlights with; nil makes one from the context's Groups and labels).
    /// `confirming: false` (completing, duplicating, moving the task from the editor): the typing lands, but a woken
    /// stored reminder is not typing and stays text (brief 127).
    @MainActor
    @discardableResult
    mutating func commit(to task: TaskItem, in context: ModelContext, parser: QuickAddParser? = nil,
                         confirming: Bool = true) throws -> Bool {
        var changed = false
        let phrases = self.phrases(parser ?? Self.parser(in: context), for: task, .final, waking: confirming)
        // The title is the person's if they changed its text, or retyped a word of it that is now read as a phrase
        // (the text is then the same as it was opened with, and the title to save is not).
        if titleWasEdited || phrases.title != openedTitle,
           let title = Self.titleToSave(phrases.title, current: task.title) {
            task.title = title
            changed = true
        }
        if let notes = notesToSave(for: task) {
            task.notes = notes
            changed = true
        }
        if let rename = renameToSave(for: task) {
            rename.subtask.title = rename.title
            rename.subtask.touch()
            changed = true
        }
        if !phrases.isEmpty {
            try phrases.apply(to: task, in: context)
            changed = true
        }
        if changed {
            task.touch()
            try context.save()
        }
        if !Self.trimmed(newSubtask).isEmpty {
            try TaskActions.addSubtask(newSubtask, to: task, in: context)
            changed = true
        }
        // What is stored now is where a further edit starts, as if the editor had just opened; Undo still knows the way back (the
        // app left and come back to with the editor open).
        var next = TaskEditorDraft(task: task)
        next.history = history
        next.history.leave(.init(title: title, untouched: untouched, switchedOff: switchedOff))
        let stored = History.Step(title: next.title, untouched: next.untouched, switchedOff: [])
        if next.title == title { next.history.leave(stored) } else { next.history.add(stored) }
        self = next
        return changed
    }

    /// Leaving the app with the editor open (iOS may end it there; the data review's B9): Confirm's own save
    /// (`commit`, not confirming), so nothing typed is lost and ×, Discard and the phrases mean afterwards what they
    /// always mean. One thing differs from Confirm: the person may come back to go on typing, so the space they had
    /// typed last (in the description, the line break and the empty item of a list too) stays in the field. Without it "Call Sam about " came
    /// back as "Call Sam about" and the next word ran into it (round 35).
    ///
    /// Round 35 also tried storing the title as typed and leaving the draft alone, so that a half-typed "at 1" was
    /// not read as one o'clock. A review of that showed worse: a whole phrase typed before leaving ("tomorrow")
    /// ended up stored as plain words with no date when the card was then closed with ×, and the lists, widgets
    /// and reminders showed the raw words meanwhile. Taken back; the half-typed word is the known price.
    @MainActor
    @discardableResult
    mutating func commitOnLeaving(to task: TaskItem, in context: ModelContext, parser: QuickAddParser? = nil) throws -> Bool {
        let titleTail = Self.trailingWhitespace(title), typed = notes
        let changed = try commit(to: task, in: context, parser: parser, confirming: false)
        if !title.isEmpty { title += titleTail }
        // The description stands in its field as it was typed, unless another one is stored now. (Its end added to what is stored put one
        // more blank line under a description that ends with one, each time the app was left: review 247.)
        // Nothing but spaces is an empty field.
        if !typed.allSatisfy(\.isWhitespace), TaskNotes.savedParts(typed).kept == TaskNotes.savedParts(notes).kept { notes = typed }
        return changed
    }

    /// The spaces and line breaks `text` ends with.
    static func trailingWhitespace(_ text: String) -> String {
        String(text.reversed().prefix { $0.isWhitespace || $0.isNewline }.reversed())
    }

    // MARK: Quick-add phrases in the title (brief 65)

    /// The parser for a task's title when the editor gave none: the context's Groups and labels, the week start.
    @MainActor
    static func parser(in context: ModelContext, now: Date = Date()) -> QuickAddParser {
        let projects = (try? context.fetch(FetchDescriptor<Project>())) ?? []
        let labels = (try? context.fetch(FetchDescriptor<TaskLabel>())) ?? []
        return QuickAddParser(now: now, knownProjects: projects.map(\.name), knownLabels: labels.map(\.name),
                              weekStart: Preferences.weekStartWeekday())
    }

    /// The title as the parser reads it: phrases typed in this editing session, with the stored title's words and
    /// the switched-off phrases left as plain text. `.live` (the default) is what the title highlights while typing
    /// (a "!" phrase at the very end waits for a space); the rows and Confirm read `.final`. A task with a time of its own
    /// lets "!15mb" count without one typed (`QuickAddParser.dueTimeIsSet`).
    ///
    /// One stored phrase wakes (brief 127): a reminder before the due time ("!30mb", "!1hb", "!at", "!0mb"; with its
    /// "!" only, `wakesWhenStored`) is the only phrase quick add refuses for want of something the task can gain later,
    /// a time. A friend typed "PNHP
    /// Working Group tonight !30mb" with no time, so "!30mb" stayed text; given 8 PM by hand, the task's editor
    /// showed it dead in the title. On a task with a due time and no reminder before it of its own, such a stored
    /// phrase is read as if typed (at the very end too: a stored word is not being typed), and the editor sets it at
    /// once (`landStoredReminder`). Beside a time typed in this session it lights up and waits with that time for
    /// Confirm; a tap or Backspace switches it off. A before-due phrase typed in this session wins over it wherever
    /// each sits. Every other stored word had its chance when it was typed (read then, or switched off on purpose)
    /// and stays text (brief 65).
    func parsed(_ parser: QuickAddParser, for task: TaskItem, _ mode: QuickAddParser.Mode = .live,
                waking: Bool = true) -> QuickAddResult {
        var parser = parser
        parser.dueTimeIsSet = task.hasDueTime && task.dueDate != nil
        // "at 3" typed in the title of a task with a day is 3 PM on it (the review of brief 175).
        parser.dueDayIsSet = task.dueDate != nil
        let wakes = waking && Self.wakesStoredReminder(on: task)
        let result = parsed(parser, mode, waking: wakes)
        // No time of its own yet, but one typed in this session ("8pm", "in 2 hours"): Confirm gives the task that
        // time, so a stored reminder wakes for it as for one picked in the date card.
        guard waking, !wakes, task.reminderOffsetMinutes == nil, result.hasDueTime else { return result }
        return parsed(parser, mode, waking: true)
    }

    /// The title read with the stored title's phrases masked, a reminder before the due time among them unless
    /// `waking`.
    private func parsed(_ parser: QuickAddParser, _ mode: QuickAddParser.Mode, waking wakes: Bool) -> QuickAddResult {
        // A stored last word is not being typed: read whole, as Confirm reads it.
        let mode: QuickAddParser.Mode = mode == .live && wakes && endsInStoredWord ? .final : mode
        var off = switchedOff
        var result = parser.parse(title, switchedOff: off, mode: mode)
        // Each round masks at least one more phrase of the stored title (a masked one can reveal another, as
        // switching off "p3" lets an earlier "p2" apply), so this ends within the title's word count.
        for _ in 0..<64 {
            let typedReminder = result.tokens.contains { Self.isBeforeDue($0) && !isStored($0) }
            let stored = result.tokens.compactMap { token -> QuickAddDisabledPhrase? in
                guard let phrase = QuickAddDisabledPhrase(token, in: title), !off.contains(phrase), isStored(phrase),
                      !(wakes && !typedReminder && Self.wakesWhenStored(token))
                else { return nil }
                return phrase
            }
            guard !stored.isEmpty else { break }
            off.formUnion(stored)
            result = parser.parse(title, switchedOff: off, mode: mode)
        }
        return result
    }

    /// A reminder before the due time stored in the title is set the moment it can count, as a pick lands (brief 127,
    /// the supervisor on its first fix: lit and waiting for Confirm was a trap, since a person closes the sheet after a
    /// pick as after any pick, and lost it). When the editor opens on a task with a time and no reminder before it, and
    /// when the task gains a time while the editor is open: the reminder is set, the phrase leaves the stored title and
    /// the draft's title where it sits (anything else typed stays, and only that waits for Confirm), and it is saved.
    /// Of two stored, the parser's winner lands; the superseded one stays text. A before-due phrase typed in this
    /// session wins and waits for Confirm; so does a stored one woken by a time typed in the title (`parsed`), since
    /// that time is not the task's until Confirm. True if it landed.
    @MainActor
    @discardableResult
    mutating func landStoredReminder(on task: TaskItem, parser: QuickAddParser, in context: ModelContext) throws -> Bool {
        guard Self.wakesStoredReminder(on: task) else { return false }
        let isWinner = { (token: QuickAddToken) in Self.wakesWhenStored(token) && !token.isSuperseded }
        // The draft's: stored, not switched off, no typed one beside it (that masks it).
        guard let mine = parsed(parser, for: task, .final).tokens.first(where: { isWinner($0) && isStored($0) }),
              case .beforeDue(let minutes)? = ReminderPhrase(token: mine.text),
              let here = QuickAddDisabledPhrase(mine, in: title) else { return false }
        // The same phrase in the stored title, the winner there too.
        guard let theirs = TaskEditorDraft(task: task).parsed(parser, for: task, .final).tokens.first(where: isWinner),
              let there = QuickAddDisabledPhrase(theirs, in: task.title), there.key == here.key else { return false }
        let stored = TaskLimits.singleLine(Self.removing(there.start..<(there.start + there.length), from: task.title))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // A title of only the phrase keeps it: a task has a title.
        guard !stored.isEmpty else { return false }
        title = Self.removing(here.start..<(here.start + here.length), from: title)
        task.title = stored
        // Zero ("!at") is kept: the task's own, at the time (the review of brief 175).
        task.reminderOffsetMinutes = max(0, minutes)
        task.touch()
        try context.save()
        return true
    }

    /// A stored reminder before the due time is read (brief 127): the task has a due time and no reminder before it.
    static func wakesStoredReminder(on task: TaskItem) -> Bool {
        task.hasDueTime && task.dueDate != nil && task.reminderOffsetMinutes == nil
    }

    static func isBeforeDue(_ token: QuickAddToken) -> Bool {
        token.kind == .reminder && ReminderPhrase(token: token.text)?.isBeforeDue == true
    }

    /// A stored phrase that wakes (brief 127): a reminder before the due time written with its "!" ("!30mb", "!At time
    /// of task"). The same words said without it ("Remind me 1 day before the party", "Party! Reminder 1 day before")
    /// are the title's, and opening the editor leaves them (the review of brief 175).
    static func wakesWhenStored(_ token: QuickAddToken) -> Bool {
        isBeforeDue(token) && token.text.hasPrefix("!")
    }

    /// The phrase is the stored title's: no letter of it was typed in this editing session. A space, a comma or a stop typed beside
    /// or between its words ("Dinner Friday, with Ana", "Flight Jan. 5, 2027") does not make it typed, and neither does a
    /// letter typed inside it by mistake and taken out again (George, 2026-12-26: editing must not "retrigger Quick Add dates
    /// that were already in the task text"). Deleted and typed again, it is typed.
    private func isStored(_ phrase: QuickAddDisabledPhrase) -> Bool {
        let words = phrase.core
        let bytes = Array(title.utf8)
        guard words.start >= 0, words.length > 0, words.start + words.length <= bytes.count else { return false }
        return (words.start..<(words.start + words.length)).allSatisfy { offset in
            untouched.contains { $0.contains(offset) } || Self.marks.contains(bytes[offset])
        }
    }

    /// Space, tab and the marks that part words without being any: , . ; (not the colon, which makes "5 30" the time 5:30).
    private static let marks: Set<UInt8> = [0x20, 0x09, 0x2C, 0x2E, 0x3B]

    private func isStored(_ token: QuickAddToken) -> Bool {
        QuickAddDisabledPhrase(token, in: title).map(isStored) ?? false
    }

    /// The title's last word reaches its end and is one of the stored title's.
    private var endsInStoredWord: Bool {
        let bytes = Array(title.utf8)
        let isSpace = { (byte: UInt8) in byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D }
        guard let last = bytes.last, !isSpace(last) else { return false }
        var start = bytes.count - 1
        while start > 0, !isSpace(bytes[start - 1]) { start -= 1 }
        return untouched.contains { $0.lowerBound <= start && bytes.count <= $0.upperBound }
    }

    /// What the title's phrases set, read against `task` (`TitlePhrases`). `.final` (the default) is what Confirm
    /// saves and so what the editor's rows and pills show while it is typed (brief 127: a friend's "!30mb" at the
    /// very end of a timed task's title left the Reminder pill on "8:00 PM" until a space came, so it looked dead,
    /// though Confirm saved it). Only the highlights wait for the space (`parsed(_:for:_:)`, `.live`).
    func phrases(_ parser: QuickAddParser, for task: TaskItem, _ mode: QuickAddParser.Mode = .final,
                 waking: Bool = true) -> TitlePhrases {
        TitlePhrases(text: title, result: parsed(parser, for: task, mode, waking: waking), dueDate: task.dueDate,
                     hasDueTime: task.hasDueTime, repeats: task.recurrenceRule, calendar: parser.dateParser.calendar,
                     now: parser.dateParser.now)
    }

    /// A highlight clicked, tapped or backspaced: its words stay in the title as text. `token` comes from
    /// `parsed(_:for:_:)` of the current title.
    mutating func disable(_ token: QuickAddToken) {
        guard let phrase = QuickAddDisabledPhrase(token, in: title) else { return }
        switchedOff.insert(phrase)
    }

    /// Undo of `disable(_:)`: the phrase lights up again.
    mutating func switchBackOn(_ token: QuickAddToken) {
        guard let phrase = QuickAddDisabledPhrase(token, in: title) else { return }
        switchedOff = switchedOff.filter { $0.core != phrase.core }
    }

    /// A row picked from the reminder list on "!" (brief 175): its words take the typed "!…"'s place (`word`, the
    /// word's UTF-16 stretch of the title) with a space after them, typed in this session, so read at once; the row of
    /// a reminder already whole as typed leaves the title as it is (`ReminderSuggestions.picking`, brief 180). Where
    /// the caret goes: after that space.
    @discardableResult
    mutating func pick(_ suggestion: ReminderSuggestion, for word: ReminderSuggestions.BangWord) -> Int {
        let picked = ReminderSuggestions.picking(suggestion, for: word, in: title)
        title = picked.text
        return picked.cursor
    }

    /// A value picked in the editor replaces the typed phrases of its kinds (`include` narrows them): they leave
    /// the title, as a chip replaces its phrase in the quick-add card, one at a time so the stored title's words
    /// keep their place. `keepingStored`: a woken stored reminder (brief 127) stays where it is, back to sleep (the
    /// time is going), rather than leaving the title.
    mutating func removeTyped(_ kinds: Set<QuickAddToken.Kind>, _ parser: QuickAddParser, for task: TaskItem,
                              keepingStored: Bool = false, where include: (QuickAddToken) -> Bool = { _ in true }) {
        let text = title
        let spans = parsed(parser, for: task, .final).tokens
            .filter { kinds.contains($0.kind) && include($0) && !(keepingStored && isStored($0)) }
            .compactMap { QuickAddDisabledPhrase($0, in: text).map { $0.start..<($0.start + $0.length) } }
            .sorted { $0.lowerBound > $1.lowerBound }
        for span in spans { title = Self.removing(span, from: title) }
    }

    /// The date card's day (a new day keeps the time of day); nil is "No date", which takes the time away and with
    /// it the reminder before the time, as clearing the time does (brief 127: stored, it would have come back the
    /// day a time was set again).
    @MainActor
    static func pickDay(_ day: Date?, for task: TaskItem, in context: ModelContext) {
        if day == nil { task.reminderOffsetMinutes = nil }
        TaskActions.reschedule(task, to: day, in: context)
    }

    /// `text` without the UTF-8 stretch `span` and one space beside it (the one before, else the one after), so
    /// the words either side keep one space between them and nothing else moves.
    static func removing(_ span: Range<Int>, from text: String) -> String {
        let bytes = Array(text.utf8)
        guard span.lowerBound >= 0, span.upperBound <= bytes.count, !span.isEmpty else { return text }
        var lower = span.lowerBound, upper = span.upperBound
        let isSpace = { (byte: UInt8) in byte == 0x20 || byte == 0x09 }
        if lower > 0, isSpace(bytes[lower - 1]) {
            lower -= 1
        } else if upper < bytes.count, isSpace(bytes[upper]) {
            upper += 1
        }
        return String(decoding: bytes[..<lower] + bytes[upper...], as: UTF8.self)
    }

    /// `spans` (UTF-8 stretches of `old`) after the text became `new`: a stretch before the change stays, one
    /// after it moves with it, one the change reaches is cut where the change is (typing inside a word splits
    /// it, so the word is no longer untouched). Where the change could sit in more than one place (a letter
    /// typed next to the same letter), the place that splits no word wins, then the one keeping most. A word the change
    /// covers without changing it (the keyboard's capital, a line rewritten) stays untouched (`EditedWords`, brief 220).
    /// Stretches that meet are one: a slip in the middle of a word, taken back, leaves the word whole.
    static func carried(_ spans: [Range<Int>], from old: String, to new: String) -> [Range<Int>] {
        var whole: [Range<Int>] = []
        for stretch in pieces(of: spans, from: old, to: new).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = whole.last, stretch.lowerBound <= last.upperBound {
                whole[whole.count - 1] = last.lowerBound..<max(last.upperBound, stretch.upperBound)
            } else {
                whole.append(stretch)
            }
        }
        return whole
    }

    private static func pieces(of spans: [Range<Int>], from old: String, to new: String) -> [Range<Int>] {
        guard !spans.isEmpty, !EditedWords.isSame(old, new) else { return spans }
        let a = Array(old.utf8), b = Array(new.utf8)
        let shortest = min(a.count, b.count)
        // Common prefix first, then suffix; and the other way round.
        var prefix = 0
        while prefix < shortest, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < shortest - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        var suffix2 = 0
        while suffix2 < shortest, a[a.count - 1 - suffix2] == b[b.count - 1 - suffix2] { suffix2 += 1 }
        var prefix2 = 0
        while prefix2 < shortest - suffix2, a[prefix2] == b[prefix2] { prefix2 += 1 }

        let isSpace = { (byte: UInt8) in byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D }
        func splits(_ offset: Int) -> Int {
            offset > 0 && offset < a.count && !isSpace(a[offset - 1]) && !isSpace(a[offset]) ? 1 : 0
        }
        /// A stretch kept, where it was and where it is; `isWord`: one the change covers.
        struct Piece {
            var old: Range<Int>
            var new: Range<Int>
            var span: Int
            var isWord = false
        }
        func candidate(_ p: Int, _ s: Int) -> (pieces: [Piece], splits: Int, kept: Int) {
            let changedEnd = a.count - s, delta = b.count - a.count
            var result: [Piece] = []
            for (index, span) in spans.enumerated() {
                if span.lowerBound < p {
                    let kept = span.lowerBound..<min(span.upperBound, p)
                    result.append(Piece(old: kept, new: kept, span: index))
                }
                if span.upperBound > changedEnd {
                    let kept = max(span.lowerBound, changedEnd)..<span.upperBound
                    result.append(Piece(old: kept, new: (kept.lowerBound + delta)..<(kept.upperBound + delta), span: index))
                }
            }
            result.removeAll { $0.old.isEmpty }
            return (result, splits(p) + splits(changedEnd), result.reduce(0) { $0 + $1.old.count })
        }
        let first = candidate(prefix, suffix), second = candidate(prefix2, suffix2)
        let takesSecond = second.splits < first.splits || (second.splits == first.splits && second.kept > first.kept)
        var pieces = takesSecond ? second.pieces : first.pieces

        let words = EditedWords.unchanged(from: a, to: b, prefix: takesSecond ? prefix2 : prefix, suffix: takesSecond ? suffix2 : suffix)
        for word in words {
            guard let span = spans.firstIndex(where: { $0.lowerBound <= word.old.lowerBound && word.old.upperBound <= $0.upperBound })
            else { continue }
            pieces.append(Piece(old: word.old, new: word.new, span: span, isWord: true))
        }
        guard pieces.contains(where: \.isWord) else { return pieces.map(\.new) }
        // A word kept joins what stood beside it in the same stretch, with only space between them then and now, so a
        // phrase of several words ("next friday") stays in one piece.
        pieces.sort { ($0.new.lowerBound, $0.new.upperBound) < ($1.new.lowerBound, $1.new.upperBound) }
        var joined: [Piece] = []
        for piece in pieces {
            if var last = joined.last, last.span == piece.span, last.isWord || piece.isWord,
               piece.old.lowerBound >= last.old.lowerBound,
               piece.new.lowerBound <= last.new.upperBound
                || (piece.old.lowerBound >= last.old.upperBound
                    && EditedWords.isBlank(a, last.old.upperBound..<piece.old.lowerBound)
                    && EditedWords.isBlank(b, last.new.upperBound..<piece.new.lowerBound)) {
                last.old = last.old.lowerBound..<max(last.old.upperBound, piece.old.upperBound)
                last.new = last.new.lowerBound..<max(last.new.upperBound, piece.new.upperBound)
                last.isWord = true
                joined[joined.count - 1] = last
            } else {
                joined.append(piece)
            }
        }
        return joined.map(\.new)
    }

    // MARK: Sub-tasks

    mutating func startAddingSubtask() {
        isAddingSubtask = true
    }

    /// Return in the sub-task field: adds it and keeps the field open, empty, for the next; an empty
    /// Return closes the field. True if a sub-task was added.
    @MainActor
    @discardableResult
    mutating func submitNewSubtask(to task: TaskItem, in context: ModelContext) throws -> Bool {
        guard !Self.trimmed(newSubtask).isEmpty else {
            newSubtask = ""
            isAddingSubtask = false
            return false
        }
        try TaskActions.addSubtask(newSubtask, to: task, in: context)
        newSubtask = ""
        return true
    }

    mutating func beginRenaming(_ subtask: TaskItem) {
        renaming = Rename(id: subtask.id, text: subtask.title, opened: subtask.title)
    }

    /// Return in a sub-task's title, or leaving it: the new name lands (a blank one keeps the old).
    @MainActor
    mutating func finishRenaming(in context: ModelContext) {
        guard let renaming else { return }
        self.renaming = nil
        Self.land(renaming, in: context)
    }

    @MainActor
    static func land(_ rename: Rename, in context: ModelContext) {
        guard rename.isTyped else { return }
        let id = rename.id
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
        guard let subtask = try? context.fetch(descriptor).first,
              let title = titleToSave(rename.text, current: subtask.title) else { return }
        subtask.title = title
        subtask.touch()
        try? context.save()
    }
}
