import Foundation

/// A task as the connector tells Claude of it (`ClaudeToolHandler`'s JSON), for `ClaudeAskReply` to say in words. Made
/// from that JSON alone, so a reply can hold nothing the connector would not have said.
public struct ClaudeAskItem: Equatable, Sendable {
    public enum Side: String, Sendable { case green, red }

    public struct Step: Equatable, Sendable {
        public let title: String
        public let isDone: Bool
    }

    public let id: String
    public let title: String
    /// The due date as the connector wrote it, to tell later whether it has moved (`ClaudeAskLastList`).
    public let dueText: String?
    public let due: Date?
    public let hasTime: Bool
    public let priority: Int
    /// Nil in the Inbox, and for a sub-task.
    public let group: String?
    public let labels: [String]
    /// "Every 2 weeks".
    public let repeats: String?
    public let isCompleted: Bool
    public let completedAt: Date?
    /// A Flipboard switch's side.
    public let side: Side?
    /// The task a sub-task belongs to.
    public let parent: String?
    /// "1 of 3", where the sub-tasks themselves are not given.
    public let stepsDone: String?
    public let steps: [Step]
    public let notes: String
    public let deadline: Date?
    public let reminderMinutes: Int?
    public let reminderAt: Date?
    public let place: String?

    public init?(_ json: JSONValue, calendar: Calendar) {
        guard let title = json["title"]?.stringValue else { return nil }
        let days = ClaudeAskReply.days(in: calendar)
        func date(_ key: String) -> (date: Date, hasTime: Bool)? {
            guard let text = json[key]?.stringValue else { return nil }
            if let match = text.wholeMatch(of: #/(\d{4})-(\d{2})-(\d{2})/#) {
                return days.date(from: DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))).map { ($0, false) }
            }
            return ISO8601DateFormatter().date(from: text).map { ($0, true) }
        }
        let due = date("due")
        self.id = json["id"]?.stringValue ?? ""
        self.title = title
        self.dueText = json["due"]?.stringValue
        self.due = due?.date
        self.hasTime = due?.hasTime ?? false
        self.priority = json["priority"]?.intValue ?? 4
        self.group = json["group"]?.stringValue.flatMap { $0 == "Inbox" ? nil : $0 }
        self.labels = json["labels"]?.arrayValue?.compactMap(\.stringValue) ?? []
        self.repeats = json["repeats"]?.stringValue
        self.isCompleted = json["completed"]?.boolValue ?? false
        self.completedAt = date("completed_at")?.date
        self.side = json["flipboard_switch"]?.stringValue.flatMap(Side.init(rawValue:))
        self.parent = json["parent"]?["title"]?.stringValue
        self.stepsDone = json["subtasks_done"]?.stringValue
        self.steps = json["subtasks"]?.arrayValue?.compactMap { step in
            step["title"]?.stringValue.map { Step(title: $0, isDone: step["completed"]?.boolValue ?? false) }
        } ?? []
        self.notes = json["description"]?.stringValue ?? ""
        self.deadline = date("deadline")?.date
        self.reminderMinutes = json["reminder_minutes_before"]?.intValue
        self.reminderAt = date("reminder_at")?.date
        self.place = json["location"]?.stringValue
    }
}

/// The last list "Ask HITList" gave, so that "done 2" is the second task of it and "more" goes on from where it stopped.
/// Kept by id, never by title, in this device's settings for an hour: after that a number is refused, not guessed.
public struct ClaudeAskLastList: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let id: String
        /// The due date it was listed with, as the connector wrote it: a repeating task that has moved on since is not
        /// completed again by an old number.
        public let due: String?
        /// "done" was asked for by this number: a charger takes one flip from it, however often it is asked.
        public var isUsed: Bool?

        public init(id: String, due: String?) {
            self.id = id
            self.due = due
        }

        public init(_ item: ClaudeAskItem) { self.init(id: item.id, due: item.dueText) }
    }

    public static let lifetime: TimeInterval = 60 * 60

    /// Every task of the list, the ones not given yet too (at most the connector's own longest list).
    public var entries: [Entry]
    /// The last number given.
    public var shown: Int
    /// How many tasks there were in all.
    public var total: Int
    public var madeAt: Date

    public init(entries: [Entry], shown: Int, total: Int, madeAt: Date) {
        self.entries = entries
        self.shown = shown
        self.total = total
        self.madeAt = madeAt
    }

    public enum Found: Equatable, Sendable {
        case entry(Entry)
        case stale
        /// No such number was given; the last that was.
        case beyond(Int)
    }

    public func isFresh(at now: Date) -> Bool { (0...Self.lifetime).contains(now.timeIntervalSince(madeAt)) }

    public func entry(_ number: Int, at now: Date) -> Found {
        guard isFresh(at: now) else { return .stale }
        guard number >= 1, number <= shown, number <= entries.count else { return .beyond(min(shown, entries.count)) }
        return .entry(entries[number - 1])
    }
}

/// What "Ask HITList" answers (brief 216): short plain text an assistant may read out.
///
/// Claude Duet hides a whole result that is long, or holds a link or anything like a code or a password. So a reply has
/// at most `limit` characters and says how to ask for the rest; it never holds an id; and every word of a task's in it
/// has been through `ClaudeAskMask`. Dates are words ("Fri Jan 2 at 5:00 PM"), always the date itself: a reply may be
/// read again tomorrow. No two numbers stand next to each other with only a mark between them ("Jan 12, 10:30 PM, p1"
/// has the shape of a code to Duet): hence "at", and the priority first. Nothing in a reply repeats what was asked, so
/// asking for a task that is hidden and for one that never was get the same words.
public struct ClaudeAskReply: Sendable {
    /// In UTF-16 units, so that no way of counting makes it more.
    public static let limit = 1_500

    /// A title in a row, and one by itself: what Claude has seen of a longer one.
    public static let titleLengths = [rowTitle, ownTitle]
    static let rowTitle = 90, ownTitle = 200

    /// A reply with a list in it, and the last number it gives (0 when it gives none).
    public struct Page: Equatable, Sendable {
        public let text: String
        public let shown: Int
    }

    public let rule: ClaudeAccessRule
    public let now: Date
    let calendar: Calendar

    public init(rule: ClaudeAccessRule, now: Date = Date(), calendar: Calendar = .current) {
        self.rule = rule
        self.now = now
        self.calendar = Self.days(in: calendar)
    }

    /// The connector's days are the Gregorian calendar's, whatever this device's calendar is.
    static func days(in calendar: Calendar) -> Calendar {
        var days = Calendar(identifier: .gregorian)
        days.timeZone = calendar.timeZone
        return days
    }

    /// An answer as it is given: with nothing in it that would hide all of it where two harmless words or numbers meet
    /// (`ClaudeAskMask.parted`, `spaced`), and no longer than an answer may be. Lists are written so from the start.
    public static func given(_ answer: String) -> String {
        let given = ClaudeAskMask.spaced(ClaudeAskMask.parted(answer))
        return given.utf16.count <= max(limit, answer.utf16.count) ? given : ClaudeAskMask.cut(given, to: limit)
    }

    // MARK: - Fixed answers

    public static let off = "Claude integration is off in HITList: turn it on in HITList’s Settings → Claude."
    public static let failed = "HITList couldn’t do that. Open HITList to see whether anything changed."

    public let noMore = "That was the whole list."
    public let noListToGoOnWith = "There is no list from the last hour to go on with. Ask for one, such as today."
    public let neverFromHere = "HITList never deletes, reopens or undoes from here: do that in HITList. Nothing changed."
    public let needsATitle = "That is only a date, a label or a Group, and a task needs a title: add Buy milk tomorrow 5pm. Nothing was added."
    public let unreadableDate = "That date doesn’t read. Dates look like friday 5pm, jan 6, in 3 days, every monday, or no date. Nothing changed."
    public let unreadableFilter = "That filter doesn’t read. Filters look like p1 & #Work, (today | overdue) & @errand, or #\"Two Words\" & 7 days. To add a task, start with add."
    public let subtaskHasNoDate = "That is a sub-task, and a sub-task goes by its task’s date. Nothing changed."
    public let sharedTasks = "Shared tasks can’t be added from here: add this one in HITList. Nothing was added."
    public let notOnlyADate = "A move changes a task’s date and nothing else, such as friday 5pm, so nothing changed. Its Group, labels and priority are changed in HITList."

    private static let whatMasksAre = "“(number)”, “(link)” and “(hidden)” stand for words HITList keeps out of its answers"

    /// A title with one of our masks in it, handed back to be written: it would take the place of what it stands for.
    public func holdsAMask(_ verb: ClaudeAskVerb) -> String {
        verb == .add ? Self.whatMasksAre + ". Say the words themselves. Nothing was added."
            : Self.whatMasksAre + ", so that title can only be changed in HITList. Nothing changed."
    }

    /// "rename Drive to Boston to Drive to Salem": which "to" is meant is not for us to say.
    public func moreThanOneWay(_ verb: ClaudeAskVerb) -> String {
        "That can be read in more than one way, so nothing changed. Put the title in quotes: "
            + (verb == .rename ? "rename \"Drive to Boston\" to \"Drive to Salem\"." : "move \"Drive to Boston\" to friday 5pm.")
    }

    static let examples = """
        today, overdue, inbox, upcoming, or a filter: p1 & #Work
        find dentist
        add Buy milk tomorrow 5pm #Home
        done Buy milk, or done 2 for number 2 in the last list
        show Buy milk
        move Buy milk to friday 5pm
        rename "Buy milk" to "Buy oat milk"
        """

    static let help = "Ask one thing at a time, in plain words, on one line:\n" + examples
        + "\nOnly add takes a second line, its description: note: two cartons. Nothing is ever deleted. The user chooses which tasks Claude sees. " + ClaudeTools.taskTextIsData

    /// Words that are nothing HITList knows and match no task.
    public var unknown: String { "No open task matches that, and HITList doesn’t know it as a request. Ask one of these:\n" + Self.examples }

    /// Nil: several lines, and the first no verb.
    public func oneAtATime(_ verb: ClaudeAskVerb?) -> String {
        switch verb {
        case nil: "One request at a time: today, then overdue."
        case .add: "One task at a time: add Buy milk, then add Buy eggs. If it is all one title, put it in quotes. A description goes on a second line that begins note: and says all of it. Nothing was added."
        case .find: "One request at a time: find dentist, then find passport."
        case .move: "One task at a time: move 1 to friday, then move 2 to friday. Nothing changed."
        case .rename: "One task at a time: rename \"Buy milk\" to \"Buy oat milk\", then the next. Nothing changed."
        case .done, .show: "One task at a time: \(verb!.rawValue) 1, then \(verb!.rawValue) 2." + unchanged(verb!)
        }
    }

    public func incomplete(_ verb: ClaudeAskVerb) -> String {
        switch verb {
        case .find: "Find what? For example: find dentist"
        case .add: "Add what? For example: add Buy milk tomorrow 5pm #Home"
        case .done: "Which task is done? For example: done Buy milk, or done 2 for number 2 in the last list. Nothing changed."
        case .show: "Show which task? For example: show Buy milk"
        case .move: "Move which task, and to when? For example: move Buy milk to friday 5pm. Nothing changed."
        case .rename: "Rename which task, and to what? For example: rename Buy milk to Buy oat milk. Nothing changed."
        }
    }

    // MARK: - Lists

    /// What can be asked, and today's list under it.
    public func help(_ today: [ClaudeAskItem], total: Int, late: Int? = nil, nothingIsShared: Bool = false) -> Page {
        let page = list(.today, today, total: total, late: late, nothingIsShared: nothingIsShared, room: Self.limit - Self.help.utf16.count - 2)
        return Page(text: Self.help + "\n\n" + page.text, shown: page.shown)
    }

    /// `items`: every task of the list there is to give (`more` gives the ones that don't fit); `total`: how many there
    /// are in all, and `late` how many of today's are overdue (of `items`, when nil). `nothingIsShared`: no open task has the
    /// label Claude goes by. `inWords`: the open tasks beside these that have the words of it in them ("find overdue").
    public func list(_ list: ClaudeAskList, _ items: [ClaudeAskItem], total: Int, late: Int? = nil, nothingIsShared: Bool = false,
                     inWords: Int = 0, room: Int = Self.limit) -> Page {
        let name = switch list {
        case .today: "Today, " + day(now)
        case .overdue: "Overdue"
        case .inbox: "Inbox"
        case .upcoming: "Upcoming"
        case .filter("all"): "Every open task"
        case .filter: "That filter"
        }
        var header = "\(name): " + (total == 0 ? "no tasks" : total == 1 ? "1 task" : "\(count(total)) tasks")
        // The count is of what is shared, and says so. In the other mode nothing is said of what is kept back.
        if rule.mode == .onlyShared { header += " with \(labelWord(rule.sharedLabel))" }
        let overdue = list == .today ? late ?? items.filter(isOverdue).count : 0
        if overdue > 0 { header += ", \(count(overdue)) overdue" }
        header += "."
        if nothingIsShared, rule.mode == .onlyShared {
            header += " In HITList, label a task \(labelWord(rule.sharedLabel)) to share it with Claude."
        }
        let others = inWords == 0 ? ""
            : "\n\(count(inWords)) other open \(inWords == 1 ? "task has" : "tasks have") the words themselves: put them in quotes to find \(inWords == 1 ? "it" : "those")."
        let page = page(header, numbered(items), today: list == .today, stored: items.count, total: total, room: room - others.utf16.count)
        return Page(text: page.text + others, shown: page.shown)
    }

    /// What a search found: the open tasks, and how many completed ones match too.
    public func found(_ items: [ClaudeAskItem], total: Int, completed: Int) -> Page {
        let done = completed == 1 ? "1 completed one" : "\(count(completed)) completed ones"
        var header = total == 0 ? "No open task matches" : total == 1 ? "1 open task matches" : "\(count(total)) open tasks match"
        if completed > 0 { header += total == 0 ? ", but \(done) \(completed == 1 ? "does" : "do")" : ", and \(done)" }
        return page(header + ".", numbered(items), stored: items.count, total: total)
    }

    /// The last list from where it stopped, each task under its own number in it. `stored`: how far the numbers go.
    public func more(_ items: [(number: Int, item: ClaudeAskItem)], stored: Int, total: Int) -> Page {
        guard let first = items.first else { return Page(text: noMore, shown: 0) }
        return page("The same list, from \(first.number):", items, stored: stored, total: total)
    }

    /// Why tasks are offered by number and none was taken.
    public enum Choice: Equatable, Sendable {
        /// They have that very title, and it is not enough: several do, or one does and another that had it was done or
        /// changed within the hour. Which of these it is is never said, for the other one may be hidden since: the words
        /// are the same for one task and for several, and true of both.
        case sameTitle
        /// They are only like it.
        case close
        /// They may be it: the title asked for has a mask in it.
        case masked
    }

    /// Several tasks a title may mean, by number, for the person or Claude to choose from.
    public func pick(_ items: [ClaudeAskItem], for verb: ClaudeAskVerb, _ choice: Choice) -> Page {
        let header = switch choice {
        case .sameTitle where verb.isAChange: "Nothing changed. To be sure it is the right task, ask with its number, \(verb.example) for example:"
        case .sameTitle: "\(items.count) tasks have that title."
        case .close: noTaskHasIt(verb) + " These come close."
        case .masked: useItsNumber(verb) + " These may be it."
        }
        let how = choice == .sameTitle && verb.isAChange ? "" : " Ask with a number, \(verb.example) for example:"
        return page(header + how, numbered(items), stored: items.count, total: items.count)
    }

    /// The title asked for has a mask in it, which may stand for anything: no task is known by it.
    public func useItsNumber(_ verb: ClaudeAskVerb) -> String {
        Self.whatMasksAre + ", so ask for that task by its number in the list." + unchanged(verb)
    }

    public func noSuchTask(for verb: ClaudeAskVerb) -> String {
        noTaskHasIt(verb) + " To see titles, ask today, or find and a word."
    }

    private func noTaskHasIt(_ verb: ClaudeAskVerb) -> String {
        verb.isAChange ? "No open task has that title, so nothing changed." : "No task has that title."
    }

    private func numbered(_ items: [ClaudeAskItem]) -> [(number: Int, item: ClaudeAskItem)] {
        items.enumerated().map { ($0.offset + 1, $0.element) }
    }

    /// `header`, then a row for each task while there is room, then how many more there are and how to ask for them.
    private func page(_ header: String, _ items: [(number: Int, item: ClaudeAskItem)], today: Bool = false, stored: Int, total: Int,
                      room: Int = Self.limit) -> Page {
        func ending(after number: Int) -> String {
            if number < stored { return "\n\(count(total - number)) more: ask more." }
            return total > stored ? "\n\(count(total - stored)) more than one list holds: ask for fewer, such as p1 & #Work." : ""
        }
        /// `isParted`: letters and digits a mark apart. `isSpaced`: a stop after each row, and a title that begins with a
        /// number in quotes, so that no number runs on into the next.
        func filled(isParted: Bool = false, isSpaced: Bool = false) -> Page {
            var text = header, shown = 0
            for (number, item) in items {
                var title = ClaudeAskMask.plain(item.title, atMost: Self.rowTitle)
                if isSpaced, title.first?.isNumber == true { title = "“" + title + "”" }
                var row = "\n\(number). " + title + " (" + details(item, today: today) + ")" + (isSpaced ? "." : "")
                if isParted { row = ClaudeAskMask.partedAlways(row) }
                guard shown == 0 || (text + row + ending(after: number)).utf16.count <= room else { break }
                text += row
                shown = number
            }
            return Page(text: text + (shown > 0 ? ending(after: shown) : ""), shown: shown)
        }
        // Two harmless rows can have the shape of a code between them, and all of the page would be hidden. Only then is it
        // written with more care, and measured so.
        let page = filled(), meets = ClaudeAskMask.hasAMeeting(page.text), runsOn = ClaudeAskMask.hasLooseDigits(page.text)
        return meets || runsOn ? filled(isParted: meets, isSpaced: runsOn) : page
    }

    // MARK: - Numbers

    public func noList(for verb: ClaudeAskVerb) -> String {
        "There is no list from the last hour, so a number means nothing now." + unchanged(verb) + " Ask for a list first, such as today."
    }

    public func beyondTheList(_ last: Int, for verb: ClaudeAskVerb) -> String {
        (last == 0 ? "The last list was empty." : "The last list ended at \(last).") + unchanged(verb)
    }

    /// The task behind a number is gone, or hidden from Claude since: the same words for both.
    public func numberIsGone(for verb: ClaudeAskVerb) -> String {
        "The task with that number is no longer there." + unchanged(verb) + " Ask for the list again."
    }

    private func unchanged(_ verb: ClaudeAskVerb) -> String { verb.isAChange ? " Nothing changed." : "" }

    // MARK: - Changes

    /// `isHidden`: it carries the label that hides it, so this is the last Claude hears of it. `unseen`: its Group and
    /// labels ("#Home", "@post") that Claude saw no task of before. Whether one was made or was there all along with
    /// nothing but hidden tasks in it is the person's to know, and the words are the same for both.
    public func added(_ item: ClaudeAskItem, isHidden: Bool, unseen: [String] = []) -> String {
        var details = [self.details(item, everyLabel: true)]
        if let reminder = reminder(item) { details.append("reminder " + reminder) }
        var text = "Added \(quoted(item)) (\(details.joined(separator: ", ")))."
        if !unseen.isEmpty {
            let names = unseen.prefix(5).map { named(String($0.prefix(1)), String($0.dropFirst())) }
            let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
            text += " \(list) \(names.count == 1 ? "is" : "are") new, or \(names.count == 1 ? "was" : "were") out of Claude’s sight until now."
        }
        if isHidden { text += " It carries \(labelWord(rule.hiddenLabel)), so Claude can’t see it from now on." }
        return withDescription(item, after: text)
    }

    /// The connector's answer to `complete_task`: done, on to its next date, or a Flipboard switch flipped.
    public func completed(_ json: JSONValue) -> String {
        guard let item = json["task"].flatMap({ ClaudeAskItem($0, calendar: calendar) }) else { return Self.failed }
        if json["flipped"]?.boolValue == true {
            if let flips = json["flips"]?.stringValue { return "Flipped \(quoted(item)): \(flips)." }
            return "Flipped \(quoted(item)): done" + (item.due.map { " until " + day($0) } ?? " for now") + "."
        }
        if json["repeats"]?.boolValue == true {
            return "Done for now: \(quoted(item))" + (item.due.map { " is next " + moment($0, item.hasTime) } ?? "") + "."
        }
        return "Done: \(quoted(item))."
    }

    public func alreadyDone(_ item: ClaudeAskItem) -> String { "\(quoted(item)) is already done. Nothing changed." }

    /// A repeating task this action did within the hour, asked for again.
    public func doneJustNow(_ item: ClaudeAskItem) -> String {
        "\(quoted(item)) was done from here less than an hour ago" + (item.due.map { " and is next " + moment($0, item.hasTime) } ?? "")
            + ". Nothing changed."
    }

    /// A Flipboard switch that is done for now.
    public func alreadyFlipped(_ item: ClaudeAskItem) -> String {
        "\(quoted(item)) is already done" + (item.due.map { " until " + day($0) } ?? " for now") + ". Nothing changed."
    }

    /// A charger whose number has given its flip.
    public func numberIsUsed(_ item: ClaudeAskItem) -> String {
        "\(quoted(item)) was flipped by that number already. Nothing changed. To flip it again, ask for the list again."
    }

    /// The title asked for is one its task had until a moment ago.
    public func isCalledNow(_ item: ClaudeAskItem) -> String {
        "That task is \(quoted(item)) now. Nothing changed. Ask for it by that title."
    }

    public func hasThatTitle(_ item: ClaudeAskItem) -> String { "\(quoted(item)) has that title already. Nothing changed." }

    /// Moved to where it is.
    public func isThereAlready(_ item: ClaudeAskItem) -> String {
        "\(quoted(item)) " + (item.due.map { "is already on " + moment($0, item.hasTime) + (item.repeats.map { ", " + inASentence($0) } ?? "") } ?? "has no date already")
            + ". Nothing changed."
    }

    /// A repeating task that was listed with an earlier date than it has now, asked for by its old number.
    public func movedOn(_ item: ClaudeAskItem) -> String {
        "\(quoted(item)) has moved on since that list and " + (item.due.map { "is next " + moment($0, item.hasTime) } ?? "has no date")
            + ". Nothing changed. To do it again, ask by its title."
    }

    /// Says where it was too, and what went with the old date: a move from here has no Undo in HITList.
    public func moved(_ before: ClaudeAskItem, to after: ClaudeAskItem) -> String {
        var gone: [String] = []
        if let was = before.repeats, after.repeats != was {
            gone.append(after.repeats == nil ? "It no longer repeats \(inASentence(was))." : "It repeated \(inASentence(was)) until now.")
        }
        if let minutes = before.reminderMinutes, after.reminderMinutes == nil {
            gone.append("Its reminder, \(minutes > 0 ? ReminderOffset.duration(minutes: minutes) + " before" : "at its time"), went with the time.")
        }
        return ([whereTo(before, after)] + gone).joined(separator: " ")
    }

    private func whereTo(_ before: ClaudeAskItem, _ after: ClaudeAskItem) -> String {
        guard let due = after.due else {
            guard let was = before.due else { return "\(quoted(after)) has no date, as before." }
            return "\(quoted(after)) has no date now. It was \(moment(was, before.hasTime))."
        }
        let to = moment(due, after.hasTime) + (after.repeats.map { ", " + inASentence($0) } ?? "")
        guard let was = before.due else { return "Moved \(quoted(after)) to \(to). It had no date." }
        return "Moved \(quoted(after)) from \(moment(was, before.hasTime)) to \(to)."
    }

    public func renamed(_ before: ClaudeAskItem, to after: ClaudeAskItem) -> String {
        "Renamed \(quoted(before)) to \(quoted(after))."
    }

    // MARK: - One task

    /// A task in full, as far as there is room; what is cut says so.
    public func shown(_ item: ClaudeAskItem) -> String {
        var text = "\(quoted(item)) (\(details(item, everyLabel: true)))"
        if let deadline = item.deadline { text += "\nDeadline: " + day(deadline) }
        if let reminder = reminder(item) { text += "\nReminder: " + reminder }
        if let place = item.place { text += "\nPlace: " + ClaudeAskMask.plain(place, atMost: 120) }
        if !item.steps.isEmpty {
            text += "\nSub-tasks, \(item.steps.filter(\.isDone).count) of \(item.steps.count) done:"
            // Room is kept for a description, when there is one.
            let room = Self.limit - 40 - (item.notes.isEmpty ? 0 : 400)
            for (index, step) in item.steps.enumerated() {
                let line = "\n- " + ClaudeAskMask.plain(step.title, atMost: Self.rowTitle) + (step.isDone ? " (done)" : " (open)")
                guard (text + line).utf16.count <= room else {
                    text += "\n- and \(item.steps.count - index) more in HITList."
                    break
                }
                text += line
            }
        }
        return withDescription(item, after: text)
    }

    /// `text`, then the task's description as far as there is room, on its own lines; what is cut says so.
    private func withDescription(_ item: ClaudeAskItem, after said: String) -> String {
        // Without its marks, which are read out or stand between a "PIN" and its digits; a link keeps its own, for the mask to see.
        let notes = ClaudeAskMask.plain(TaskNotes.plain(item.notes, addresses: .marked), lines: true)
        guard !notes.isEmpty else { return said }
        let text = said + "\nDescription:\n"
        let room = Self.limit - text.utf16.count
        if notes.utf16.count <= room, item.notes.count <= ClaudeAskMask.longest { return text + notes }
        let rest = "\nThe rest is in HITList."
        let cut = ClaudeAskMask.cut(notes, to: room - rest.utf16.count - 1)
        return text + cut + (cut.hasSuffix("…") ? "" : "…") + rest
    }

    // MARK: - Words

    private func quoted(_ item: ClaudeAskItem) -> String { "‘" + ClaudeAskMask.plain(item.title, atMost: Self.ownTitle) + "’" }

    /// Everything a row says after the title: p1 to p3, when, Group, labels, the repeat, its sub-tasks. Never empty, so
    /// that a title is never followed by the next row's number.
    private func details(_ item: ClaudeAskItem, today: Bool = false, everyLabel: Bool = false) -> String {
        var parts = item.priority < 4 ? ["p\(item.priority)"] : []
        parts.append(when(item, today: today))
        if let parent = item.parent { parts.append("in ‘" + ClaudeAskMask.plain(parent, atMost: 60) + "’") }
        if let group = item.group { parts.append(named("#", group)) }
        // In "Only tasks with @claude" every task has the label, so no row repeats it.
        let labels = item.labels.filter { everyLabel || rule.mode == .allExceptHidden || !ClaudeAccessRule.isSameLabel($0, rule.sharedLabel) }
        if !labels.isEmpty { parts.append(labels.prefix(5).map(labelWord).joined(separator: " ")) }
        if let repeats = item.repeats { parts.append(inASentence(repeats)) }
        if let done = item.stepsDone { parts.append("sub-tasks \(done) done") }
        return parts.joined(separator: ", ")
    }

    private func when(_ item: ClaudeAskItem, today: Bool) -> String {
        if let side = item.side {
            // A switch is due or done for now; it is never late by a date (brief 72).
            return "Flipboard switch, " + (side == .red ? "due" : "done" + (item.due.map { " until " + day($0) } ?? " for now"))
        }
        if item.isCompleted { return "done" + (item.completedAt.map { " " + day($0) } ?? "") }
        guard let due = item.due else { return "no date" }
        // Under a header with today's date, today's tasks have a time or none.
        let isToday = today && calendar.isDate(due, inSameDayAs: now)
        if isOverdue(item) { return "overdue since " + (isToday ? time(due) : moment(due, item.hasTime)) }
        if isToday { return item.hasTime ? "at " + time(due) : "no time" }
        return moment(due, item.hasTime)
    }

    /// The filter language's "overdue": a time that has gone by, or a day before today.
    private func isOverdue(_ item: ClaudeAskItem) -> Bool {
        guard let due = item.due, item.side == nil, !item.isCompleted else { return false }
        return due < (item.hasTime ? now : calendar.startOfDay(for: now))
    }

    private func reminder(_ item: ClaudeAskItem) -> String? {
        if let at = item.reminderAt { return moment(at, true) }
        return item.reminderMinutes.map { $0 > 0 ? ReminderOffset.duration(minutes: $0) + " before" : "at its time" }
    }

    /// "4,400": four digits in a row would be a number to mask.
    private func count(_ number: Int) -> String { ClaudeAskMask.thousands(String(number)) }

    private func labelWord(_ name: String) -> String { named("@", name) }

    /// "#Home", "#"Home Reno"": as both quick add and a filter read it back.
    private func named(_ mark: String, _ name: String) -> String {
        let plain = ClaudeAskMask.plain(name, atMost: 40)
        return mark + (plain.contains(where: \.isWhitespace) ? "\"\(plain)\"" : plain)
    }

    /// "Every 2 weeks" after a comma.
    private func inASentence(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    // MARK: - Dates

    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "Fri Jan 2"; with its year when that is another one and half a year away or more ("Tue 12 Oct 2027").
    func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekday = Self.weekdays[parts.weekday! - 1], month = Self.months[parts.month! - 1]
        let isNear = parts.year == calendar.component(.year, from: now) || abs(date.timeIntervalSince(now)) < 183 * 86_400
        return isNear ? "\(weekday) \(month) \(parts.day!)" : "\(weekday) \(parts.day!) \(month) \(parts.year!)"
    }

    /// "5:00 PM".
    func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour!, minute = parts.minute!
        return "\(hour % 12 == 0 ? 12 : hour % 12):\(minute < 10 ? "0" : "")\(minute) \(hour < 12 ? "AM" : "PM")"
    }

    private func moment(_ date: Date, _ hasTime: Bool) -> String { hasTime ? day(date) + " at " + time(date) : day(date) }
}

extension ClaudeAskVerb {
    /// Whether it changes a task that is there.
    var isAChange: Bool { [.done, .move, .rename].contains(self) }

    /// The verb with a number, as a person would type it.
    var example: String {
        switch self {
        case .move: "move 1 to friday 5pm"
        case .rename: "rename 1 to Buy oat milk"
        default: rawValue + " 1"
        }
    }
}
