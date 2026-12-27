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
    /// Nil for a new one.
    public var id: UUID?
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
        for name in given.keys.sorted() where !known.contains(name) {
            let here = ["filter": "query", "colour": "color"][name].map { ": here it is \($0)." }
            throw ClaudeInputError("There is no field \"\(name)\"" + (here ?? ". The fields are \(known.joined(separator: ", "))."))
        }
        names = given.keys.filter { $0 != "id" && $0 != "kind" }.sorted()
        if let stranger = names.first(where: { Self.only[$0].map { !$0.contains(kind) } ?? false }) {
            guard stranger != "position" else { throw ClaudeInputError("Labels have no position: they are in alphabetical order.") }
            throw ClaudeInputError("A \(kind.word) has no \(stranger).")
        }
        if deleting || given["id"] != nil { id = try ClaudeArguments.id(given["id"], of: kind.word, from: ClaudeTools.getOverview) }
        if deleting { return }

        if let value = given["name"] {
            let name = TaskLimits.clampedTitle(TaskLimits.singleLine(value.stringValue ?? ""))
            guard !name.isEmpty else { throw ClaudeInputError("A \(kind.word) needs a name.") }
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
        guard id != nil else {
            guard name != nil else {
                throw ClaudeInputError("A new \(kind.word) needs a name. To change one, give its id from \(ClaudeTools.getOverview).")
            }
            guard kind != .filter || query != nil else { throw ClaudeInputError("A new filter needs a query, such as \"today & p1\".") }
            return
        }
        guard !names.isEmpty else { throw ClaudeInputError("Nothing to change: give the \(kind.word)'s name or another of its fields.") }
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

    /// Whether `pattern`, a name in a query, means the Group or label called `name`.
    public static func isNamed(_ name: String, by pattern: String) -> Bool { Glob.matches(pattern, name) }
}
