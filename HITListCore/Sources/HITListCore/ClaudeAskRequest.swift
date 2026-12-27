import Foundation

/// What "Ask HITList" was asked (brief 216), read from plain words.
///
/// Claude Duet reaches HITList on a Mac only by running a shortcut the person chose. It knows the shortcut's name and
/// that it takes text, nothing of a grammar, and the person reads the request on a card before each run. So a request is
/// a few words anyone can read ("today", "find dentist", "add Buy milk tomorrow 5pm", "done 2"), the ways a model or a
/// person words the same thing are taken too, and two rules keep it safe: only a clear verb changes anything, and a
/// change names its task by its whole title or by its number in the last list, never by a likeness
/// (`ClaudeAskMatch`). Everything else is a list or a search, which change nothing.
///
/// Pure: `ClaudeAsk` (the app) runs it through the connector's own handler, under Settings → Claude's rule.
public enum ClaudeAskRequest: Equatable, Sendable {
    /// Nothing, or "help": what can be asked, and today's list.
    case help
    case list(ClaudeAskList)
    /// The last list, from where it stopped.
    case more
    case find(String)
    /// Quick-add words, and what stood on the lines under them.
    case add(text: String, description: String?)
    /// "add" with a list of tasks under it, "done 1, 2 and 3": one at a time.
    case severalAtOnce(ClaudeAskVerb)
    case done(ClaudeAskTarget)
    case show(ClaudeAskTarget)
    /// "move A to B" in every way its "to"s split it, the longest title first.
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

    /// `text` without the words that are only around what is looked for ("tasks about the dentist" → "dentist"); all of it
    /// when nothing else is left.
    public static func lookedFor(in text: String) -> String {
        let words = ClaudeAskReader.unquoted(text).split(whereSeparator: \.isWhitespace).map(String.init)
        let kept = words.filter { !ClaudeAskReader.aroundASearch.contains($0.lowercased()) }
        return (kept.isEmpty ? words : kept).joined(separator: " ")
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
    /// The title as asked for, then without the words around it ("the dentist task" → "dentist").
    public let titles: [String]
    /// "2", "#2", "number 2", "task 2"; nil when no list is that long.
    public let number: Int?
    /// Nothing but the number: "task 2" may be a title.
    public let isOnlyANumber: Bool

    public init(_ text: String) {
        let whole = ClaudeAskReader.unquoted(text)
        let lower = whole.lowercased()
        if let match = lower.wholeMatch(of: #/(?<words>(?:the\s+)?(?:task|item|number|no\.?|nr\.?)\s*)?#?\s*(?<number>\d{1,3})[.)]?/#),
           let number = Int(match.number), (1...ClaudeTools.maxLimit).contains(number) {
            self.titles = [whole]
            self.number = number
            self.isOnlyANumber = match.words == nil
            return
        }
        var titles = [whole]
        if let inner = Self.withoutWordsAround(whole), inner != whole { titles.append(inner) }
        self.titles = titles
        self.number = nil
        self.isOnlyANumber = false
    }

    private static func withoutWordsAround(_ text: String) -> String? {
        var rest = text[...]
        if let lead = rest.prefixMatch(of: #/(?i)(?:(?:the|my)\s+)?(?:task|item|to-?do)(?:\s+(?:called|named|titled))?\s*[:,]?\s+/#) {
            rest = rest[lead.range.upperBound...]
        } else if let lead = rest.prefixMatch(of: #/(?i)(?:the|my)\s+/#) {
            rest = rest[lead.range.upperBound...]
        }
        if let tail = rest.firstMatch(of: #/(?i)\s+(?:task|item|to-?do)$/#) { rest = rest[..<tail.range.lowerBound] }
        let inner = ClaudeAskReader.unquoted(String(rest))
        return inner.isEmpty ? nil : inner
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
        let said = Self.addressed(Self.cleaned(raw)), text = Self.unquoted(said)
        guard !text.isEmpty else { return .help }
        let line = Self.oneLine(text)
        let bare = Self.bare(line)
        if Self.asksForHelp.contains(bare) { return .help }
        if Self.asksForMore.contains(bare) { return .more }
        if let list = plainList(line) { return list }
        if let verb = verb(text) { return verb }
        if let list = listInWords(line) { return list }
        // A sentence about a title in quotes ("is “Buy milk” done?").
        if let title = line.firstMatch(of: #/["“]([^"“”]+)["”]/#), !line.contains(where: { "#@&|<>=".contains($0) }) {
            return .find(ClaudeAskRequest.lookedFor(in: String(title.1)))
        }
        // Marks of the filter language that don't parse: a filter with a mistake in it, which the reply says.
        if case .text(_, .some) = SearchIntent(line, calendar: calendar, now: now) { return .list(.filter(line)) }
        // Words in quotes are the filter language's search.
        return text == said ? .words(line) : .find(ClaudeAskRequest.lookedFor(in: line))
    }

    // MARK: Lists

    /// A list's own word, or a filter as it stands.
    private func plainList(_ line: String) -> ClaudeAskRequest? {
        if let named = Self.named[Self.bare(line)] { return .list(named) }
        return SearchIntent(line, calendar: calendar, now: now).query.map { .list(.filter($0)) }
    }

    /// A list asked for in a sentence: "what's due this week?", "show my p1 tasks". The words around it go; what is left
    /// must be a list's word or read as a filter, so a sentence about anything else is not a list.
    private func listInWords(_ line: String) -> ClaudeAskRequest? {
        let words = line.split(whereSeparator: \.isWhitespace).map { Self.withoutEndMarks(String($0)) }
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
        if let list = plainList(rest) { return list }
        return terms(kept).map { .list(.filter($0)) }
    }

    /// Words that are terms of the filter language one after the other, as a filter: "p1 this week" is "p1 & this week",
    /// "today and tomorrow" "today | tomorrow". Nil when a word is none.
    private func terms(_ words: [String]) -> String? {
        var filter = "", index = 0, joint = ""
        while index < words.count {
            if ["and", "or"].contains(words[index].lowercased()), !filter.isEmpty, joint != " | " {
                joint = " | "
                index += 1
                continue
            }
            // The longest run that reads as one: "next 7 days"; none is longer than eight words. A word alone must be the
            // language's own, since the short ones ("tom") are more often a name.
            guard let end = (index + 1...min(index + 8, words.count)).reversed().first(where: { end in
                let term = words[index..<end].joined(separator: " ")
                guard end - index > 1 else { return SearchIntent(term, calendar: calendar, now: now).query != nil }
                return (try? FilterQuery(term, calendar: calendar, now: now)) != nil
            }) else { return nil }
            filter += (filter.isEmpty ? "" : joint.isEmpty ? " & " : joint) + words[index..<end].joined(separator: " ")
            joint = ""
            index = end
        }
        return joint.isEmpty ? filter : nil
    }

    // MARK: Verbs

    /// What the text asks for by its first words, nil when they are no verb.
    private func verb(_ text: String) -> ClaudeAskRequest? {
        if let rest = Self.after(["add"], in: text) { return Self.add(rest) }
        if let lead = text.prefixMatch(of: #/(?i)(?:create|new|make)\s+(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do)(?:\s+(?:called|named|titled|to|for)\b|\s*[:,–—])\s*/#) {
            return Self.add(String(text[lead.range.upperBound...]))
        }
        // Quick add reads "remind me" itself.
        if Self.after(["remind me"], in: text) != nil { return Self.add(text) }

        let line = Self.oneLine(text)
        if let rest = Self.after(["done with", "done", "complete", "finish", "check off", "tick off", "cross off"], in: line) ?? Self.markedDone(line) {
            if Self.areSeveralNumbers(rest) { return .severalAtOnce(.done) }
            return rest.isEmpty ? .incomplete(.done) : .done(ClaudeAskTarget(rest))
        }
        if let rest = Self.after(["find", "search for", "search", "look for", "look up"], in: line) {
            let words = ClaudeAskRequest.lookedFor(in: rest)
            return words.isEmpty ? .incomplete(.find) : .find(words)
        }
        if let rest = Self.after(["show me", "show", "open", "details of", "details for", "tell me about"], in: line) {
            guard !rest.isEmpty else { return .incomplete(.show) }
            if Self.areSeveralNumbers(rest) { return .severalAtOnce(.show) }
            return plainList(rest) ?? listInWords(line) ?? .show(ClaudeAskTarget(rest))
        }
        if let rest = Self.after(["list"], in: line) {
            return plainList(rest) ?? listInWords(line) ?? (rest.isEmpty ? .help : .find(ClaudeAskRequest.lookedFor(in: rest)))
        }
        if let rest = Self.after(["move", "reschedule"], in: line) {
            let changes = Self.changes(rest)
            return changes.isEmpty ? .incomplete(.move) : .move(changes)
        }
        if let rest = Self.after(["rename"], in: line) {
            let changes = Self.changes(rest)
            return changes.isEmpty ? .incomplete(.rename) : .rename(changes)
        }
        if Self.after(["delete", "remove", "trash", "erase", "undo", "reopen", "uncomplete", "restore"], in: line) != nil {
            return .refused
        }
        return nil
    }

    /// "1, 2 and 3".
    private static func areSeveralNumbers(_ text: String) -> Bool {
        text.wholeMatch(of: #/(?i)#?\d{1,3}(?:\s*(?:,\s*and|,|&|\+|and)\s*#?\d{1,3})+\.?/#) != nil
    }

    private static func add(_ said: String) -> ClaudeAskRequest {
        var text = said
        // "a task to HITList: …", "to my list: …"; "a task: …", "a new task called …", "task “…”".
        for lead in [#/(?i)(?:(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do|item)\s+)?(?:to|on|in)\s+(?:(?:my|the)\s+)?(?:hitlist|inbox|tasks|(?:to-?do\s+)?list)\s*[:,–—]\s*/#,
                     #/(?i)(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do)(?:\s+(?:called|named|titled|to|for)\b|\s*[:,–—]|(?=\s+["“‘']))\s*/#] {
            if let match = text.prefixMatch(of: lead) { text = String(text[match.range.upperBound...]) }
        }
        if text.wholeMatch(of: #/(?i)(?:(?:a|an|another)\s+)?(?:new\s+)?(?:task|to-?do)/#) != nil { text = "" }
        // “Buy milk” to my list
        if let title = text.wholeMatch(of: #/(?i)(["“‘'].+["”’'])\s+to\s+(?:my|the)\s+(?:hitlist|inbox|tasks|(?:to-?do\s+)?list)/#) {
            text = String(title.1)
        }
        text = unquoted(text)
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return .incomplete(.add) }
        let isAnItem = { (line: String) in line.prefixMatch(of: #/(?:[-*•–]|\d{1,2}[.)]|\[[ xX]?\])\s+\S/#) != nil }
        if lines.count > 1, lines.allSatisfy(isAnItem) { return .severalAtOnce(.add) }
        let description = lines.dropFirst().joined(separator: "\n")
        return .add(text: withoutDue(unquoted(first)), description: description.isEmpty ? nil : description)
    }

    /// "Buy milk due tomorrow" as quick add is typed, "Buy milk tomorrow": the word before a date is not the title's.
    private static func withoutDue(_ text: String) -> String {
        text.replacing(#/(?i),?\s+due(?:\s+(?:on|by|at))?\s+(?=(?:today|tonight|tomorrow|every)\b|(?:(?:next|this)\s+)?(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*\b|next\s+(?:week|month|year)\b|in\s+\d|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d|\d{1,2}(?::\d{2}|\s?[ap]\.?m\b|\/\d))/#,
                       with: " ")
    }

    /// "mark X as done", "mark X done", "mark as done X"; nil for any other "mark".
    private static func markedDone(_ line: String) -> String? {
        guard let rest = after(["mark"], in: line) else { return nil }
        if let lead = rest.prefixMatch(of: #/(?i)(?:as\s+)?(?:done|complete|completed|finished)(?:\s+|$)/#) {
            return String(rest[lead.range.upperBound...])
        }
        guard let tail = rest.firstMatch(of: #/(?i)\s+(?:as\s+)?(?:done|complete|completed|finished)$/#) else { return nil }
        return String(rest[..<tail.range.lowerBound])
    }

    /// Every way "A to B" splits, the longest title first; only the one after a title in quotes.
    static func changes(_ text: String) -> [ClaudeAskChange] {
        if let quoted = text.wholeMatch(of: #/(?i)["“‘'](.+?)["”’']\s+to\s+(.+)/#) {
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
    static let aroundASearch: Set<String> = [
        "the", "a", "an", "my", "any", "all", "task", "tasks", "to-do", "todo", "item", "items", "about", "with", "for", "called",
        "named", "titled",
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

    /// Without "HITList:", "Ask HITList to", "please" and the like in front.
    static func addressed(_ text: String) -> String {
        guard let lead = text.prefixMatch(of: #/(?i)(?:(?:please|hey|hi|hello|okay|ok|can you|could you|would you|ask hitlist(?: to)?|hitlist)(?:[\s,:!.]+|$))+/#)
        else { return text }
        return String(text[lead.range.upperBound...])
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

    private static func plainWord(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "’", with: "'") }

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

// MARK: - Which task

/// Which of `all` a title asked for means. A title is a task's only when it is all of it, whatever its case, accents and
/// quotes, or, when none is, whatever its punctuation; one title on two tasks is never settled here. A likeness is only
/// ever offered (`near`): a task is changed by its title or its number, never by a guess.
public enum ClaudeAskMatch: Equatable, Sendable {
    case one(Int)
    case several([Int])
    case near([Int])
    case none

    /// At most this many likely ones are offered.
    public static let nearLimit = 5

    /// A whole title, on one task or several.
    public var isExact: Bool {
        switch self {
        case .one, .several: true
        case .near, .none: false
        }
    }

    /// `wanted`: the readings of what was asked (`ClaudeAskTarget.titles`), the first the likeliest.
    public static func of(_ wanted: [String], among all: [String]) -> ClaudeAskMatch {
        let keys = all.map(key)
        for reading in wanted {
            let asked = key(reading)
            if !asked.isEmpty, let match = exact(keys.indices.filter { keys[$0] == asked }) { return match }
        }
        let words = keys.map(words(in:))
        for reading in wanted {
            let asked = self.words(in: key(reading))
            if !asked.isEmpty, let match = exact(words.indices.filter { words[$0] == asked }) { return match }
        }
        let asked = Set(self.words(in: key(wanted.last ?? ""))).subtracting(smallWords)
        guard !asked.isEmpty else { return .none }
        let near = words.indices.filter { index in
            let title = Set(words[index]).subtracting(smallWords)
            return !title.isEmpty && (asked.isSubset(of: title) || title.isSubset(of: asked))
        }
        return near.isEmpty ? .none : .near(Array(near.prefix(nearLimit)))
    }

    private static func exact(_ found: [Int]) -> ClaudeAskMatch? {
        switch found.count {
        case 0: nil
        case 1: .one(found[0])
        default: .several(found)
        }
    }

    static func key(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let plain = folded.map { character -> Character in
            switch character {
            case "‘", "’", "ʼ", "`": "'"
            case "“", "”", "„", "«", "»": "\""
            case "–", "—", "‑": "-"
            default: character
            }
        }
        return ClaudeAskReader.oneLine(String(plain))
    }

    static func words(in key: String) -> [String] {
        key.filter { $0 != "'" }.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private static let smallWords: Set<String> = [
        "the", "a", "an", "to", "my", "of", "for", "and", "in", "on", "at", "with", "is", "it", "task", "item",
    ]
}
