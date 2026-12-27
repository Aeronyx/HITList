import Foundation

/// Brief 187, rule 10: a Todoist saved filter becomes a HITList saved filter only where HITList's language says the same
/// thing. Todoist's filter language is read from its help page (https://www.todoist.com/help/articles/introduction-to-filters-V98wIH,
/// as of 2026-12-01), HITList's from `FilterSyntax` and `FilterQuery`. Every term of a query must be in the table below;
/// one that is not makes the whole filter one HITList does not bring, listed with its name, its query and why. Never
/// half-translated. A translation is then parsed by `FilterQuery`; one that will not parse is not brought either.
///
/// | Todoist | HITList | Why it is the same, or why it is not brought |
/// |---|---|---|
/// | `&` `\|` `!` `(` `)` | the same | the same operators |
/// | `,` (several lists in one filter) | not brought | HITList's comma means "and", and a filter is one list |
/// | `p1` … `p4`, `priority 1` … `4`, `no priority` | `p1` … `p4` | the same levels |
/// | `#Project` | `#"Group"` | the Group the project became (rule 6's names); two projects of one name: `(#A \| #B)` |
/// | `##Project` | `(#"P" \| #"P / Child" …)` | the project and every project under it, as Groups |
/// | `#Inbox` | `#Inbox` | the Inbox is the Inbox |
/// | `@label`, `%label` | `@label` | the label, by the name HITList has it under |
/// | `/Section` | `@Section` | only when sections come in as labels and no label has the section's name |
/// | `no labels` | `no labels` | |
/// | `all`, `view all` | `all` | every open task |
/// | `recurring` | `recurring` | a deadline never repeats |
/// | `date: X`, `date before: X`, `date after: X` | `due: X` … | Todoist's `date` reads the date alone, as HITList's `due` does |
/// | `due: X`, `due before: X`, `due after: X`, bare `today`, `tomorrow`, `yesterday`, `overdue`/`od`/`over due`, `N days`, `next N days`, `-N days`, `no date`, `no time` | the same | Todoist's `due` reads a task's deadline when it has no date; HITList's does not. The same only when no task brought has a deadline without a date: otherwise not brought |
/// | X: `today`, `tomorrow`, `yesterday`, `+ N minutes/hours/days/weeks`, `- N …`, `in N …`, `first day`, `today at 2pm` | the same | |
/// | X or a term: `next week`, `this week`, a weekday, a month, a written date | not brought | Todoist's next week is the one day Settings names, and its weekdays and written dates are read by rules its docs do not give |
/// | `search:`, `"text"` | not brought | HITList's search reads the notes too, which hold Todoist's comments and dates |
/// | `created …` | not brought | a task's creation in HITList is the day it was imported |
/// | `assigned …`, `added by:`, `shared`, `workspace:` | not brought | HITList is one person's |
/// | `deadline: X`, `deadline before: X`, `deadline after: X`, `no deadline` | the same | since 1.0.1: a deadline comes in as one |
/// | `subtask`, `uncompletable` | not brought | HITList's filters cannot say them |
/// | `*` anywhere | not brought | wildcards match names HITList made differently |
/// | anything else | not brought | |
public enum TodoistFilterTranslation {
    /// What the filter's names become here.
    public struct Context: Sendable {
        /// A Todoist project's name (lowercased) → the Groups it became; nil in the list is the Inbox.
        public var projects: [String: [String?]]
        /// A Todoist project's name (lowercased) → the Groups of it and every project under it.
        public var projectTrees: [String: [String?]]
        /// A section's name (lowercased) → its label, when sections come in as labels; nil when they go in the notes.
        public var sectionLabels: [String: String]?
        /// A Todoist label's name (lowercased) → the name of the HITList label it is.
        public var labels: [String: String]
        /// A task brought has a deadline and no date (Todoist's `due` words would read its deadline).
        public var deadlinesWithoutDates: Bool
        /// Sections come in as labels and some task brought is in a section: it wears its section's label here, so
        /// `no labels` would leave it out (round 2, API review 6).
        public var tasksWearSectionLabels = false
        /// Brief 188 (data review 2): labels (lowercased), and sections' labels, an earlier connection made and he
        /// deleted here since: not made again, so a filter naming one is not brought.
        public var labelsDeletedHere: Set<String> = []

        public init(projects: [String: [String?]] = [:], projectTrees: [String: [String?]] = [:],
                    sectionLabels: [String: String]? = [:], labels: [String: String] = [:], deadlinesWithoutDates: Bool = false) {
            self.projects = projects
            self.projectTrees = projectTrees
            self.sectionLabels = sectionLabels
            self.labels = labels
            self.deadlinesWithoutDates = deadlinesWithoutDates
        }
    }

    public enum Outcome: Equatable, Sendable {
        case translated(String)
        case notBrought(String)
    }

    struct Refused: Error { let reason: String }

    public static func translate(_ query: String, context: Context, calendar: Calendar = .current, now: Date = Date()) -> Outcome {
        do {
            let tokens = try tokenize(query)
            guard !tokens.isEmpty else { throw Refused(reason: "it is empty") }
            var out: [String] = []
            var words: [String] = []
            func flush() throws {
                guard !words.isEmpty else { return }
                out.append(try term(words.joined(separator: " "), context: context))
                words = []
            }
            for token in tokens {
                switch token {
                case .word(let w): words.append(w)
                case .op(let o): try flush(); out.append(o)
                case .comma: throw Refused(reason: "it shows several lists, with a comma")
                case .name(let sigil, let name): try flush(); out.append(try self.name(sigil, name, context: context))
                }
            }
            try flush()
            let text = out.joined(separator: " ")
            do { _ = try FilterQuery(text, calendar: calendar, now: now) } catch {
                throw Refused(reason: "HITList could not read it as \(text)")
            }
            return .translated(text)
        } catch let refused as Refused {
            return .notBrought(refused.reason)
        } catch {
            return .notBrought("HITList could not read it")
        }
    }

    // MARK: Tokens

    enum Token: Equatable {
        case word(String)
        case op(String)
        case comma
        /// "#", "##", "@" (also "%"), "/".
        case name(String, String)
    }

    static func tokenize(_ query: String) throws -> [Token] {
        var tokens: [Token] = []
        let chars = Array(query)
        var i = 0
        func readName(from start: Int) throws -> (String, Int) {
            var j = start
            var name = ""
            while j < chars.count {
                let c = chars[j]
                if c == "\\", j + 1 < chars.count { name.append(chars[j + 1]); j += 2; continue }
                if c.isWhitespace || "&|()!,".contains(c) { break }
                if c == "\"" { throw Refused(reason: "it has quoted text") }
                if c == "*" { throw Refused(reason: "it uses a wildcard (*)") }
                name.append(c); j += 1
            }
            return (name, j)
        }
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            switch c {
            case "(", ")", "&", "|", "!": tokens.append(.op(String(c))); i += 1
            case ",": tokens.append(.comma); i += 1
            case "\"": throw Refused(reason: "it searches for quoted text")
            case "*": throw Refused(reason: "it uses a wildcard (*)")
            case "#", "@", "%", "/":
                var sigil = c == "%" ? "@" : String(c)
                var j = i + 1
                if c == "#", j < chars.count, chars[j] == "#" { sigil = "##"; j += 1 }
                while j < chars.count, chars[j] == " " { j += 1 } // Todoist's help writes "# Work" and "% email"
                let (name, end) = try readName(from: j)
                guard !name.isEmpty else { throw Refused(reason: "a \(c) has no name after it") }
                tokens.append(.name(sigil, name))
                i = end
            default:
                var j = i
                var word = ""
                while j < chars.count, !chars[j].isWhitespace, !"&|()!,\"#@%".contains(chars[j]) {
                    if chars[j] == "*" { throw Refused(reason: "it uses a wildcard (*)") }
                    // A slash inside a word is a written date (5/5), never a section.
                    word.append(chars[j]); j += 1
                }
                tokens.append(.word(word))
                i = j
            }
        }
        return tokens
    }

    // MARK: Names

    /// A name as HITList's filter language writes it: bare when it is one plain word, else in quotes.
    static func quoted(_ name: String) -> String {
        let plain = !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || "-_.'".contains($0) }
        if plain { return name }
        return "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Brief 188 (from brief 193's flaky run): two queries are the same filter when they differ only in the order of a
    /// run of Group alternatives this translation writes for a name several projects share, "(#A | #B | #Inbox)". The
    /// plan writes them in Todoist's order now; 0.9.21 wrote them in whatever order a dictionary gave, so a filter it
    /// brought, matched here by name and query, is still known.
    public static func sameQuery(_ a: String, _ b: String) -> Bool {
        let x = a.trimmingCharacters(in: .whitespaces), y = b.trimmingCharacters(in: .whitespaces)
        return x == y || canonicalGroups(x) == canonicalGroups(y)
    }

    /// The query with each run of Group alternatives in one order (by its text); everything else as it is.
    static func canonicalGroups(_ query: String) -> String {
        let chars = Array(query)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "(", let run = groupAlternatives(chars, from: i) {
                out += "(" + run.members.sorted().joined(separator: " | ") + ")"
                i = run.end + 1
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    /// From the "(" at `start`: two or more "#Name" or "#"Quoted name"" joined by " | ", up to the ")" that closes
    /// them; nil when it is anything else.
    static func groupAlternatives(_ c: [Character], from start: Int) -> (members: [String], end: Int)? {
        var i = start + 1
        var members: [String] = []
        while i < c.count {
            guard c[i] == "#" else { return nil }
            var member = "#"
            i += 1
            if i < c.count, c[i] == "\"" {
                member.append("\"")
                i += 1
                while i < c.count {
                    let ch = c[i]
                    member.append(ch)
                    i += 1
                    if ch == "\\", i < c.count {
                        member.append(c[i])
                        i += 1
                    } else if ch == "\"" {
                        break
                    }
                }
            } else {
                while i < c.count, c[i] != " ", c[i] != ")" {
                    member.append(c[i])
                    i += 1
                }
            }
            members.append(member)
            if i < c.count, c[i] == ")" { return members.count > 1 ? (members, i) : nil }
            guard i + 2 < c.count, c[i] == " ", c[i + 1] == "|", c[i + 2] == " " else { return nil }
            i += 3
        }
        return nil
    }

    static func groups(_ list: [String?]) -> String {
        let parts = list.map { $0.map { "#" + quoted($0) } ?? "#Inbox" }
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0.lowercased()).inserted }
        return unique.count == 1 ? unique[0] : "(" + unique.joined(separator: " | ") + ")"
    }

    static func name(_ sigil: String, _ name: String, context: Context) throws -> String {
        let key = name.lowercased()
        switch sigil {
        case "#":
            if key == "inbox" { return "#Inbox" }
            guard let list = context.projects[key], !list.isEmpty else {
                throw Refused(reason: "its project “\(name)” is not one being brought")
            }
            return groups(list)
        case "##":
            if key == "inbox" { return "#Inbox" }
            guard let list = context.projectTrees[key], !list.isEmpty else {
                throw Refused(reason: "its project “\(name)” is not one being brought")
            }
            return groups(list)
        case "@":
            if context.labelsDeletedHere.contains(key) { throw Refused(reason: "its label “\(name)” was deleted here since") }
            // A section of that name becomes the same label here: @X would also find the section's tasks.
            if let sections = context.sectionLabels, sections[key] != nil {
                throw Refused(reason: "a section named “\(name)” becomes the same label here, so it would find that section's tasks too")
            }
            return "@" + quoted(context.labels[key] ?? name)
        default: // "/"
            guard let sections = context.sectionLabels else {
                throw Refused(reason: "it names a section, and sections are going into the notes")
            }
            if context.labelsDeletedHere.contains(key) { throw Refused(reason: "its section's label “\(name)” was deleted here since") }
            if context.labels[key] != nil { throw Refused(reason: "a label has the name of its section “\(name)”") }
            return "@" + quoted(sections[key] ?? name)
        }
    }

    // MARK: Terms

    static func term(_ raw: String, context: Context) throws -> String {
        let phrase = raw.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        func dueSemantics(_ hitList: String) throws -> String {
            if context.deadlinesWithoutDates {
                throw Refused(reason: "Todoist reads “\(raw)” against a task’s deadline when it has no date, and HITList does not")
            }
            return hitList
        }
        switch phrase {
        case "p1", "p2", "p3", "p4": return phrase
        case "priority 1", "priority 2", "priority 3", "priority 4", "priority: 1", "priority: 2", "priority: 3", "priority: 4":
            return "p" + String(phrase.last!)
        case "no priority": return "p4"
        case "no labels", "no label":
            if context.tasksWearSectionLabels {
                throw Refused(reason: "a task in a section wears its section's label here, so “no labels” would leave it out")
            }
            return "no labels"
        case "all", "view all": return "all"
        case "recurring": return "recurring"
        case "overdue", "od", "over due": return try dueSemantics("overdue")
        case "today", "tod", "tomorrow", "tom", "yesterday": return try dueSemantics(phrase)
        case "no date", "no due date": return try dueSemantics("no date")
        case "no time": return try dueSemantics("no time")
        default: break
        }
        let words = phrase.split(separator: " ").map(String.init)
        // "7 days", "next 7 days", "-3 days", "- 3 days"
        var dayWords = words
        if dayWords.first == "next" { dayWords.removeFirst() }
        if dayWords.count == 3, dayWords[0] == "-" { dayWords = ["-" + dayWords[1], dayWords[2]] }
        if dayWords.count == 2, let n = Int(dayWords[0]), abs(n) <= 9999, dayWords[1] == "days" || dayWords[1] == "day" {
            return try dueSemantics("\(n) days")
        }
        // A field: "date: X", "due before: X", "due before:+4 hours", "due before : + 4 hours" (the first colon after a
        // word; a time's colon, "2:30pm", stays in the value).
        if let match = phrase.range(of: #"^[a-z][a-z ]*?\s*:"#, options: .regularExpression) {
            let field = phrase[match].dropLast().trimmingCharacters(in: .whitespaces)
            let value = phrase[match.upperBound...].trimmingCharacters(in: .whitespaces)
                .split(separator: " ").joined(separator: " ")
            let hitList: String
            switch field {
            case "date", "due": hitList = "due:"
            case "date before", "due before": hitList = "due before:"
            case "date after", "due after": hitList = "due after:"
            case "search": throw Refused(reason: "it searches text, and HITList’s search reads the notes too")
            case "created", "created before", "created after":
                throw Refused(reason: "HITList’s tasks are created on the day they are imported")
            case "assigned to", "assigned by", "added by": throw Refused(reason: "it asks about other people, and HITList is one person’s")
            case "workspace": throw Refused(reason: "HITList has no workspaces")
            case "deadline", "deadline before", "deadline after": hitList = field + ":"
            default: throw Refused(reason: "HITList does not read “\(raw)”")
            }
            let date = try dateValue(value, raw: raw)
            let translated = "\(hitList) \(date)"
            return field.hasPrefix("due") ? try dueSemantics(translated) : translated
        }
        switch phrase {
        case "assigned", "shared": throw Refused(reason: "it asks about other people, and HITList is one person’s")
        case "subtask": throw Refused(reason: "HITList’s filters cannot ask for sub-tasks")
        case "no deadline": return "no deadline"
        case "uncompletable": throw Refused(reason: "HITList has no uncompletable tasks")
        case "this week", "next week", "weekend", "this weekend", "next weekend":
            throw Refused(reason: "Todoist’s “\(raw)” is not HITList’s: Todoist’s next week is the one day its Settings name")
        default: break
        }
        if words.contains(where: { DateExpressionParser.weekday(named: $0) != nil }) || words.contains(where: isMonth)
            || phrase.range(of: #"\d+/\d+"#, options: .regularExpression) != nil {
            throw Refused(reason: "it names a day (“\(raw)”) by rules Todoist’s help does not give, so HITList could read it as another day")
        }
        throw Refused(reason: "HITList does not read “\(raw)”")
    }

    static func isMonth(_ word: String) -> Bool {
        ["jan", "january", "feb", "february", "mar", "march", "apr", "april", "may", "jun", "june", "jul", "july",
         "aug", "august", "sep", "sept", "september", "oct", "october", "nov", "november", "dec", "december"].contains(word)
    }

    /// The date after a field's colon.
    static func dateValue(_ value: String, raw: String) throws -> String {
        switch value {
        case "today", "tod": return "today"
        case "tomorrow", "tom": return "tomorrow"
        case "yesterday": return "yesterday"
        case "first day": return "first day"
        default: break
        }
        let words = value.split(separator: " ").map(String.init)
        func unit(_ w: String) -> String? {
            switch w {
            case "minute", "minutes", "min", "mins": return "minutes"
            case "hour", "hours", "hr", "hrs": return "hours"
            case "day", "days": return "days"
            case "week", "weeks": return "weeks"
            default: return nil
            }
        }
        // "+ 4 hours", "+4 hours", "- 365 days", "in 1 minute"
        var sign = 1
        var rest = words
        if rest.first == "in" { rest.removeFirst() }
        else if rest.first == "+" { rest.removeFirst() }
        else if rest.first == "-" { sign = -1; rest.removeFirst() }
        else if let first = rest.first, first.hasPrefix("+") || first.hasPrefix("-"), first.count > 1 {
            sign = first.hasPrefix("-") ? -1 : 1
            rest[0] = String(first.dropFirst())
        }
        if rest.count == 2, let n = Int(rest[0]), n >= 0, n <= 9999, let u = unit(rest[1]) {
            return (sign < 0 ? "-" : "+") + "\(n) \(u)"
        }
        if value.contains("week") {
            throw Refused(reason: "Todoist’s “\(value)” is not HITList’s: Todoist’s next week is the one day its Settings name")
        }
        // "today at 2pm", "tomorrow at 9:30am"
        if value.range(of: #"^(today|tomorrow|yesterday) at \d{1,2}(:\d{2})? ?(am|pm)?$"#, options: .regularExpression) != nil {
            return value
        }
        throw Refused(reason: "it names a day (“\(raw)”) by rules Todoist’s help does not give, so HITList could read it as another day")
    }
}
