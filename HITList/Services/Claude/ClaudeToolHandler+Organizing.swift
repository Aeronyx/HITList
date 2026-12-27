import SwiftUI
import SwiftData
import HITListCore

/// save_lists and delete_lists (brief 222): Groups, labels, filters and Switchboards, by the rules of the app's own editors
/// (`ProjectEditorView`, `FilterEditorView`, `SwitchboardDraft`) and of its sidebar.
///
/// Out of reach whatever is allowed: Shared Tasks and the Inbox, which are no Groups; the Flipboard's own label; and the two
/// labels by which the person chose what Claude sees.
extension ClaudeToolHandler {
    func saveLists(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        try askMayOrganize()
        let items = try listItems(arguments, of: ClaudeTools.saveLists)
        let known = try known()
        var call = Saving(known: known, orders: try orders(known))
        let saved = items.map { item in Result { try save(ClaudeListFields(item, deleting: false), &call) } }
        // The places last, once everything is there: each list then has the one it was given, in whatever order they came.
        for kind in call.orders.keys { arrange(kind, &call) }
        return answer(ClaudeTools.saveLists, items, saved.map { saved in saved.flatMap { saved in Result { try outcome(saved, call) } } },
                      done: "saved", rows: "items")
    }

    private func save(_ fields: ClaudeListFields, _ call: inout Saving) throws -> Saved {
        let saved = switch fields.kind {
        case .group: try saveGroup(fields, &call)
        case .label: try saveLabel(fields, &call)
        case .filter: try saveFilter(fields, call.known)
        case .switchboard: try saveBoard(fields)
        }
        if saved.isNew { call.orders[fields.kind]?.now.append(saved.id) }
        if saved.asNew != nil { call.orders[fields.kind]?.hidden.insert(saved.id) }
        if let position = fields.position { call.orders[fields.kind]?.ask(saved.id, position) }
        return saved
    }

    func deleteLists(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        try askMayOrganize()
        let items = try listItems(arguments, of: ClaudeTools.deleteLists), known = try known(), orders = try orders(known)
        return batch(ClaudeTools.deleteLists, items, done: "deleted", rows: "items") { item in
            let fields = try ClaudeListFields(item, deleting: true)
            guard let id = fields.id else { throw ToolError.noList(fields.kind) }
            var row: ClaudeAnswer.Fields = ["result": "deleted", "kind": .string(fields.kind.rawValue)]
            row.add(try delete(fields.kind, id, known, position: orders[fields.kind]?.place(of: id)))
            row["id"] = .string(id.uuidString)
            return Outcome(row: row, written: [id])
        }
    }

    private func listItems(_ arguments: [String: JSONValue], of tool: String) throws -> [JSONValue] {
        let given = try ClaudeArguments.given(arguments, to: tool)
        let items = try ClaudeArguments.items(given["items"], of: tool, "items", "items")
        guard !items.isEmpty else { throw ToolError("\(tool) needs at least one item.") }
        return items
    }

    // MARK: Names

    /// Refuses a name another one of the kind has, as the app's editors do. One that only hidden tasks are in is not named.
    private func checkName(_ name: String, _ kind: ClaudeListFields.Kind, among others: [(id: UUID, name: String, isSeen: Bool)],
                           editing id: UUID?, opened: String?) throws {
        guard EditorNames.isTaken(name, among: others.map { ($0.id, $0.name) }, editing: id, opened: opened) else { return }
        guard others.contains(where: { $0.id != id && $0.isSeen && Self.isSameName($0.name, name) }) else {
            throw ToolError("“\(name)” can't be the name of this \(kind.word). Choose another.")
        }
        throw ToolError(EditorNames.takenLine(kind.word, name) + " get_overview has its id, to change that one.")
    }

    /// Whether two lists of a kind are one by name, as the app has it when it tidies up.
    private static func isSameName(_ a: String, _ b: String) -> Bool { Deduplicator.nameKey(a) == Deduplicator.nameKey(b) }

    // MARK: A call

    /// What a call of save_lists knows, and what it has asked of the order of each kind.
    private struct Saving {
        /// What is made on the way holds nothing, and is one Claude may know of.
        var known: Known
        var orders: [ClaudeListFields.Kind: Order]
    }

    /// What one item came to. How the list is now is told once the whole call is done.
    private struct Saved {
        let kind: ClaudeListFields.Kind
        let id: UUID
        var isNew = false
        /// For one that was there already with only hidden tasks in it: what is told of a new one. Whether there was one is not
        /// said (`unseenNames`), and nothing of it is changed.
        var asNew: ClaudeAnswer.Fields?
        var previous: ClaudeAnswer.Fields = [:]
    }

    /// The lists of a kind in their order, those Claude sees, as a call finds them and as it leaves them.
    private struct Order {
        let before: [UUID]
        /// New ones at the end.
        var now: [UUID]
        /// Those of `now` that are there in what is told and not among those Claude sees (`Saved.asNew`).
        var hidden = Set<UUID>()
        private var asked: [(id: UUID, position: Int)] = []
        private(set) var isRearranged = false

        init(_ ids: [UUID]) { (before, now) = (ids, ids) }

        /// 1 for the first, before the call.
        func place(of id: UUID) -> Int? { before.firstIndex(of: id).map { $0 + 1 } }

        /// Asked twice, the last word counts.
        mutating func ask(_ id: UUID, _ position: Int) {
            asked.removeAll { $0.id == id }
            asked.append((id, position))
        }

        /// Every list at the place it was given, all at once: so ten places in one call are ten places, and those a call replaced
        /// (`replaced`) put the old order back. Two given one place stand there in the order they came; the rest keep theirs.
        mutating func arrange() {
            let old = now, moving = Set(asked.map(\.id))
            now = old.filter { !moving.contains($0) }
            var next = 0
            for (_, move) in asked.enumerated().sorted(by: { ($0.element.position, $0.offset) < ($1.element.position, $1.offset) }) {
                let place = min(max(move.position - 1, next), now.count)
                now.insert(move.id, at: place)
                next = place + 1
            }
            isRearranged = now != old
        }

        /// The place that was replaced: of every list the call gave one, though the number may be the same again, as only all of
        /// them together put the old order back.
        func replaced(_ id: UUID) -> Int? { isRearranged && asked.contains { $0.id == id } ? place(of: id) : nil }
    }

    private func orders(_ known: Known) throws -> [ClaudeListFields.Kind: Order] {
        [.group: Order(try groups().map(\.id).filter(known.groups.contains)), .filter: Order(try visibleFilters(known).map(\.id)),
         .switchboard: Order(try visibleBoards().map(\.id))]
    }

    private func arrange(_ kind: ClaudeListFields.Kind, _ call: inout Saving) {
        call.orders[kind]?.arrange()
        guard let order = call.orders[kind], order.isRearranged else { return }
        let ids = order.now.filter { !order.hidden.contains($0) }
        switch kind {
        case .group: number((try? groups()) ?? [], as: ids, \.sortOrder) { $0.touch() }
        case .filter: number((try? filters()) ?? [], as: ids, \.sortOrder) { $0.touch() }
        case .switchboard: number((try? Flipboard.switchboards(in: context)) ?? [], as: ids, \.sortOrder) { $0.touch() }
        case .label: break
        }
    }

    /// Writes an order as the sidebar and the Flipboard write one after a drag: each list numbered by its place, and only those whose
    /// number is new written to. A list Claude doesn't see stays where it is, and those it sees change places round it.
    private func number<List: SharedIDModel>(_ all: [List], as ids: [UUID], _ order: ReferenceWritableKeyPath<List, Int>,
                                             touch: (List) -> Void) {
        let lists = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), seen = Set(ids)
        var next = ids.compactMap { lists[$0] }.makeIterator()
        let arranged = all.map { seen.contains($0.id) ? next.next() ?? $0 : $0 }
        for (index, list) in arranged.enumerated() where list[keyPath: order] != index {
            list[keyPath: order] = index
            touch(list)
        }
        try? context.save()
    }

    // MARK: Answers

    /// What became of a list, then the list as it is now, in save_lists' own fields.
    private func outcome(_ saved: Saved, _ call: Saving) throws -> Outcome {
        var previous = saved.previous, settings = try saved.asNew ?? settings(of: saved.kind, saved.id)
        if let order = call.orders[saved.kind] {
            settings["position"] = order.now.firstIndex(of: saved.id).map { .int($0 + 1) }
            previous["position"] = order.replaced(saved.id).map(ClaudeAnswer.int)
        }
        let result = saved.isNew ? "made" : previous.isEmpty ? "unchanged" : "changed"
        var row: ClaudeAnswer.Fields = ["result": .string(result), "kind": .string(saved.kind.rawValue)]
        row.add(settings)
        row["id"] = .string(saved.id.uuidString)
        if !saved.isNew, !previous.isEmpty { row["previous"] = .object(previous) }
        return Outcome(row: row, written: result == "unchanged" ? [] : [saved.id])
    }

    private func settings(of kind: ClaudeListFields.Kind, _ id: UUID) throws -> ClaudeAnswer.Fields {
        switch kind {
        case .group: try groups().first { $0.id == id }.map { Self.settings(name: $0.name, color: $0.colorHex) } ?? [:]
        case .label: try labels().first { $0.id == id }.map { Self.settings(name: $0.name, color: $0.colorHex) } ?? [:]
        case .filter: try filters().first { $0.id == id }.map { Self.settings(name: $0.name, query: $0.query, color: $0.colorHex) } ?? [:]
        case .switchboard: try Flipboard.switchboards(in: context).first { $0.id == id }.map(settings) ?? [:]
        }
    }

    private static func settings(name: String, query: String? = nil, color: String) -> ClaudeAnswer.Fields {
        var fields: ClaudeAnswer.Fields = ["name": .string(name)]
        fields["query"] = query.map(ClaudeAnswer.string)
        fields["color"] = .string(colorName(color))
        return fields
    }

    // MARK: Colors

    /// The hex of a color of the app's palette by its name, or of the one nearest a hex.
    static func colorHex(_ given: String) throws -> String {
        let name = given.lowercased() == "grey" ? "gray" : given.lowercased()
        if let color = Color.palette.first(where: { $0.name.lowercased() == name }) { return color.hex }
        guard let wanted = rgb(given) else {
            throw ToolError("color is one of \(ClaudeTools.colors.joined(separator: ", ")), or a hex color such as \"#5E81F4\".")
        }
        func distance(_ hex: String) -> Int { zip(rgb(hex) ?? [], wanted).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } }
        return Color.palette.min { distance($0.hex) < distance($1.hex) }?.hex ?? given
    }

    private static func rgb(_ hex: String) -> [Int]? {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = Int(digits, radix: 16) else { return nil }
        return [value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF]
    }

    /// "blue"; one not of the palette (from an older build, or another app) by its hex.
    static func colorName(_ hex: String) -> String {
        Color.palette.first { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }?.name.lowercased() ?? hex
    }

    /// After all there are. (Their number, which the editors take, is a place among them once one was deleted.)
    private static func last(_ orders: [Int]) -> Int { (orders.max() ?? -1) + 1 }

    // MARK: Groups

    private func saveGroup(_ fields: ClaudeListFields, _ call: inout Saving) throws -> Saved {
        let all = try groups()
        if let name = fields.name {
            guard !SharedTasksGroup.isNamed(name) else {
                throw ToolError("Shared Tasks is HITList's own place for the tasks other people see: no Group can have its name, and "
                    + "nothing here changes it.")
            }
            guard !InboxGroup.isNamed(name, groups: []) else {
                throw ToolError("The Inbox is not a Group: it holds the tasks that are in none, and no Group can have its name.")
            }
        }
        let names = all.map { ($0.id, $0.name, call.known.groups.contains($0.id)) }
        guard let id = fields.id else {
            // Colored as the editor colors a new one, by how many there are.
            let name = fields.name ?? "", palette = HITColorDots.defaultPalette, count = call.orders[.group]?.now.count ?? 0
            let color = try fields.color.map(Self.colorHex) ?? palette[count % palette.count].hex
            if let hidden = all.first(where: { !call.known.groups.contains($0.id) && Self.isSameName($0.name, name) }) {
                call.known.groups.insert(hidden.id)
                return Saved(kind: .group, id: hidden.id, isNew: true, asNew: Self.settings(name: name, color: color))
            }
            try checkName(name, .group, among: names, editing: nil, opened: nil)
            let group = Project(name: name, colorHex: color, sortOrder: Self.last(all.map(\.sortOrder)))
            context.insert(group)
            try context.save()
            call.known.groups.insert(group.id)
            return Saved(kind: .group, id: group.id, isNew: true)
        }
        guard call.known.groups.contains(id), let group = all.first(where: { $0.id == id }) else { throw ToolError.noList(.group) }
        if let name = fields.name { try checkName(name, .group, among: names, editing: id, opened: group.name) }
        let color = try fields.color.map(Self.colorHex)
        var saved = Saved(kind: .group, id: id)
        if let name = fields.name, name != group.name { saved.previous["name"] = .string(group.name); group.name = name }
        if let color, color != group.colorHex { saved.previous["color"] = .string(Self.colorName(group.colorHex)); group.colorHex = color }
        if !saved.previous.isEmpty { group.touch(); try context.save() }
        return saved
    }

    // MARK: Labels

    /// Neither the Flipboard's own label nor one the rule goes by.
    private func checkIsTheirs(_ name: String, id: UUID? = nil) throws {
        guard id != Flipboard.labelID, !FlipboardSwitch.hasLabel([name]) else {
            throw ToolError("The label @\(Flipboard.labelName) is the Flipboard's own, and can't be made, changed or deleted.")
        }
        guard !rule.goesBy(label: name) else {
            throw ToolError("HITList goes by the label @\(name) in choosing what Claude sees, so only the user can make, change or delete it.")
        }
    }

    private func saveLabel(_ fields: ClaudeListFields, _ call: inout Saving) throws -> Saved {
        let all = try labels()
        // As the label editor has it: one word, hyphens for spaces.
        var named = fields.name
        while named?.hasPrefix("@") == true { named?.removeFirst() }
        let new = named?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        guard new?.isEmpty != true else { throw ToolError("A label needs a name.") }
        if let new { try checkIsTheirs(new) }
        let names = all.map { ($0.id, $0.name, call.known.labels.contains($0.id)) }
        guard let id = fields.id else {
            let name = new ?? ""
            let label = TaskLabel(name: name)
            if let color = try fields.color.map(Self.colorHex) { label.colorHex = color }
            if let hidden = all.first(where: { !call.known.labels.contains($0.id) && Self.isSameName($0.name, name) }) {
                call.known.labels.insert(hidden.id)
                return Saved(kind: .label, id: hidden.id, isNew: true, asNew: Self.settings(name: name, color: label.colorHex))
            }
            try checkName(name, .label, among: names, editing: nil, opened: nil)
            context.insert(label)
            try context.save()
            call.known.labels.insert(label.id)
            return Saved(kind: .label, id: label.id, isNew: true)
        }
        guard call.known.labels.contains(id), let label = all.first(where: { $0.id == id }) else { throw ToolError.noList(.label) }
        try checkIsTheirs(label.name, id: label.id)
        if let new { try checkName(new, .label, among: names, editing: id, opened: label.name) }
        let color = try fields.color.map(Self.colorHex)
        var saved = Saved(kind: .label, id: id)
        if let new, new != label.name { saved.previous["name"] = .string(label.name); label.name = new }
        if let color, color != label.colorHex { saved.previous["color"] = .string(Self.colorName(label.colorHex)); label.colorHex = color }
        if !saved.previous.isEmpty { label.touch(); try context.save() }
        return saved
    }

    // MARK: Filters

    private func saveFilter(_ fields: ClaudeListFields, _ known: Known) throws -> Saved {
        // One that speaks of something hidden is not there for Claude; nor is its name taken, as two may share one.
        let all = try visibleFilters(known), names = all.map { ($0.id, $0.name, true) }
        let query = try fields.query.map { text -> String in
            _ = try self.query(text)
            return text
        }
        let color = try fields.color.map(Self.colorHex)
        guard let id = fields.id else {
            let name = fields.name ?? ""
            try checkName(name, .filter, among: names, editing: nil, opened: nil)
            let filter = SavedFilter(name: name, query: query ?? "", sortOrder: Self.last(try filters().map(\.sortOrder)))
            if let color { filter.colorHex = color }
            context.insert(filter)
            try context.save()
            return Saved(kind: .filter, id: filter.id, isNew: true)
        }
        guard let filter = all.first(where: { $0.id == id }) else { throw ToolError.noList(.filter) }
        if let name = fields.name { try checkName(name, .filter, among: names, editing: id, opened: filter.name) }
        var saved = Saved(kind: .filter, id: id)
        if let name = fields.name, name != filter.name { saved.previous["name"] = .string(filter.name); filter.name = name }
        if let query, query != filter.query { saved.previous["query"] = .string(filter.query); filter.query = query }
        if let color, color != filter.colorHex { saved.previous["color"] = .string(Self.colorName(filter.colorHex)); filter.colorHex = color }
        if !saved.previous.isEmpty { filter.touch(); try context.save() }
        return saved
    }

    // MARK: Switchboards

    /// What a Switchboard is set to, in save_lists' own fields.
    func settings(of board: Switchboard) -> ClaudeAnswer.Fields {
        var fields: ClaudeAnswer.Fields = ["name": .string(board.name), "cadence": .string(board.cadenceValue.rawValue)]
        fields["reset_time"] = .string(Self.clock(board.resetMinutes))
        if board.cadenceValue == .weekly {
            fields["reset_day"] = .string(RepeatWords.weekdays[board.resetWeekdayValue(weekStart: weekStart) - 1].lowercased())
        }
        return fields
    }

    private static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    private func saveBoard(_ fields: ClaudeListFields) throws -> Saved {
        let all = try visibleBoards(), names = all.map { ($0.id, $0.name, true) }
        let time = try fields.resetTime.map { words -> Int in
            guard let time = PickerTime.parse(words) else {
                throw ToolError("reset_time is a time such as \"04:00\", not \"\(ClaudeArguments.shown(words))\".")
            }
            return time.hour * 60 + time.minute
        }
        let board = try fields.id.map { id -> Switchboard in
            guard let board = all.first(where: { $0.id == id }) else { throw ToolError.noList(.switchboard) }
            return board
        }
        let cadence = fields.cadence ?? board?.cadenceValue ?? .daily
        guard fields.resetDay == nil || cadence == .weekly else {
            throw ToolError("reset_day is for a Switchboard with the cadence weekly.")
        }
        if let name = fields.name { try checkName(name, .switchboard, among: names, editing: board?.id, opened: board?.name) }
        guard let board else {
            let name = fields.name ?? ""
            let made = try Flipboard.createSwitchboard(name: name, cadence: cadence,
                                                       resetMinutes: time ?? SwitchboardSchedule.defaultResetMinutes,
                                                       resetWeekday: fields.resetDay ?? 0, in: context)
            return Saved(kind: .switchboard, id: made.id, isNew: true)
        }
        let before = settings(of: board)
        Flipboard.update(board, name: fields.name ?? board.name, cadence: cadence, resetMinutes: time ?? board.resetMinutes,
                         resetWeekday: fields.resetDay ?? board.resetWeekday, overdueBecomesTask: board.overdueBecomesTask,
                         in: context, now: now)
        let after = settings(of: board)
        var saved = Saved(kind: .switchboard, id: board.id)
        for field in before.all where after[field.name] != field.value { saved.previous[field.name] = field.value }
        return saved
    }

    // MARK: Deleting

    /// At most this many ids of the tasks a deleted list had: enough to put them into another.
    private static let mostTaskIDs = 200

    /// The list as it was, in save_lists' own fields, and the tasks it had: enough to make it again.
    private func delete(_ kind: ClaudeListFields.Kind, _ id: UUID, _ known: Known, position: Int?) throws -> ClaudeAnswer.Fields {
        var row: ClaudeAnswer.Fields
        switch kind {
        case .group:
            guard known.groups.contains(id), let group = try groups().first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            row = Self.settings(name: group.name, color: group.colorHex)
            row["position"] = position.map(ClaudeAnswer.int)
            row.add(told(group.tasks, as: "tasks_now_in_the_inbox"))
            context.delete(group)
            try context.save()
        case .label:
            guard known.labels.contains(id), let label = try labels().first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            try checkIsTheirs(label.name, id: label.id)
            row = Self.settings(name: label.name, color: label.colorHex)
            row.add(told(label.tasks, as: "tasks_it_came_off"))
            context.delete(label)
            try context.save()
        case .filter:
            guard let filter = try visibleFilters(known).first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            row = Self.settings(name: filter.name, query: filter.query, color: filter.colorHex)
            row["position"] = position.map(ClaudeAnswer.int)
            context.delete(filter)
            try context.save()
        case .switchboard:
            guard let board = try visibleBoards().first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            row = settings(of: board)
            row["position"] = position.map(ClaudeAnswer.int)
            row.add(told(board.switches, as: "switches_still_on_the_flipboard"))
            Flipboard.deleteSwitchboard(board, deletingSwitches: false, in: context, now: now)
        }
        return row
    }

    /// How many tasks a list had, of those Claude sees, and the ids of the open ones: with them it can be made again.
    private func told(_ tasks: [TaskItem]?, as name: String) -> ClaudeAnswer.Fields {
        let tasks = (tasks ?? []).filter { !$0.isSubtask && isVisible($0) }, open = tasks.filter { !$0.isCompleted }
        var count: ClaudeAnswer.Fields = ["open": .int(open.count)]
        if tasks.count > open.count { count["completed"] = .int(tasks.count - open.count) }
        var fields: ClaudeAnswer.Fields = [name: .object(count)]
        if !open.isEmpty { fields["open_task_ids"] = .array(open.prefix(Self.mostTaskIDs).map { .string($0.id.uuidString) }) }
        return fields
    }
}
