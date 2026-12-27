import Foundation

/// What "Ask HITList" was asked (brief 216), read from plain words.
///
/// Claude Duet reaches HITList on a Mac only by running a shortcut the person chose. It knows the shortcut's name and
/// that it takes text, nothing of a grammar, and the person reads the request on a card before each run. So a request is
/// a few words anyone can read ("today", "find dentist", "add Buy milk tomorrow 5pm", "done 2"), the ways a model or a
/// person words the same thing are taken too, and three rules keep it safe. Only a clear verb changes anything. A change
/// names its task by its very title or by its number in the last list, never by a likeness (`ClaudeAskMeaning`), and words
/// that can be read in more than one way change nothing. And a call is one request: what stands on a second line is never
/// put into a title or a description unless it says that it is one.
///
/// Pure: `ClaudeAsk` (the app) runs it through the connector's own handler, under Settings → Claude's rule.
public enum ClaudeAskRequest: Equatable, Sendable {
    /// Nothing, or "help": what can be asked, and today's list.
    case help
    /// `orWords`: a list asked for with "find", "search" or "show" ("find overdue tasks"). With nothing in it, those
    /// words are looked for as well before anything is said to be missing.
    case list(ClaudeAskList, orWords: String? = nil)
    /// The last list, from where it stopped.
    case more
    case find(String)
    /// Quick-add words, and the description given under them.
    case add(text: String, description: String?)
    /// More than one request at once: on several lines, or "done 1, 2 and 3". Nil when the first is no verb.
    case severalAtOnce(ClaudeAskVerb?)
    case done(ClaudeAskTarget)
    case show(ClaudeAskTarget)
    /// "move A to B" in every way its "to"s split it, the longest title first; one way when quotes say which.
    case move([ClaudeAskChange])
    case rename([ClaudeAskChange])
    /// A verb with nothing to work on ("done", "move Buy milk").
    case incomplete(ClaudeAskVerb)
    /// Deleting, reopening and undoing: never from here.
    case refused
    /// None of these: words to look for.
    case words(String)

    public init(_ text: String?, now: Date = Date(), calendar: Calendar = .current) {
        self = ClaudeAskReader(now: now, calendar: calendar).read(text ?? "")
    }

    /// `text` without the words that are only around what is looked for ("tasks about the dentist?" → "dentist"), and
    /// without the masks Claude may hand back; all of it when nothing else is left.
    public static func lookedFor(in text: String) -> String {
        let plain = ClaudeAskReader.withoutEndMarks(ClaudeAskReader.unquoted(ClaudeAskReader.withoutEndMarks(ClaudeAskMask.withoutMasks(text))))
        let words = plain.split(whereSeparator: \.isWhitespace).map(String.init)
        let kept = words.filter { !ClaudeAskReader.aroundASearch.contains(ClaudeAskReader.plainWord($0)) }
        return (kept.isEmpty ? words : kept).joined(separator: " ")
    }

    /// What it would do, for "one at a time" to say.
    var verb: ClaudeAskVerb? {
        switch self {
        case .find: .find
        case .add: .add
        case .done: .done
        case .show: .show
        case .move: .move
        case .rename: .rename
        case .severalAtOnce(let verb): verb
        case .incomplete(let verb): verb
        case .help, .list, .more, .refused, .words: nil
        }
    }
}

public enum ClaudeAskVerb: String, Sendable, CaseIterable {
    case find, add, done, show, move, rename
}

/// A list asked for by name (the app's screens) or by a filter `list_tasks` takes.
public enum ClaudeAskList: Equatable, Sendable {
    case today, overdue, inbox, upcoming
    case filter(String)
}

/// The task a request means: by its title, or by its number in the last list.
public struct ClaudeAskTarget: Equatable, Sendable {
    /// The title as it was said, without the quotes around it.
    public let title: String
    /// "2", "#2", "number 2", "task 2"; nil when no list is that long, and in quotes, which say that it is a title.
    public let number: Int?
    /// Nothing but the number: "task 2" may be a title.
    public let isOnlyANumber: Bool

    public init(_ text: String) {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let quoted = Self.titleInQuotes(whole) {
            title = quoted
            number = nil
            isOnlyANumber = false
            return
        }
        title = whole
        let match = whole.lowercased().wholeMatch(of: #/(?<words>(?:the\s+)?(?:task|item|number|no\.?|nr\.?)\s*)?#?\s*(?<number>\d{1,3})[.)]?/#)
        let said = match.flatMap { Int($0.number) }.flatMap { (1...ClaudeTools.maxLimit).contains($0) ? $0 : nil }
        number = said
        isOnlyANumber = said != nil && match?.words == nil
    }

    /// The title where all of it, or all but the word "task" before or after it, stands in quotes: “Buy milk”, the task
    /// "Buy milk".
    private static func titleInQuotes(_ text: String) -> String? {
        let bare = ClaudeAskReader.withoutEndMarks(text)
        let inner = ClaudeAskReader.unquoted(bare)
        if inner != bare { return inner }
        guard let match = bare.wholeMatch(of: #/(?i)(?:(?:(?:the|my)\s+)?(?:task|item|to-?do)(?:\s+(?:called|named|titled))?\s*[:,]?\s*)?(["“„‘'«].+["”“’'»])(?:\s+(?:task|item))?/#) else { return nil }
        let quoted = String(match.1), title = ClaudeAskReader.unquoted(quoted)
        return title == quoted ? nil : title
    }
}

/// One reading of "move A to B" or "rename A to B".
public struct ClaudeAskChange: Equatable, Sendable {
    public let target: ClaudeAskTarget
    public let value: String

    public init(target: ClaudeAskTarget, value: String) {
        self.target = target
        self.value = value
    }
}

// MARK: - Reading the words

struct ClaudeAskReader {
    let now: Date
    let calendar: Calendar

    func read(_ raw: String) -> ClaudeAskRequest {
        let said = Self.addressed(Self.cleaned(raw)), inner = Self.unquoted(said)
        let isQuoted = inner != said, text = isQuoted ? Self.addressed(inner) : inner
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return .help }
        return lines.count == 1 ? readLine(first, isQuoted: isQuoted) : readLines(lines)
    }

    /// One request to a call. Under "add <title>" may stand its description, when it says that it is one: a line that
    /// begins "note:" or "description:", or all the lines under one that says only that.
    private func readLines(_ lines: [String]) -> ClaudeAskRequest {
        let first = readLine(lines[0], isQuoted: false)
        guard case .add(let text, _) = first, let mark = lines[1].prefixMatch(of: #/(?i)(?:notes?|description)\s*:\s*/#) else {
            return .severalAtOnce(first.verb)
        }
        let beside = String(lines[1][mark.range.upperBound...]), under = lines.dropFirst(2)
        guard beside.isEmpty || under.isEmpty else { return .severalAtOnce(.add) }
        let description = beside.isEmpty ? under.joined(separator: "\n") : beside
        return .add(text: text, description: description.isEmpty ? nil : description)
    }

    private func readLine(_ text: String, isQuoted: Bool) -> ClaudeAskRequest {
        let line = Self.oneLine(text), bare = Self.bare(line)
        if Self.asksForHelp.contains(bare) { return .help }
        if Self.asksForMore.contains(bare) { return .more }
        // "2", "#2": looking at the task of that number does no harm.
        if !isQuoted, ClaudeAskTarget(line).isOnlyANumber { return .show(ClaudeAskTarget(line)) }
        if let list = plainList(line) { return .list(list) }
        if let verb = verb(line) { return verb }
        if let asked = listInWords(line) { return asked }
        // "Is Buy milk done?": open or done, it is found.
        if let asked = line.wholeMatch(of: #/(?i)(?:is|are|was|were)\s+(.+?)\s+(?:done|finished|completed?|due|open)(?:\s+(?:yet|already|now))?\s*\?*/#) {
            return .find(ClaudeAskRequest.lookedFor(in: String(asked.1)))
        }
        // A sentence about a title in quotes ("is “Buy milk” done?").
        if let title = line.firstMatch(of: #/["“]([^"“”]+)["”]/#), !line.contains(where: { "#@&|<>=".contains($0) }) {
            return .find(ClaudeAskRequest.lookedFor(in: String(title.1)))
        }
        // Marks of the filter language that don't parse: a filter with a mistake in it, which the reply says.
        if case .text(_, .some) = SearchIntent(line, calendar: calendar, now: now) { return .list(.filter(line)) }
        // Words in quotes are the filter language's search.
        return isQuoted ? .find(ClaudeAskRequest.lookedFor(in: line)) : .words(line)
    }

    // MARK: Lists

    /// A list's own word, or a filter as it stands, a question mark after it or not.
    private func plainList(_ line: String) -> ClaudeAskList? {
        if let named = Self.named[Self.bare(line)] { return named }
        return [Self.withoutEndMarks(line), line].lazy.compactMap { SearchIntent($0, calendar: calendar, now: now).query }.first
            .map { .filter($0) }
    }

    /// What `text` is as a list, by its own word, as a filter or in a sentence; nil in quotes, which are words to look for.
    private func listed(_ text: String) -> ClaudeAskRequest? {
        guard ClaudeAskTarget(text).title == text else { return nil }
        return plainList(text).map { .list($0) } ?? listInWords(text)
    }

    /// A list asked for in a sentence: "what's due this week?", "show my p1 tasks". The words around it go; what is left
    /// must be a list's word or read as a filter, so a sentence about anything else is not a list.
    private func listInWords(_ line: String) -> ClaudeAskRequest? {
        // Nobody asks for a list in more words than this, and each is tried with the ones after it.
        guard line.split(whereSeparator: \.isWhitespace).count <= 40 else { return nil }
        var said = line
        for (words, term) in Self.termsInWords { said = said.replacing(words, with: term) }
        let words = spans(in: said.split(whereSeparator: \.isWhitespace).map { Self.withoutEndMarks(String($0)) })
        let plain = words.map(Self.plainWord)
        if zip(plain, plain.dropFirst()).contains(where: { $0 == "coming" && $1 == "up" }) { return .list(.upcoming) }
        var kept: [String] = []
        for (word, plain) in zip(words, plain) where !Self.aroundAList.contains(plain) {
            // "today's tasks", "this week's"
            let day = plain.hasSuffix("'s") ? String(plain.dropLast(2)) : nil
            kept.append(day.flatMap { SearchIntent.keywords.contains($0) ? $0 : nil } ?? word)
        }
        guard !kept.isEmpty else {
            let said = Set(plain)
            if !said.isDisjoint(with: ["all", "every", "everything"]) || (said.contains("open") && !said.isDisjoint(with: Self.tasks)) {
                return .list(.filter("all"))
            }
            return said.isDisjoint(with: Self.tasks) ? nil : .help
        }
        guard kept != words else { return nil }
        let rest = kept.joined(separator: " ")
        return (plainList(rest) ?? terms(kept).map { .filter($0) }).map { .list($0) }
    }

    /// "from friday to sunday", "monday through friday", "between today and jan 3" as the language's "friday..sunday".
    private func spans(in words: [String]) -> [String] {
        let plain = words.map(Self.plainWord)
        for middle in plain.indices where ["to", "through", "thru", "until", "till", "and"].contains(plain[middle]) {
            for start in max(0, middle - 3)..<middle {
                let lead = start > 0 && ["from", "between"].contains(plain[start - 1]) ? start - 1 : start
                guard plain[middle] != "and" || (lead < start && plain[lead] == "between") else { continue }
                for end in (middle + 1..<min(middle + 4, words.count)).reversed() {
                    let first = words[start..<middle].joined(separator: " "), last = words[middle + 1...end].joined(separator: " ")
                    guard isADay(first), isADay(last), parses(first + ".." + last) else { continue }
                    return Array(words[..<lead]) + [first + ".." + last] + Array(words[(end + 1)...])
                }
            }
        }
        return words
    }

    /// A day by its whole name or by its date, never by a short form that is more often a name ("tom").
    private func isADay(_ text: String) -> Bool {
        (SearchIntent(text, calendar: calendar, now: now).query != nil || text.contains(where: \.isNumber)) && parses("due: " + text)
    }

    private func parses(_ filter: String) -> Bool { (try? FilterQuery(filter, calendar: calendar, now: now)) != nil }

    /// Words that are terms of the filter language one after the other, as a filter: "p1 this week" is "p1 & this week",
    /// "today and tomorrow" "today | tomorrow", "before friday" "due before: friday", "not #Work" "!#Work". Nil when a word is
    /// none.
    private func terms(_ words: [String]) -> String? {
        var filter = "", index = 0, joint = "", isNot = false
        while index < words.count {
            let word = Self.plainWord(words[index])
            if ["and", "or"].contains(word), !filter.isEmpty, joint != " | ", !isNot {
                joint = " | "
                index += 1
                continue
            }
            if ["not", "except", "without", "excluding", "but", "aren't", "isn't"].contains(word), !isNot {
                isNot = true
                index += 1
                continue
            }
            let field = ["before": "due before: ", "after": "due after: "][word] ?? ""
            if !field.isEmpty { index += 1 }
            // The longest run that reads as one: "next 7 days"; none is longer than eight words. A word alone must be the
            // language's own, since the short ones ("tom") are more often a name.
            guard index < words.count, let end = (index + 1...min(index + 8, words.count)).reversed().first(where: { end in
                let term = words[index..<end].joined(separator: " ")
                return end - index > 1 || term.contains("..") ? parses(term) : SearchIntent(term, calendar: calendar, now: now).query != nil
            }) else { return nil }
            let term = field + words[index..<end].joined(separator: " ")
            guard field.isEmpty || parses(term) else { return nil }
            // "all tasks except p1" and "p1 but not #Work": what is left out is left out of all of it.
            filter += (filter.isEmpty ? "" : joint.isEmpty || isNot ? " & " : joint) + (isNot ? "!(" + term + ")" : term)
            (joint, isNot, index) = ("", false, end)
        }
        return joint.isEmpty && !isNot && parses(filter) ? filter : nil
    }

    // MARK: Verbs

    /// What the line asks for by its first words, nil when they are no verb.
    private func verb(_ line: String) -> ClaudeAskRequest? {
        if let rest = Self.after(["add"], in: line) { return add(rest) }
        if let lead = line.prefixMatch(of: #/(?i)(?:create|new|make)\s+(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do)(?:\s+(?:called|named|titled|to|for)\b|\s*[:,–—])\s*/#) {
            return add(String(line[lead.range.upperBound...]))
        }
        if let rest = Self.after(["remind me"], in: line) { return reminder(line, rest) }

        if Self.isMarkedNotDone(line) { return .refused }
        if let rest = Self.after(["done with", "done", "complete", "finish", "check off", "tick off", "cross off"], in: line) ?? Self.markedDone(line) {
            if Self.areSeveral(rest) { return .severalAtOnce(.done) }
            // "Done with Buy milk?" asks whether it is.
            if line.hasSuffix("?"), !rest.isEmpty, Self.after(["done"], in: line) != nil {
                let target = ClaudeAskTarget(Self.withoutEndMarks(rest))
                return target.isOnlyANumber ? .show(target) : .find(ClaudeAskRequest.lookedFor(in: rest))
            }
            return rest.isEmpty ? .incomplete(.done) : .done(ClaudeAskTarget(rest))
        }
        if let rest = Self.after(["find", "search for", "search", "look for", "look up"], in: line) {
            let words = ClaudeAskRequest.lookedFor(in: rest)
            guard !words.isEmpty else { return .incomplete(.find) }
            return listed(rest)?.orWords(words) ?? .find(words)
        }
        if let rest = Self.after(["show me", "show", "open", "details of", "details for", "tell me about"], in: line) {
            guard !rest.isEmpty else { return .incomplete(.show) }
            if Self.areSeveral(rest) { return .severalAtOnce(.show) }
            // The same numbers "done" takes: "#1" is the first of the list, no Group.
            let target = ClaudeAskTarget(rest)
            guard !target.isOnlyANumber, target.title == rest else { return .show(target) }
            // All of the line: in "open tasks" the verb is a word of the list.
            let list = plainList(rest).map { .list($0) } ?? listInWords(line)
            return list?.orWords(ClaudeAskRequest.lookedFor(in: rest)) ?? .show(target)
        }
        if let rest = Self.after(["list"], in: line) {
            guard !rest.isEmpty else { return .help }
            let words = ClaudeAskRequest.lookedFor(in: rest)
            return listed(rest)?.orWords(words) ?? .find(words)
        }
        if let rest = Self.after(["move", "reschedule"], in: line) {
            // No date ends in one of these.
            let changes = Self.changes(String(Self.before(" ?!", atTheEndOf: rest[...])))
            return changes.isEmpty ? .incomplete(.move) : .move(changes)
        }
        if var rest = Self.after(["rename"], in: line) {
            // “… to "Buy oat milk" and mark it done”: the quotes say where the title ends, and more is asked for after it.
            if let more = rest.firstMatch(of: #/(?i)\s+to\s+(?:"[^"]+"|“[^“”]+”|„[^“”„]+[“”]|«[^«»]+»)(.*)$/#)?.1 {
                guard more.wholeMatch(of: #/(?i)(?:[\s.,!?]|\b(?:please|thanks|thank you|thx)\b)*/#) != nil else { return .severalAtOnce(.rename) }
                rest = String(rest[..<more.startIndex])
            }
            let changes = Self.changes(rest)
            return changes.isEmpty ? .incomplete(.rename) : .rename(changes)
        }
        if Self.after(["delete", "remove", "trash", "erase", "undo", "reopen", "uncomplete", "unmark", "restore"], in: line) != nil {
            return .refused
        }
        return nil
    }

    /// "Remind me to call mom at 5" is a task, and quick add reads the whole of it. "Remind me what's due today" is a
    /// question, and a question is never added: it is a list, or words to look for.
    private func reminder(_ line: String, _ rest: String) -> ClaudeAskRequest {
        // "Remind me tomorrow": of what?
        guard !["", "to", "remind me", "remind me to"].contains(quickAdd(line).title.lowercased()) else { return .incomplete(.add) }
        let about = rest.replacing(#/^(?i)(?:of|about)\s+/#, with: "")
        let words = about.split(separator: " ").prefix(2).map { Self.plainWord(String($0)) }, first = words.first ?? ""
        // "Do I need milk" is asked, "do the laundry" is to be done.
        let isAsked = Self.questionVerbs.contains(first)
            || (["do", "have", "can"].contains(first) && words.count == 2 && ["i", "we", "you", "they", "he", "she", "it"].contains(words[1]))
        let isAQuestion = Self.questionWords.contains(first) || isAsked || (rest.hasSuffix("?") && first != "to")
        if isAQuestion { return listed(about) ?? .words(about) }
        // "Remind me of my tasks for today".
        if about != rest, about.lowercased().split(whereSeparator: { !($0.isLetter || $0 == "-") }).contains(where: { Self.tasks.contains(String($0)) }),
           let list = listed(about) { return list }
        return add(line, isWhole: true)
    }

    /// "1, 2 and 3", “"Buy milk" and "Buy eggs"”.
    private static func areSeveral(_ text: String) -> Bool {
        text.wholeMatch(of: #/(?i)#?\d{1,3}(?:\s*(?:,\s*and|,|&|\+|and)\s*#?\d{1,3})+\.?/#) != nil
            || text.wholeMatch(of: #/(?i)["“„«][^"“”„«»]+["”“»](?:\s*(?:,\s*and|,|&|\+|and)\s*["“„«][^"“”„«»]+["”“»])+\.?/#) != nil
    }

    /// Whether a second request stands on the line of an "add", where its words would be the first one's title: "Buy milk; add
    /// Buy eggs", "Buy milk and mark Call Sam as done", "Buy milk, then move Call Sam to friday". What may be one thing to do
    /// is one title ("Boil the pasta, then add salt", "Call Sam and move the meeting to friday"), and so is all that stands
    /// in quotes.
    private func asksForMore(_ said: String) -> Bool {
        // In single ones too, as HITList's own answers write a title; never from one apostrophe to the next.
        let text = said.replacing(#/"[^"]*"|“[^“”]*”|„[^“”„]*[“”]|«[^«»]*»/#, with: "X")
            .replacing(#/(^|[\s(,;:])(?:‘[^‘]*’|'[^']*')(?=$|[\s,.;:!?)])/#) { $0.1 + "X" }
        return text.matches(of: #/(?i)(?:(\s*[;.?!])\s+|,\s+|\s+)((?:(?:and|then|also|plus)\s+)*)(?=(?:add|mark|move|reschedule|rename)\s)/#).contains { place in
            let rest = String(text[place.range.upperBound...]), joints = place.2.lowercased()
            if rest.firstMatch(of: #/^(?i)mark\s+(?:as\s+done\b|.+?\s+(?:as\s+)?(?:done|completed?|finished)\b)/#) != nil { return place.1 != nil || !joints.isEmpty }
            let isAnother = place.1 != nil || ["then", "also", "plus"].contains(where: joints.contains)
            if let added = rest.firstMatch(of: #/^(?i:add)\s+(\S)/#)?.1 { return added.first!.isUppercase ? place.1 != nil || !joints.isEmpty : place.1?.hasSuffix(";") == true }
            guard isAnother, let new = rest.firstMatch(of: #/^(?i)(move|reschedule|rename)\s+.+?\s+to\s+(.+)$/#) else { return false }
            return new.1.lowercased() == "rename" ? new.2.first!.isUppercase : quickAdd("x " + new.2).title == "x"
        }
    }

    /// `isWhole`: quick add reads the words before the title itself ("Remind me to …").
    private func add(_ said: String, isWhole: Bool = false) -> ClaudeAskRequest {
        if asksForMore(said) { return .severalAtOnce(.add) }
        var text = said
        if !isWhole {
            // "a task to HITList: …", "to my list: …"; "a task: …", "a new task called …", "task “…”".
            for lead in [#/(?i)(?:(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do|item)\s+)?(?:to|on|in)\s+(?:(?:my|the)\s+)?(?:hitlist|inbox|tasks|(?:to-?do\s+)?list)\s*[:,–—]\s*/#,
                         #/(?i)(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do)(?:\s+(?:called|named|titled|to|for)\b|\s*[:,–—]|(?=\s+["“‘']))\s*/#] {
                if let match = text.prefixMatch(of: lead) { text = String(text[match.range.upperBound...]) }
            }
            if text.wholeMatch(of: #/(?i)(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do)/#) != nil { text = "" }
            // "task Buy milk": the capital says where the title begins. "Task force agenda" is one.
            if let lead = text.prefixMatch(of: #/(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do)\s+(?=\p{Lu})/#) { text = String(text[lead.range.upperBound...]) }
            if Self.areSeveral(text) { return .severalAtOnce(.add) }
            text = Self.unquoted(text)
        }
        // "please" at the end is said to HITList, but where the title says it.
        if let please = text.firstMatch(of: #/(?i)(\S+?),?\s+please[.!]?$/#), !["say", "saying", "said", "says"].contains(please.1.lowercased()) {
            text = String(text[..<please.1.endIndex])
        }
        text = asQuickAddIsTyped(text)
        return text.isEmpty ? .incomplete(.add) : .add(text: text, description: nil)
    }

    /// `text` as a person types it on the card: a title in any quotes in straight ones, which quick add takes as it stands
    /// and without them; and no words that only say where the task goes or that a date follows, which would be left in
    /// the title ("Buy milk to #Home" → "Buy milk #Home").
    private func asQuickAddIsTyped(_ text: String) -> String {
        guard let quoted = text.prefixMatch(of: #/(?:"([^"]+)"|[“„]([^“”„"]+)[”“]|«([^«»"]+)»|‘([^‘"]+?)’|'([^'"]+)')(?=$|[\s,.;:])/#),
              let title = [quoted.1, quoted.2, quoted.3, quoted.4, quoted.5].compactMap({ $0 }).first else {
            return withoutWordsAround(text)
        }
        // The words after it are read with something before them, as they stood.
        return "\"" + title.trimmingCharacters(in: .whitespaces) + "\"" + withoutWordsAround("x" + text[quoted.range.upperBound...]).dropFirst()
    }

    private func withoutWordsAround(_ said: String) -> String {
        var text = said
        // "to my list", "to HITList", when nothing but a date, a label and the like comes after it.
        let places = text.matches(of: #/(?i)\s+to\s+(?:(?:my|the)\s+(?:hitlist|inbox|tasks|to-?dos|(?:to-?do\s+|task\s+)?list)|hitlist)(?=$|[\s,.;:!])/#)
        if let place = places.last?.range, let rest = onlySyntax(in: text[place.upperBound...]) { text = text[..<place.lowerBound] + rest }
        // "to #Home", "in the #Home group", "with the label @errand"; "to #1042" is no Group.
        text = text.replacing(#/(?i)\s+(?:to|in|into|under|for|on)\s+(?:(?:my|the)\s+)?(?=#(?!\d+(?:$|[\s,.;:!?)]))\S)/#, with: " ")
        text = text.replacing(#/(?i)\s+(?:with|and|under)\s+(?:(?:the|a)\s+)?(?:label|tag)\s+(?=@\S)/#, with: " ")
        // "Fix the #Home project plan" is about a plan.
        if let name = text.matches(of: #/(?i)#(?:"[^"]+"|[^\s"]+)(\s+(?:group|project|list))(?=$|[\s,.;:])/#).last?.1,
           let rest = onlySyntax(in: text[name.endIndex...]) { text = text[..<name.startIndex] + rest }
        // A mark after a name is the sentence's.
        text = text.replacing(#/((?:^|\s)[#@][^\s"]*[^\s",.;:!?])[,.;:!?]+(?=$|\s)/#) { String($0.1) }
        return withoutWordsBeforeADate(text)
    }

    /// "Buy milk due tomorrow", "Finish the report by friday": the word before a date is not the title's, but where it
    /// belongs to the verb ("Drop by tomorrow").
    private func withoutWordsBeforeADate(_ said: String) -> String {
        var text = said
        let dates = quickAdd(text).tokens.filter { !$0.isSuperseded && [.date, .time, .recurrence].contains($0.kind) }
        // From the last date to the first, so that what comes before one still stands where it did.
        for start in dates.map(\.range.lowerBound).sorted(by: >) where start > said.startIndex {
            let before = said[..<start]
            guard let lead = before.firstMatch(of: #/(?i)(?:^|,?\s+)(due(?:\s+(?:on|by|at|for))?|by|for)\s+$/#) else { continue }
            let word = lead.1.lowercased(), verb = Self.plainWord(before[..<lead.range.lowerBound].split(whereSeparator: \.isWhitespace).last.map(String.init) ?? "")
            // "The report is due tomorrow" says so itself.
            if word.hasPrefix("due"), Self.verbsWithDue.contains(verb) || verb.hasSuffix("'s") { continue }
            if !word.hasPrefix("due") {
                let hasItsOwn = said[start...].prefixMatch(of: #/(?i)(?:at|on|in|from|starting)\b/#) != nil
                guard !hasItsOwn, !Self.verbsWithBy.contains(verb) else { continue }
                // "Search for monday lunch spots": what follows is what is looked for.
                guard word == "by" || lead.range.lowerBound == said.startIndex || quickAdd("x " + said[start...]).title == "x" else { continue }
            }
            let place = text.index(text.startIndex, offsetBy: said.distance(from: said.startIndex, to: start))
            let title = String(said[..<lead.range.lowerBound]), rest = String(text[place...])
            text = title.isEmpty ? rest : title + " " + rest
        }
        return text
    }

    private func quickAdd(_ text: String) -> QuickAddResult { QuickAddParser(now: now, calendar: calendar).parse(text) }

    /// `text` after a title when quick add takes all of it for a date, a label and the like ("by friday" too), a space
    /// before it; nil when words of the title are among it.
    private func onlySyntax(in text: Substring) -> String? {
        let rest = text.drop { " ,.;:!".contains($0) }
        guard !rest.isEmpty else { return "" }
        let typed = withoutWordsBeforeADate("x " + rest)
        return quickAdd(typed).title == "x" ? String(typed.dropFirst()) : nil
    }

    /// "mark X as not done": reopening, which is refused.
    private static func isMarkedNotDone(_ line: String) -> Bool {
        after(["mark", "unmark"], in: line).map(withoutEndMarks)?.firstMatch(of: #/(?i)\b(?:not|un)[\s\-]?(?:done|complete|completed|finished)$/#) != nil
    }

    /// "mark X as done", "mark X done", "mark as done X"; nil for any other "mark".
    private static func markedDone(_ line: String) -> String? {
        guard let rest = after(["mark"], in: line).map(withoutEndMarks) else { return nil }
        if let lead = rest.prefixMatch(of: #/(?i)(?:as\s+)?(?:done|complete|completed|finished)(?:\s+|$)/#) {
            return String(rest[lead.range.upperBound...])
        }
        guard let tail = rest.firstMatch(of: #/(?i)\s+(?:as\s+)?(?:done|complete|completed|finished)$/#) else { return nil }
        return String(rest[..<tail.range.lowerBound])
    }

    /// Every way "A to B" splits, the longest title first; only the one the quotes around either of them say.
    static func changes(_ text: String) -> [ClaudeAskChange] {
        readings(of: text).filter { change in change.value.contains { !$0.isWhitespace && !"\"“”„«»'‘’`".contains($0) } }
    }

    private static func readings(of text: String) -> [ClaudeAskChange] {
        let said = text.replacing(#/(["”»’'])[.!]$/#) { String($0.1) }
        if let quoted = said.wholeMatch(of: #/(?i)(["“„«‘'].+?["”“»’'])\s+to\s+(.+)/#), unquoted(String(quoted.1)) != quoted.1 {
            return [ClaudeAskChange(target: ClaudeAskTarget(String(quoted.1)), value: unquoted(String(quoted.2)))]
        }
        if let quoted = said.wholeMatch(of: #/(?i)([^"“”„«»]+)\s+to\s+(["“„«].+["”“»])/#), unquoted(String(quoted.2)) != quoted.2 {
            return [ClaudeAskChange(target: ClaudeAskTarget(String(quoted.1)), value: unquoted(String(quoted.2)))]
        }
        var changes: [ClaudeAskChange] = []
        for to in text.matches(of: #/(?i)\s+to\s+/#).suffix(8).reversed() {
            let title = text[..<to.range.lowerBound], value = unquoted(String(text[to.range.upperBound...]))
            guard !title.isEmpty, !value.isEmpty else { continue }
            changes.append(ClaudeAskChange(target: ClaudeAskTarget(String(title)), value: value))
        }
        return changes
    }

    // MARK: The words themselves

    /// How a person says some of the filter language's terms.
    private static var termsInWords: [(Regex<Substring>, String)] { [
        (#/(?i)\b(?:without|with\s+no|with\s+out|no)\s+(?:a\s+|any\s+)?(?:due\s+)?dates?\b|\bundated\b/#, "no date"),
        (#/(?i)\bwith\s+(?:a\s+)?(?:due\s+)?date\b/#, "has date"),
        (#/(?i)\b(?:without|with\s+no|no)\s+(?:a\s+|any\s+)?labels?\b/#, "no labels"),
        (#/(?i)\b(?:repeating|recurrent)\b/#, "recurring"),
        (#/(?i)\b(?:finished|done)(?=\s+(?:tasks?|to-?dos?|items?)\b)/#, "completed"),
    ] }

    static let named: [String: ClaudeAskList] = [
        "today": .today, "overdue": .overdue, "inbox": .inbox, "upcoming": .upcoming, "all": .filter("all"),
        "everything": .filter("all"),
    ]
    static let asksForHelp: Set<String> = [
        "", "help", "what can i ask", "what can you do", "what can i do", "commands", "options", "examples", "instructions",
    ]
    static let asksForMore: Set<String> = [
        "more", "show more", "list more", "the rest", "rest", "show the rest", "next page", "next", "continue", "go on",
    ]
    static let tasks: Set<String> = ["task", "tasks", "to-do", "to-dos", "todo", "todos", "list", "hitlist", "agenda"]
    /// Said around a list, never part of a filter ("no", "has", "before" are).
    static let aroundAList: Set<String> = tasks.union([
        "what's", "whats", "what", "which", "how", "many", "much", "is", "are", "do", "does", "i", "i've", "have", "got", "get",
        "give", "tell", "show", "see", "read", "me", "my", "the", "a", "an", "any", "anything", "there", "on", "in", "at", "for",
        "of", "from", "with", "to", "all", "every", "everything", "open", "lists", "item", "items", "thing", "things", "due",
        "please", "left", "still", "now", "need",
    ])
    /// Said around what is looked for.
    static let aroundASearch: Set<String> = questionWords.union([
        "the", "a", "an", "my", "any", "all", "task", "tasks", "to-do", "todo", "item", "items", "about", "with", "for", "called",
        "named", "titled", "containing", "contains", "mentioning", "mentions", "matching", "including", "that", "which", "word",
        "words", "says", "saying", "is", "are", "was", "were", "do", "does", "did", "i", "have", "has", "there", "anything",
        "everything", "something",
    ])
    /// "Drop by", "stop by": the "by" is theirs.
    static let verbsWithBy: Set<String> = ["drop", "stop", "come", "swing", "pass", "stand", "get", "run", "pop", "fly", "go", "call", "walk", "drive", "abide"]
    /// "Is due", "falls due": the title's own words.
    static let verbsWithDue: Set<String> = ["is", "are", "was", "were", "be", "been", "being", "isn't", "aren't", "not", "comes", "come", "falls", "fall", "still", "now", "what", "when", "all", "one"]
    /// "Remind me, did I call Sam": what a question opens with that has no such word.
    static let questionVerbs: Set<String> = ["did", "does", "is", "are", "was", "were", "has", "am", "should", "could"]
    /// What a question opens with.
    static let questionWords: Set<String> = [
        "what", "what's", "whats", "which", "when", "when's", "where", "where's", "who", "who's", "whose", "why", "how", "how's",
        "if", "whether",
    ]

    /// Spaces that are spaces, no character that draws nothing, no space at the ends.
    static func cleaned(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control where scalar == "\n" || scalar == "\r": out.append("\n")
            case .control where scalar == "\t": out.append(" ")
            case .lineSeparator, .paragraphSeparator: out.append("\n")
            case .spaceSeparator: out.append(" ")
            case .control: continue
            case .format where scalar != "\u{200D}": continue // the joiner inside an emoji stays
            default: out.append(scalar)
            }
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Without "HITList:", "Ask HITList to", "please" and the like in front. A polite question is the request it holds: "Can
    /// you add Buy milk tomorrow?" is "add Buy milk tomorrow", so its question mark goes with its first words, here and once
    /// for every verb. The mark of anything else is its own ("add What's for dinner?"). "Can I move it to friday?" asks
    /// whether one may, and is no request to: only to see something.
    static func addressed(_ text: String) -> String {
        guard let lead = text.prefixMatch(of: #/(?i)(?:(?:please|hey|hi|hello|okay|ok|(?:can|could|would|will) you|(?:can|could|may) (?:i|we)(?=\s+(?:see|have)\b)|ask hitlist(?: to)?|hitlist)(?:[\s,:!.]+|$))+/#)
        else { return text }
        let rest = String(text[lead.range.upperBound...])
        guard text[lead.range].firstMatch(of: #/(?i)\b(?:can|could|would|will|may) (?:you|i|we)\b/#) != nil else { return rest }
        // At the end of its first line, and of all of it.
        var lines = rest.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for index in Set([0, lines.count - 1]) { lines[index] = withoutAsking(lines[index]) }
        return lines.joined(separator: "\n")
    }

    /// `text` without the marks at its end, however many (a pattern would take its time over a line of them).
    private static func before(_ marks: String, atTheEndOf text: Substring) -> Substring {
        text.lastIndex { !marks.contains($0) }.map { text[...$0] } ?? text.prefix(0)
    }

    /// `line` without a question's mark at its end, and what is said around the mark to be polite: "…, please? Thanks!".
    private static func withoutAsking(_ line: String) -> String {
        func parted(_ text: Substring) -> (words: Substring, isAsked: Bool) {
            let words = before(" ?!.", atTheEndOf: text)
            return (words, text[words.endIndex...].contains("?"))
        }
        var asked = parted(line[...])
        if !asked.isAsked, let thanks = asked.words.firstMatch(of: #/(?i)\b(?:thanks|thank you|thx|please)(?: (?:so much|very much|a lot|again|claude|hitlist))?$/#) {
            asked = parted(asked.words[..<thanks.range.lowerBound])
        }
        guard asked.isAsked else { return line }
        let please = ", please"
        return String(asked.words.lowercased().hasSuffix(please) ? asked.words.dropLast(please.count) : asked.words)
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Without the quotes around all of it.
    static func unquoted(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 2, let first = trimmed.first, let last = trimmed.last else { return trimmed }
        let pairs: [Character: Set<Character>] = ["\"": ["\""], "“": ["”", "“"], "„": ["“", "”"], "‘": ["’", "‘"], "'": ["'"], "«": ["»"], "`": ["`"]]
        let inner = trimmed.dropFirst().dropLast()
        guard let closing = pairs[first], closing.contains(last), !inner.contains(first) else { return trimmed }
        return inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func withoutEndMarks(_ text: String) -> String {
        var text = text[...]
        while let last = text.last, "?!.,".contains(last) || last.isWhitespace { text = text.dropLast() }
        return String(text)
    }

    /// Lower case, no mark and no "please" at the end.
    static func bare(_ line: String) -> String {
        var text = withoutEndMarks(line).lowercased()
        if text.hasSuffix(" please") { text = withoutEndMarks(String(text.dropLast(7))) }
        return text
    }

    static func plainWord(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "’", with: "'") }

    /// What follows the first of `leads` that opens `text` as whole words, without the ":" or "," after it; nil when none
    /// does.
    static func after(_ leads: [String], in text: String) -> String? {
        let lower = text.lowercased()
        // Lower case can change a text's length ("İ"): then nothing opens it.
        guard lower.count == text.count else { return nil }
        for lead in leads where lower.hasPrefix(lead) {
            var rest = text.dropFirst(lead.count)
            guard let next = rest.first else { return "" }
            guard next.isWhitespace || next == ":" || next == "," else { continue }
            rest = rest.drop { $0.isWhitespace }
            if let mark = rest.first, mark == ":" || mark == "," { rest = rest.dropFirst() }
            return rest.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
}

private extension ClaudeAskRequest {
    /// A list with the words it was asked for in, which are looked for when nothing is in it.
    func orWords(_ words: String) -> ClaudeAskRequest {
        guard case .list(let list, _) = self else { return self }
        return .list(list, orWords: words)
    }
}
