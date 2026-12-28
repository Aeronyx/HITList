import Foundation

/// One item of save_lists or delete_lists (brief 222): a Group, a label, a filter or a Switchboard, and what to make of it.
public struct ClaudeListFields: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case group, label, filter, switchboard

        /// As the app writes it in a sentence.
        public var word: String {
            switch self {
            case .group: "Group"
            case .label: "label"
            case .filter: "filter"
            case .switchboard: "Switchboard"
            }
        }
    }

    public var kind: Kind
    /// The one to change or delete, by its id; or by the name it has (`called`). Neither for a new one.
    public var id: UUID?
    public var called: String?
    public var isNew: Bool { id == nil && called == nil }
    /// One line, trimmed; never empty.
    public var name: String?
    public var color: String?
    /// 1 for the first.
    public var position: Int?
    public var query: String?
    public var cadence: SwitchboardSchedule.Cadence?
    public var resetTime: String?
    /// A weekday as `Calendar` numbers it, 1 for Sunday.
    public var resetDay: Int?
    /// The names of the fields given but the kind and the id, in order.
    public private(set) var names: [String] = []

    /// The kinds a field is for; one not named here is for all.
    private static let only: [String: Set<Kind>] = [
        "color": [.group, .label, .filter], "position": [.group, .filter, .switchboard], "query": [.filter],
        "cadence": [.switchboard], "reset_time": [.switchboard], "reset_day": [.switchboard],
    ]

    /// `deleting`: an item of delete_lists, which has a kind and an id and nothing else.
    public init(_ item: JSONValue, deleting: Bool) throws {
        guard let object = item.objectValue else {
            throw ClaudeInputError("Each item is an object with a kind and \(deleting ? "an id" : "its fields").")
        }
        let given = object.filter { !$0.value.isNull }
        guard let word = given["kind"]?.stringValue, let kind = Self.kind(word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
            throw ClaudeInputError("kind is one of \(ClaudeTools.kinds.joined(separator: ", ")).")
        }
        self.kind = kind
        let known = deleting ? ["kind", "id"] : ClaudeTools.listFieldNames()
        let strangers = given.keys.sorted().filter { !known.contains($0) }
        guard strangers.isEmpty else {
            let renamed = strangers.compactMap { name in Self.elsewhere[name].map { "There is no field \"\(name)\": here it is \($0)." } }
            let others = strangers.filter { Self.elsewhere[$0] == nil }
            let fields = known.joined(separator: ", ")
            let unknown = others.isEmpty ? [] : ["There is no field \(ClaudeArguments.quoted(others)). The fields are \(fields)."]
            throw ClaudeInputError((renamed + unknown).joined(separator: " "))
        }
        names = given.keys.filter { $0 != "id" && $0 != "kind" }.sorted()
        if let stranger = names.first(where: { Self.only[$0].map { !$0.contains(kind) } ?? false }) {
            guard stranger != "position" else { throw ClaudeInputError("Labels have no position: they are in alphabetical order.") }
            throw ClaudeInputError("A \(kind.word) has no \(stranger).")
        }
        if deleting || given["id"] != nil {
            let words = given["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !words.isEmpty else { throw ClaudeInputError("Give the \(kind.word)'s id, from \(ClaudeTools.getOverview), or its name.") }
            if let id = UUID(uuidString: words) { self.id = id } else { called = Self.bare(words, kind) }
        }
        if deleting { return }

        if let value = given["name"] {
            let name = TaskLimits.clampedTitle(TaskLimits.singleLine(value.stringValue ?? ""))
            guard !name.isEmpty else { throw ClaudeInputError("A \(kind.word) needs a name.") }
            // Two words mean something in the fields that take such a name, which would never find the one called so.
            guard !ClaudeTaskFields.isNone(name) else { throw ClaudeInputError("“\(name)” can't be a name: it means that there is none.") }
            guard kind != .switchboard || name.caseInsensitiveCompare(ClaudeTaskFields.onFlipboard) != .orderedSame else {
                throw ClaudeInputError("“\(name)” can't be the name of a Switchboard: it means a switch that is on none.")
            }
            self.name = name
        }
        color = try given["color"].map { try Self.words($0, "color", ClaudeTools.colors.joined(separator: ", ") + ", or a hex color") }
        position = try given["position"].map { value in
            guard let place = value.intValue, place >= 1 else { throw ClaudeInputError("position is a number, 1 for the first.") }
            return place
        }
        query = try given["query"].map { try Self.words($0, "query", "what the filter finds, such as \"today & p1\"") }
        cadence = try given["cadence"].map { value in
            guard let cadence = SwitchboardSchedule.Cadence(rawValue: value.stringValue?.lowercased() ?? "") else {
                throw ClaudeInputError("cadence is daily or weekly.")
            }
            return cadence
        }
        resetTime = try given["reset_time"].map { try Self.words($0, "reset_time", "a time such as \"04:00\"") }
        resetDay = try given["reset_day"].map { value in
            guard let day = DateExpressionParser.weekday(named: value.stringValue ?? "") else {
                throw ClaudeInputError("reset_day is a day of the week, such as \"monday\".")
            }
            return day
        }
        guard !isNew else {
            guard name != nil else {
                throw ClaudeInputError("A new \(kind.word) needs a name. To change one, give its id from \(ClaudeTools.getOverview), or its name, as id.")
            }
            guard kind != .filter || query != nil else { throw ClaudeInputError("A new filter needs a query, such as \"today & p1\".") }
            return
        }
        guard !names.isEmpty else { throw ClaudeInputError("Nothing to change: give the \(kind.word)'s name or another of its fields.") }
    }

    /// What another list calls a field, and what it is called here.
    private static let elsewhere = ["filter": "query", "colour": "color", "new_name": "name", "newName": "name", "order": "position"]

    /// "#Work" is the Group Work, "@errand" the label errand.
    private static func bare(_ name: String, _ kind: Kind) -> String {
        guard let mark = [Kind.group: "#", .label: "@"][kind], name.hasPrefix(mark), name.count > 1 else { return name }
        return String(name.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    private static func kind(_ word: String) -> Kind? {
        if let kind = Kind(rawValue: word) { return kind }
        // As they are often called.
        switch word {
        case "groups", "project", "projects": return .group
        case "labels", "tag", "tags": return .label
        case "filters": return .filter
        case "switchboards", "board", "boards": return .switchboard
        default: return nil
        }
    }

    private static func words(_ value: JSONValue, _ name: String, _ what: String) throws -> String {
        guard let words = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else {
            throw ClaudeInputError("\(name) is \(what).")
        }
        return words
    }
}

/// The names a filter's query holds (brief 222): a saved filter that names a Group or a label Claude doesn't see is not
/// spoken of, and one of a search that is on nothing is said to be on nothing.
extension FilterQuery {
    /// The Groups and labels named, with their wildcards; not "#Inbox", nor "no project" and "no labels".
    public var namesInIt: (groups: [String], labels: [String]) {
        var groups: [String] = [], labels: [String] = []
        func walk(_ node: FilterNode) {
            switch node {
            case .project(let name?):
                if name.caseInsensitiveCompare(InboxGroup.name) != .orderedSame, !groups.contains(name) { groups.append(name) }
            case .label(let name?): if !labels.contains(name) { labels.append(name) }
            case .and(let a, let b), .or(let a, let b): walk(a); walk(b)
            case .not(let a): walk(a)
            default: break
            }
        }
        walk(root)
        return (groups, labels)
    }

    /// Whether it asks for days or times something is due: such a filter is about tasks still to be done, and says nothing of
    /// when one was completed.
    public var asksForDueDays: Bool {
        func walk(_ node: FilterNode) -> Bool {
            switch node {
            case .dueOn, .dueBefore, .dueAfter, .overdue: true
            case .and(let a, let b), .or(let a, let b): walk(a) || walk(b)
            case .not(let a): walk(a)
            default: false
            }
        }
        return walk(root)
    }

    /// `query` with "|" for each comma that joins two of its terms, or nil when none does. A comma means "and" here; in other
    /// lists' filters it is an "or", and who writes "overdue, today" means that. `sign` "&" says it as it is read.
    public static func withoutCommas(_ query: String, sign: String = "|") -> String? {
        guard let tokens = try? FilterTokenizer.tokenize(query) else { return nil }
        var characters = Array(query).map(String.init)
        let commas = tokens.filter { $0.token == .and && characters[$0.position] == "," }.map(\.position)
        guard !commas.isEmpty else { return nil }
        for position in commas { characters[position] = " " + sign }
        return characters.joined()
    }

    /// Two Groups or more that are asked for at once ("#Work & #Home"), as a filter writes them: a task is in one at most, so nothing
    /// matches that. Empty for none. A name with a wildcard is left out, as two of those may be one Group's.
    public var groupsAtOnce: [String] {
        func joined(_ node: FilterNode) -> [String] {
            switch node {
            case .and(let a, let b): joined(a) + joined(b)
            case .project(let name): [name ?? InboxGroup.name]
            default: []
            }
        }
        func walk(_ node: FilterNode) -> [String] {
            switch node {
            case .and(let a, let b):
                var names: [String] = []
                for name in joined(node) where !name.contains("*") {
                    if !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { names.append(name) }
                }
                guard names.count < 2 else { return names }
                let first = walk(a)
                return first.isEmpty ? walk(b) : first
            case .or(let a, let b):
                let first = walk(a)
                return first.isEmpty ? walk(b) : first
            case .not(let a): return walk(a)
            default: return []
            }
        }
        return walk(root).map { "#" + FilterSyntax.written($0) }
    }

    /// The filter that a search with "|" or "&" between its words may be meant as: "milk | eggs" is "search: milk | search: eggs". Nil for
    /// a search without one; in "R&D" it is a letter.
    public static func meant(bySearch search: String) -> String? {
        let words = search.replacing("|", with: " | ").split(whereSeparator: \.isWhitespace).map(String.init)
        var filter = "", term: [String] = [], isJoined = false
        func close() { if !term.isEmpty { filter += "search: " + term.joined(separator: " "); term = [] } }
        for word in words {
            guard word == "|" || word.allSatisfy({ $0 == "&" }) else { term.append(word); continue }
            isJoined = true
            close()
            if !filter.isEmpty, filter.last != " " { filter += " \(word.prefix(1)) " }
        }
        close()
        guard isJoined, FilterQuery.validate(filter) == nil else { return nil }
        return filter
    }

    /// Whether `pattern`, a name in a query, means the Group or label called `name`.
    public static func isNamed(_ name: String, by pattern: String) -> Bool { Glob.matches(pattern, name) }
}
