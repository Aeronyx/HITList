import Foundation

/// One row of the reminder list that opens on "!" in quick add (brief 175, after Todoist's): a label, the line under
/// it, and the words a pick writes into the title (`phrase`), which the parser reads back as `reminder`.
public struct ReminderSuggestion: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// Before the task's time ("10 minutes before"): a clock.
        case before
        /// That long from now ("In 15 minutes"): a calendar with a clock.
        case fromNow
        /// A clock time a few hours on ("Later"): a clock with a forward arrow.
        case later
    }

    public var kind: Kind
    public var id: String
    /// "At time of task", "10 minutes before", "In 15 minutes", "Later".
    public var label: String
    /// What a pick writes in place of the typed "!…": "!At time of task", "!10 minutes before", "!In 15 minutes",
    /// "!4:00 PM".
    public var phrase: String
    /// What a person can type instead next time: "!0mb", "!10mb", "!15m", "!4pm".
    public var code: String
    /// The grey line under the label: the code; for Later its time ("4:00 PM", "Tomorrow 9:00 AM").
    public var detail: String
    /// What the phrase sets.
    public var reminder: ReminderPhrase

    /// VoiceOver: the label, then the line under it ("10 minutes before, exclamation 10 m b"; "Later, 4:00 PM").
    public var spokenLabel: String {
        kind == .later ? "\(label), \(detail)" : "\(label), \(ReminderSuggestions.spoken(code))"
    }
}

/// The reminder list's rows, how typing narrows them, and the "!" word it answers (brief 175). Pure: the quick-add
/// card asks with the text, the caret and the task's time; the tests pin every row against the parser.
public enum ReminderSuggestions {
    /// The task has a time: these before it, then the from-now rows and Later.
    public static let beforeMinutes = [0, 10, 30, 45, 60, 120, 180, 24 * 60]
    public static let timedFromNowMinutes = [5, 15, 30]
    /// No time: from now, then Later.
    public static let untimedFromNowMinutes = [5, 15, 30, 60]

    /// Later: three hours from now, rounded up to the next whole hour; if that is after 10 PM, 9:00 AM tomorrow; if it is
    /// before 7 AM (after midnight), 9:00 AM that morning (the review of brief 175: at 00:30 it was 4:00 AM).
    public static func later(now: Date, calendar: Calendar = .current) -> Date {
        // To the minute, as "in 2 hours" counts: 1:00:30 PM is 4:00 PM, not 5.
        let minute = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        let ahead = minute.addingTimeInterval(3 * 3600)
        let hourStart = calendar.dateInterval(of: .hour, for: ahead)?.start ?? ahead
        let rounded = hourStart < ahead ? calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? ahead : hourStart
        let today = calendar.startOfDay(for: now)
        let tenPM = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: today) ?? today
        let sevenAM = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: today) ?? today
        if rounded < sevenAM { return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today) ?? rounded }
        guard rounded > tenPM else { return rounded }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    /// The rows for a task with a time (`hasTime`, typed or picked) or without, in order. `dueDate` is the task's due
    /// day, if it has one: Later's words name its day when a clock time alone would go off on another (a clock time
    /// goes off on the task's due day, `ReminderClock.date`).
    public static func rows(hasTime: Bool, dueDate: Date? = nil, now: Date, calendar: Calendar = .current) -> [ReminderSuggestion] {
        var rows: [ReminderSuggestion] = []
        if hasTime {
            rows += beforeMinutes.map(before)
            rows += timedFromNowMinutes.map(fromNow)
        } else {
            rows += untimedFromNowMinutes.map(fromNow)
        }
        rows.append(laterRow(dueDate: dueDate, now: now, calendar: calendar))
        return rows
    }

    static func before(_ minutes: Int) -> ReminderSuggestion {
        let label = minutes == 0 ? "At time of task" : String(ReminderOffset.phrase(minutes: minutes).dropFirst())
        // "!0mb" as Todoist shows it ("!at" and "!0" work too).
        let code = minutes == 0 ? "!0mb" : ReminderOffset.token(minutes: minutes)
        return ReminderSuggestion(kind: .before, id: "before-\(minutes)", label: label,
                                  phrase: ReminderOffset.phrase(minutes: minutes), code: code, detail: code,
                                  reminder: .beforeDue(minutes: minutes))
    }

    static func fromNow(_ minutes: Int) -> ReminderSuggestion {
        let span = ReminderSpan(minutes: minutes)
        return ReminderSuggestion(kind: .fromNow, id: "in-\(minutes)", label: String(span.phrase.dropFirst()),
                                  phrase: span.phrase, code: span.token, detail: span.token, reminder: .fromNow(span))
    }

    /// Later's words name a day only when the clock time alone would go off on another (the task's due day, a later one):
    /// a stored draft added after midnight, or later on the day, then holds no day already gone (the second review of
    /// brief 175). "!9:00 AM" offered at 10 PM is tomorrow's, as "!Tomorrow 9:00 AM" was.
    static func laterRow(dueDate: Date?, now: Date, calendar: Calendar) -> ReminderSuggestion {
        let at = later(now: now, calendar: calendar)
        let parts = calendar.dateComponents([.hour, .minute], from: at)
        let plain = ReminderClock(hour: parts.hour ?? 9, minute: parts.minute ?? 0)
        let isToday = calendar.isDate(at, inSameDayAs: now)
        let phrase: String
        let clock: ReminderClock
        if plain.date(dueDay: dueDate, now: now, calendar: calendar) == at {
            clock = plain
            phrase = "!" + plain.text
        } else if !isToday {
            clock = ReminderClock(hour: plain.hour, minute: plain.minute, day: 1)
            phrase = "!Tomorrow " + plain.text
        } else {
            clock = ReminderClock(hour: plain.hour, minute: plain.minute, day: 0)
            phrase = "!Today " + plain.text
        }
        return ReminderSuggestion(kind: .later, id: "later", label: "Later", phrase: phrase, code: plain.code,
                                  detail: isToday ? plain.text : "Tomorrow " + plain.text, reminder: .at(clock))
    }

    /// The row Return picks on the Mac (the second review of brief 175): `current` is the list for the text and caret as
    /// they are when the key arrives; when it is the list shown, its highlighted row, else its first (a Return queued
    /// behind a keystroke acts on the list that keystroke makes: "!30", "m", Return is In 30 minutes); nil when there is
    /// no list now, and Return is the title's.
    public static func rowForReturn(shown: [ReminderSuggestion], highlighted: Int,
                                    current: [ReminderSuggestion]) -> ReminderSuggestion? {
        guard let first = current.first else { return nil }
        guard current.map(\.id) == shown.map(\.id), current.indices.contains(highlighted) else { return first }
        return current[highlighted]
    }

    /// `rowForReturn(shown:highlighted:current:)` for the "!" word as it is when the key arrives: nil also when that row
    /// is the reminder the word already is, whole as typed, so Return is the title's and adds the task as typed (brief 180,
    /// round 2), as it did for a whole code before the list kept such a word.
    public static func rowForReturn(shown: [ReminderSuggestion], highlighted: Int, current: [ReminderSuggestion],
                                    for word: BangWord) -> ReminderSuggestion? {
        guard let row = rowForReturn(shown: shown, highlighted: highlighted, current: current) else { return nil }
        if let typed = word.typed, row.reminder == typed { return nil }
        return row
    }

    /// `row` as it is offered now, when it is picked: Later moves with the clock (a list left open a while offered an
    /// older Later); every other row is what it was.
    public static func current(_ row: ReminderSuggestion, dueDate: Date?, now: Date, calendar: Calendar = .current) -> ReminderSuggestion {
        row.kind == .later ? laterRow(dueDate: dueDate, now: now, calendar: calendar) : row
    }

    /// The rows a typed query leaves (what follows the "!" up to the caret): those whose code starts with it ("!1":
    /// !10mb, !1hb, !1db, !15m, !1h) or with a word of the label starting with it ("!h": the hours; "!in": the In rows;
    /// "!at": At time of task). Nothing typed: every row. None left: the list closes.
    ///
    /// A query that is already a whole reminder ("!30m", "!1h", "!at", "!6pm") leaves only the rows that set that same
    /// reminder: Return picks the first row, and it must write what was typed, never a longer code of the other kind
    /// ("!30m" is In 30 minutes, not 30 minutes before; the review of brief 175). None: the list closes and Return adds
    /// the task as typed.
    public static func narrowed(_ rows: [ReminderSuggestion], by query: String) -> [ReminderSuggestion] {
        let q = query.lowercased()
        guard !q.isEmpty else { return rows }
        if let typed = ReminderPhrase(token: "!" + q) { return rows.filter { $0.reminder == typed } }
        return rows.filter { row in
            row.code.dropFirst().lowercased().hasPrefix(q)
                || row.label.lowercased().split(separator: " ").contains { $0.hasPrefix(q) }
        }
    }

    /// The rows the list shows for the "!" word at the caret: the one function the quick-add card and the editor's title
    /// ask, on the iPhone, the iPad and the Mac. A reminder that reads whole as typed, with the caret moved back into it
    /// (`BangWord.typed`), leaves only its own row, or none and the list closes: it never offers another (brief 180, the
    /// review of round 36, finding 1: "!1| hour before" offered 10 minutes before first). Otherwise narrowed by what is
    /// typed between the "!" and the caret (`narrowed(_:by:)`).
    public static func narrowed(_ rows: [ReminderSuggestion], for word: BangWord) -> [ReminderSuggestion] {
        guard let typed = word.typed else { return narrowed(rows, by: word.query) }
        return rows.filter { $0.reminder == typed }
    }

    /// `text` once `row` is picked for `word` (a tap, or Return on the Mac), and where the caret goes. The row of a
    /// reminder already whole as typed (`BangWord.typed`) leaves the words as they are, codes included, with the one space
    /// after them a pick writes, so they light at once, and the caret after it (brief 180, round 2); any other row's words
    /// take the word's place (`applying`).
    public static func picking(_ row: ReminderSuggestion, for word: BangWord, in text: String) -> (text: String, cursor: Int) {
        guard let typed = word.typed, row.reminder == typed else { return applying(row.phrase, to: text, replacing: word.range) }
        let ns = text as NSString
        return applying(ns.substring(with: word.range), to: text, replacing: word.range)
    }

    /// The "!" word the caret is in, which the list answers.
    public struct BangWord: Equatable, Sendable {
        /// What a pick replaces (UTF-16 offsets, as the text views count): the whole word, "!" included, or the whole
        /// reminder phrase it starts ("!10 minutes before", "!Tomorrow 9:00 AM").
        public var range: NSRange
        /// What is typed after the "!", up to the caret: what narrows the list.
        public var query: String
        /// The reminder the word's phrase ("!1 hour before", "!30m", "!In 15 minutes") already reads as, whole as typed,
        /// with the caret moved back into it or right after its "!" (not at the very end of the text, where a word is
        /// still being typed): the list offers only its own row, and that pick keeps the words (brief 180). Nil otherwise.
        public var typed: ReminderPhrase?

        public init(range: NSRange, query: String, typed: ReminderPhrase? = nil) {
            self.range = range
            self.query = query
            self.typed = typed
        }
    }

    /// The word around `cursor` (a UTF-16 offset in `text`), when it starts with one "!" (not "!!", a priority) and the
    /// caret is past that "!"; nil otherwise, and after a space (a space ends the word: the list closes). Where the word
    /// starts a reminder phrase of several words, already lit with the caret back inside it ("!1|0 minutes before"), the
    /// range is the whole phrase: a pick replaces all of it (the review of brief 175). With nothing typed after the "!"
    /// the range is the "!" alone, so a pick keeps the words after the caret.
    public static func bangWord(in text: String, cursor: Int) -> BangWord? {
        let ns = text as NSString
        guard cursor > 0, cursor <= ns.length else { return nil }
        func isSpace(_ index: Int) -> Bool {
            guard let scalar = Unicode.Scalar(ns.character(at: index)) else { return false }
            return CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        var start = cursor
        while start > 0, !isSpace(start - 1) { start -= 1 }
        var end = cursor
        while end < ns.length, !isSpace(end) { end += 1 }
        guard start < cursor, ns.character(at: start) == 0x21 /* ! */ else { return nil }
        if start + 1 < ns.length, ns.character(at: start + 1) == 0x21 { return nil }
        let query = ns.substring(with: NSRange(location: start + 1, length: cursor - start - 1))
        let phrase = NSRange(location: start, length: phraseEnd(in: ns, from: start, wordEnd: end) - start)
        // The caret moved back into a reminder that reads whole as typed, or to just after its "!": that reminder (brief
        // 180). At the very end of the text the word is still being typed, and the list narrows by it as before. Right
        // after the "!", only words that can be nothing but a reminder: words that are also the task's own date or time
        // ("!|tomorrow 5pm", "!|5pm", "!|in 2 hours", so also "!|In 15 minutes") are a "!" typed in front of them (round
        // 36's rule, the supervisor's ruling on brief 180's review).
        if cursor < ns.length, let typed = ReminderPhrase(token: ns.substring(with: phrase)),
           !query.isEmpty || Self.isOnlyAReminder(typed, words: ns.substring(with: phrase)) {
            return BangWord(range: phrase, query: query, typed: typed)
        }
        // Nothing typed after the "!": it was typed in front of a word ("Call !|mom", "Call mom !|friday 5pm"), and a
        // pick takes its place alone (the second review of brief 175).
        guard !query.isEmpty else { return BangWord(range: NSRange(location: start, length: 1), query: query) }
        return BangWord(range: phrase, query: query)
    }

    /// A reminder phrase that the parser could read as nothing else: one before the task's time ("!1 hour before", "!At
    /// time of task", "!1hb") or a one-word code ("!30m"). A clock or "In 15 minutes" is also the task's own time.
    static func isOnlyAReminder(_ phrase: ReminderPhrase, words: String) -> Bool {
        phrase.isBeforeDue || (!words.contains { $0.isWhitespace } && ReminderPhrase(code: words) != nil)
    }

    /// The end of the reminder phrase that starts at `start` (the "!" word, which ends at `wordEnd`): the last of the
    /// words the parser reads as one reminder, or the word itself.
    static func phraseEnd(in ns: NSString, from start: Int, wordEnd: Int) -> Int {
        var words: [String] = []
        var starts: [Int] = []
        var ends: [Int] = []
        let spaces = CharacterSet.whitespacesAndNewlines
        func isSpace(_ i: Int) -> Bool { Unicode.Scalar(ns.character(at: i)).map(spaces.contains) ?? false }
        // The whole text, as the field reads it: a time said in words is read as its digits and covers the words as said
        // ("!at four thirty"), and only where the text around it lets it be one ("Call mom !Four pm" has a name, not a
        // time, in the middle of a sentence; brief 185, round 2).
        var index = 0
        while index < ns.length, isSpace(index) { index += 1 }
        while index < ns.length {
            var stop = index
            while stop < ns.length, !isSpace(stop) { stop += 1 }
            words.append(ns.substring(with: NSRange(location: index, length: stop - index)))
            starts.append(index)
            ends.append(stop)
            index = stop
            while index < ns.length, isSpace(index) { index += 1 }
        }
        let read = QuickAddParser.readingSpokenTimes(words)
        guard let bang = starts.firstIndex(of: start), let r = read.firstSaid.firstIndex(of: bang),
              let (_, n) = ReminderPhrase.match(read.words, at: r), n > 1, r + n <= read.lastSaid.count else { return wordEnd }
        return ends[read.lastSaid[r + n - 1]]
    }

    /// `text` with `range` (a `BangWord`'s) replaced by `phrase` and one space after it, and where the caret goes: after
    /// that space. A space already there is the one.
    public static func applying(_ phrase: String, to text: String, replacing range: NSRange) -> (text: String, cursor: Int) {
        let ns = text as NSString
        guard range.location >= 0, NSMaxRange(range) <= ns.length else { return (text, ns.length) }
        let end = NSMaxRange(range)
        let spaced = end < ns.length && Unicode.Scalar(ns.character(at: end)).map { CharacterSet.whitespaces.contains($0) } == true
        let replacement = spaced ? phrase : phrase + " "
        let new = ns.replacingCharacters(in: range, with: replacement)
        return (new, range.location + (phrase as NSString).length + 1)
    }

    /// "!10mb" read aloud: "exclamation 10 m b"; "!4:30pm": "exclamation 4:30 p m".
    static func spoken(_ code: String) -> String {
        var parts = ["exclamation"]
        var digits = ""
        for character in code.drop(while: { $0 == "!" }) {
            if character.isNumber || character == ":" {
                digits.append(character)
            } else {
                if !digits.isEmpty { parts.append(digits); digits = "" }
                parts.append(String(character))
            }
        }
        if !digits.isEmpty { parts.append(digits) }
        return parts.joined(separator: " ")
    }
}
