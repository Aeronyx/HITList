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
        // What is made on the way holds nothing, and is one Claude may know of.
        var known = try known()
        return batch(ClaudeTools.saveLists, items, done: "saved", rows: "items") { item in
            let fields = try ClaudeListFields(item, deleting: false)
            // A new place for one renumbers the others.
            switch fields.kind {
            case .group: return try asOfThen(groups()) { try saveGroup(fields, &known) }
            case .label: return try asOfThen(labels()) { try saveLabel(fields, &known) }
            case .filter: return try asOfThen(filters()) { try saveFilter(fields, known) }
            case .switchboard: return try asOfThen(Flipboard.switchboards(in: context)) { try saveBoard(fields) }
            }
        }
    }

    func deleteLists(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        try askMayOrganize()
        let items = try listItems(arguments, of: ClaudeTools.deleteLists)
        let known = try known()
        var call = Deleting(known: known, filters: try visibleFilters(known))
        // Why one is still in the app, for the person's own log.
        return batch(ClaudeTools.deleteLists, items, done: "deleted", rows: "items",
                     logged: { call.stayed > 0 ? ["stayedForHiddenTasks": String(call.stayed)] : [:] }) { item in
            let fields = try ClaudeListFields(item, deleting: true)
            guard let id = fields.id else { throw ToolError.noList(fields.kind) }
            var row = try delete(fields.kind, id, &call)
            row["id"] = .string(id.uuidString)
            return Outcome(row: row, written: [id])
        }
    }

    /// What is still there for Claude in a call of delete_lists.
    private struct Deleting {
        var known: Known
        /// Settled as the call begins. A Group that stays for its hidden tasks is one Claude doesn't see from then on, and a filter that
        /// names such a one is out of its sight too: "delete the Group and its filter" did half, and gave away why.
        var filters: [SavedFilter]
        /// How many stay for the tasks in them that Claude doesn't see.
        var stayed = 0
    }

    private func listItems(_ arguments: [String: JSONValue], of tool: String) throws -> [JSONValue] {
        let given = try ClaudeArguments.given(arguments, to: tool)
        let items = try ClaudeArguments.items(given["items"], of: tool, "items", "items")
        guard !items.isEmpty else { throw ToolError("\(tool) needs at least one item.") }
        return items
    }

    // MARK: Names

    /// Refuses a name another one of the kind has, as the app's editors do. One that only hidden tasks are in is not named.
    private func checkName(_ name: String, _ kind: ClaudeListFields.Kind, among others: [(id: UUID, name: String, isSeen: Bool)], editing id: UUID?, opened: String?) throws {
        guard EditorNames.isTaken(name, among: others.map { ($0.id, $0.name) }, editing: id, opened: opened) else { return }
        let key = Deduplicator.nameKey(name)
        guard others.contains(where: { $0.id != id && $0.isSeen && Deduplicator.nameKey($0.name) == key }) else {
            throw ToolError("“\(name)” can't be the name of this \(kind.word). Choose another.")
        }
        throw ToolError(EditorNames.takenLine(kind.word, name) + " get_overview has its id, to change that one.")
    }

    // MARK: Answers

    /// What became of a list, then the list as it is now, in save_lists' own fields.
    private func outcome(_ result: String, _ kind: ClaudeListFields.Kind, _ id: UUID, _ settings: ClaudeAnswer.Fields, previous: ClaudeAnswer.Fields = [:]) -> Outcome {
        var row: ClaudeAnswer.Fields = ["result": .string(result), "kind": .string(kind.rawValue)]
        row.add(settings)
        row["id"] = .string(id.uuidString)
        if !previous.isEmpty { row["previous"] = .object(previous) }
        return Outcome(row: row, written: result == "unchanged" ? [] : [id])
    }

    private func changed(_ kind: ClaudeListFields.Kind, _ id: UUID, _ settings: ClaudeAnswer.Fields, previous: ClaudeAnswer.Fields) -> Outcome {
        outcome(previous.isEmpty ? "unchanged" : "changed", kind, id, settings, previous: previous)
    }

    private static func settings(name: String, query: String? = nil, color: String, position: Int? = nil) -> ClaudeAnswer.Fields {
        var fields: ClaudeAnswer.Fields = ["name": .string(name)]
        fields["query"] = query.map(ClaudeAnswer.string)
        fields["color"] = .string(colorName(color))
        fields["position"] = position.map(ClaudeAnswer.int)
        return fields
    }

    /// Its place among those Claude sees, 1 for the first.
    private static func place<List: SharedIDModel>(of list: List, in all: [List], isSeen: (List) -> Bool) -> Int? {
        all.filter { isSeen($0) || $0.id == list.id }.firstIndex { $0.id == list.id }.map { $0 + 1 }
    }

    // MARK: Colors

    /// The hex of a color of the app's palette by its name, or of the one nearest a hex.
    static func colorHex(_ given: String) throws -> String {
        let name = given.lowercased() == "grey" ? "gray" : given.lowercased()
        if let color = Color.palette.first(where: { $0.name.lowercased() == name }) { return color.hex }
        guard let wanted = rgb(given) else {
            throw ToolError("color is \(ClaudeTools.colors.dropLast().joined(separator: ", ")) or \(ClaudeTools.colors.last ?? ""), or a hex color such as \"#5E81F4\".")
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

    // MARK: Places

    /// Where in `all` the item at `index` goes to be at `position` (1 for the first) among those Claude sees: before the one
    /// that is there now, or after the last. As `move(fromOffsets:toOffset:)` counts; nil when it is there already.
    private static func destination(of index: Int, to position: Int, isSeen: [Bool]) -> Int? {
        let others = isSeen.indices.filter { isSeen[$0] && $0 != index }
        let before = others.filter { $0 < index }.count
        let place = min(position - 1, others.count)
        guard place != before else { return nil }
        return place < others.count ? others[place] : (others.last ?? index) + 1
    }

    /// After all there are. (Their number, which the editors take, is a place among them once one was deleted.)
    private static func last(_ orders: [Int]) -> Int { (orders.max() ?? -1) + 1 }

    /// 1 for the first of those Claude sees.
    private static func position(of index: Int, isSeen: [Bool]) -> Int { isSeen.prefix(index).filter { $0 }.count + 1 }

    // MARK: Groups

    private func saveGroup(_ fields: ClaudeListFields, _ known: inout Known) throws -> Outcome {
        let all = try groups()
        if let name = fields.name {
            guard !SharedTasksGroup.isNamed(name) else { throw ToolError("Shared Tasks is HITList's own place for the tasks other people see: no Group can have its name, and nothing here changes it.") }
            guard !InboxGroup.isNamed(name, groups: []) else { throw ToolError("The Inbox is not a Group: it holds the tasks that are in none, and no Group can have its name.") }
        }
        let names = all.map { ($0.id, $0.name, known.groups.contains($0.id)) }
        guard let id = fields.id else {
            let name = fields.name ?? ""
            let palette = HITColorDots.defaultPalette, count = known.groups.count
            let color = try fields.color.map(Self.colorHex) ?? palette[count % palette.count].hex
            // Told as a new one is: whether there was one with only hidden tasks in it is not said (`unseenNames`).
            if let hidden = all.first(where: { Deduplicator.nameKey($0.name) == Deduplicator.nameKey(name) && !known.groups.contains($0.id) }) {
                return outcome("made", .group, hidden.id, Self.settings(name: name, color: color, position: min(fields.position ?? count + 1, count + 1)))
            }
            try checkName(name, .group, among: names, editing: nil, opened: nil)
            let group = Project(name: name, colorHex: color, sortOrder: Self.last(all.map(\.sortOrder)))
            context.insert(group)
            known.groups.insert(group.id)
            if let position = fields.position { try place(group, at: position, known) }
            return outcome("made", .group, group.id, try settings(of: group, known))
        }
        guard known.groups.contains(id), let group = all.first(where: { $0.id == id }) else { throw ToolError.noList(.group) }
        try checkIsAsItWas([group])
        if let name = fields.name { try checkName(name, .group, among: names, editing: id, opened: group.name) }
        let color = try fields.color.map(Self.colorHex)
        var previous: ClaudeAnswer.Fields = [:]
        if let name = fields.name, name != group.name { previous["name"] = .string(group.name); group.name = name }
        if let color, color != group.colorHex { previous["color"] = .string(Self.colorName(group.colorHex)); group.colorHex = color }
        if !previous.isEmpty { group.touch() }
        if let position = fields.position, let was = try place(group, at: position, known) { previous["position"] = .int(was) }
        return changed(.group, id, try settings(of: group, known), previous: previous)
    }

    private func settings(of group: Project, _ known: Known) throws -> ClaudeAnswer.Fields {
        Self.settings(name: group.name, color: group.colorHex, position: Self.place(of: group, in: try groups()) { known.groups.contains($0.id) })
    }

    /// The place it had; nil when it is there already.
    @discardableResult
    private func place(_ group: Project, at position: Int, _ known: Known) throws -> Int? {
        let all = try groups(), isSeen = all.map { known.groups.contains($0.id) }
        guard let index = all.firstIndex(where: { $0.id == group.id }), let to = Self.destination(of: index, to: position, isSeen: isSeen) else { return nil }
        GroupReorder.move(all, from: IndexSet(integer: index), to: to)
        return Self.position(of: index, isSeen: isSeen)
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

    private func saveLabel(_ fields: ClaudeListFields, _ known: inout Known) throws -> Outcome {
        let all = try labels()
        // As the label editor has it: one word, hyphens for spaces.
        var named = fields.name
        while named?.hasPrefix("@") == true { named?.removeFirst() }
        let new = named?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        guard new?.isEmpty != true else { throw ToolError("A label needs a name.") }
        if let new { try checkIsTheirs(new) }
        let names = all.map { ($0.id, $0.name, known.labels.contains($0.id)) }
        guard let id = fields.id else {
            let name = new ?? ""
            let label = TaskLabel(name: name)
            if let color = try fields.color.map(Self.colorHex) { label.colorHex = color }
            let made = Self.settings(name: name, color: label.colorHex)
            if let hidden = all.first(where: { Deduplicator.nameKey($0.name) == Deduplicator.nameKey(name) && !known.labels.contains($0.id) }) {
                return outcome("made", .label, hidden.id, made)
            }
            try checkName(name, .label, among: names, editing: nil, opened: nil)
            context.insert(label)
            known.labels.insert(label.id)
            return outcome("made", .label, label.id, made)
        }
        guard known.labels.contains(id), let label = all.first(where: { $0.id == id }) else { throw ToolError.noList(.label) }
        try checkIsTheirs(label.name, id: label.id)
        try checkIsAsItWas([label])
        if let new { try checkName(new, .label, among: names, editing: id, opened: label.name) }
        let color = try fields.color.map(Self.colorHex)
        var previous: ClaudeAnswer.Fields = [:]
        if let new, new != label.name { previous["name"] = .string(label.name); label.name = new }
        if let color, color != label.colorHex { previous["color"] = .string(Self.colorName(label.colorHex)); label.colorHex = color }
        if !previous.isEmpty { label.touch() }
        return changed(.label, id, Self.settings(name: label.name, color: label.colorHex), previous: previous)
    }

    // MARK: Filters

    private func saveFilter(_ fields: ClaudeListFields, _ known: Known) throws -> Outcome {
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
            if let position = fields.position { try place(filter, at: position, known) }
            return outcome("made", .filter, filter.id, try settings(of: filter, known))
        }
        guard let filter = all.first(where: { $0.id == id }) else { throw ToolError.noList(.filter) }
        try checkIsAsItWas([filter])
        if let name = fields.name { try checkName(name, .filter, among: names, editing: id, opened: filter.name) }
        var previous: ClaudeAnswer.Fields = [:]
        if let name = fields.name, name != filter.name { previous["name"] = .string(filter.name); filter.name = name }
        if let query, query != filter.query { previous["query"] = .string(filter.query); filter.query = query }
        if let color, color != filter.colorHex { previous["color"] = .string(Self.colorName(filter.colorHex)); filter.colorHex = color }
        if !previous.isEmpty { filter.touch() }
        if let position = fields.position, let was = try place(filter, at: position, known) { previous["position"] = .int(was) }
        return changed(.filter, id, try settings(of: filter, known), previous: previous)
    }

    private func settings(of filter: SavedFilter, _ known: Known) throws -> ClaudeAnswer.Fields {
        let visible = Set(try visibleFilters(known).map(\.id))
        return Self.settings(name: filter.name, query: filter.query, color: filter.colorHex, position: Self.place(of: filter, in: try filters()) { visible.contains($0.id) })
    }

    @discardableResult
    private func place(_ filter: SavedFilter, at position: Int, _ known: Known) throws -> Int? {
        var all = try filters()
        let visible = Set(try visibleFilters(known).map(\.id)).union([filter.id]), isSeen = all.map { visible.contains($0.id) }
        guard let index = all.firstIndex(where: { $0.id == filter.id }), let to = Self.destination(of: index, to: position, isSeen: isSeen) else { return nil }
        all.move(fromOffsets: IndexSet(integer: index), toOffset: to)
        // The sidebar's own way with a filter dragged to a new place.
        for (order, item) in all.enumerated() where item.sortOrder != order {
            item.sortOrder = order
            item.touch()
        }
        return Self.position(of: index, isSeen: isSeen)
    }

    // MARK: Switchboards

    /// What a Switchboard is set to, in save_lists' own fields.
    func settings(of board: Switchboard) -> ClaudeAnswer.Fields {
        var fields: ClaudeAnswer.Fields = ["name": .string(board.name), "cadence": .string(board.cadenceValue.rawValue), "reset_time": .string(Self.clock(board.resetMinutes))]
        if board.cadenceValue == .weekly { fields["reset_day"] = .string(RepeatWords.weekdays[board.resetWeekdayValue(weekStart: weekStart) - 1].lowercased()) }
        return fields
    }

    private static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    private func saveBoard(_ fields: ClaudeListFields) throws -> Outcome {
        let all = try visibleBoards(), names = all.map { ($0.id, $0.name, true) }
        let time = try fields.resetTime.map { words -> Int in
            guard let time = PickerTime.parse(words) else { throw ToolError("reset_time is a time such as \"04:00\", not \"\(ClaudeArguments.shown(words))\".") }
            return time.hour * 60 + time.minute
        }
        let board = try fields.id.map { id -> Switchboard in
            guard let board = all.first(where: { $0.id == id }) else { throw ToolError.noList(.switchboard) }
            try checkIsAsItWas([board])
            return board
        }
        let cadence = fields.cadence ?? board?.cadenceValue ?? .daily
        guard fields.resetDay == nil || cadence == .weekly else { throw ToolError("reset_day is for a Switchboard with the cadence weekly.") }
        if let name = fields.name { try checkName(name, .switchboard, among: names, editing: board?.id, opened: board?.name) }
        guard let board else {
            let name = fields.name ?? ""
            let made = try Flipboard.createSwitchboard(name: name, cadence: cadence, resetMinutes: time ?? SwitchboardSchedule.defaultResetMinutes,
                                                       resetWeekday: fields.resetDay ?? 0, in: context)
            if let position = fields.position { try place(made, at: position) }
            return outcome("made", .switchboard, made.id, try settingsAndPlace(of: made))
        }
        let before = settings(of: board)
        // The card's Save dates the board anew whatever was changed; and the day it has already, given again, would no longer follow
        // the start of the week.
        let day = fields.resetDay.flatMap { $0 == board.resetWeekdayValue(weekStart: weekStart) && board.cadenceValue == .weekly ? nil : $0 } ?? board.resetWeekday
        if (fields.name ?? board.name) != board.name || cadence != board.cadenceValue || (time ?? board.resetMinutes) != board.resetMinutes || day != board.resetWeekday {
            Flipboard.update(board, name: fields.name ?? board.name, cadence: cadence, resetMinutes: time ?? board.resetMinutes,
                             resetWeekday: day, overdueBecomesTask: board.overdueBecomesTask, in: context, now: now)
        }
        let after = settings(of: board)
        var previous: ClaudeAnswer.Fields = [:]
        for field in before.all where after[field.name] != field.value { previous[field.name] = field.value }
        if let position = fields.position, let was = try place(board, at: position) { previous["position"] = .int(was) }
        return changed(.switchboard, board.id, try settingsAndPlace(of: board), previous: previous)
    }

    private func settingsAndPlace(of board: Switchboard) throws -> ClaudeAnswer.Fields {
        var fields = settings(of: board)
        fields["position"] = Self.place(of: board, in: try visibleBoards()) { _ in true }.map(ClaudeAnswer.int)
        return fields
    }

    @discardableResult
    private func place(_ board: Switchboard, at position: Int) throws -> Int? {
        let all = try Flipboard.switchboards(in: context), isSeen = all.map { $0.id == board.id || self.isSeen($0.switches) }
        guard let index = all.firstIndex(where: { $0.id == board.id }), let to = Self.destination(of: index, to: position, isSeen: isSeen) else { return nil }
        Flipboard.moveSwitchboard(board, by: (to > index ? to - 1 : to) - index, in: context)
        return Self.position(of: index, isSeen: isSeen)
    }

    // MARK: Deleting

    /// At most this many ids of the tasks a deleted list had: enough to put them into another.
    private static let mostTaskIDs = 200

    /// A list that also holds tasks Claude doesn't see stays for those: gone, it would change them, and as nobody could tell Claude of
    /// them, nobody could put them back (the review of round 42: a Group with one task for Claude and ninety-nine others took all of
    /// them to the Inbox, for good). Claude's own leave it, and from then on it is one of which Claude sees no task, and knows nothing:
    /// all as if there were none but its own.
    private func delete(_ kind: ClaudeListFields.Kind, _ id: UUID, _ call: inout Deleting) throws -> ClaudeAnswer.Fields {
        var row: ClaudeAnswer.Fields = ["result": "deleted", "kind": .string(kind.rawValue)]
        switch kind {
        case .group:
            guard call.known.groups.contains(id), let group = try groups().first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            let tasks = group.tasks ?? []
            try checkIsAsItWas([group], tasks)
            row["name"] = .string(group.name)
            row["color"] = .string(Self.colorName(group.colorHex))
            row.add(told(tasks, as: "tasks_now_in_the_inbox"))
            // A hidden sub-task goes with its task.
            if holdsHidden(tasks.filter { $0.parent == nil }) {
                for task in tasks where isVisible(task.parent ?? task) {
                    task.project = nil
                    task.touch()
                }
                call.stayed += 1
            } else {
                context.delete(group)
            }
            call.known.groups.remove(id)
        case .label:
            guard call.known.labels.contains(id), let label = try labels().first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            try checkIsTheirs(label.name, id: label.id)
            let tasks = label.tasks ?? []
            try checkIsAsItWas([label], tasks)
            row["name"] = .string(label.name)
            row["color"] = .string(Self.colorName(label.colorHex))
            row.add(told(tasks, as: "tasks_it_came_off"))
            if holdsHidden(tasks) {
                for task in tasks where isVisible(task) {
                    task.labels = (task.labels ?? []).filter { $0.persistentModelID != label.persistentModelID }
                    task.touch()
                }
                call.stayed += 1
            } else {
                context.delete(label)
            }
            call.known.labels.remove(id)
        case .filter:
            guard let filter = call.filters.first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            try checkIsAsItWas([filter])
            call.filters.removeAll { $0.id == id }
            row["name"] = .string(filter.name)
            row["query"] = .string(filter.query)
            row["color"] = .string(Self.colorName(filter.colorHex))
            context.delete(filter)
        case .switchboard:
            guard let board = try visibleBoards().first(where: { $0.id == id }) else { throw ToolError.noList(kind) }
            let switches = board.switches ?? []
            try checkIsAsItWas([board], switches)
            row.add(settings(of: board))
            row.add(told(switches, as: "switches_still_on_the_flipboard"))
            if holdsHidden(switches) {
                for task in switches where isVisible(task) { Flipboard.move(task, to: nil, in: context, now: now, save: false) }
                call.stayed += 1
            } else {
                Flipboard.deleteSwitchboard(board, deletingSwitches: false, in: context, now: now)
            }
        }
        return row
    }

    private func holdsHidden(_ tasks: [TaskItem]) -> Bool { tasks.contains { !isVisible($0) } }

    /// The same for a list and what is in it, of which only what Claude sees is spoken of.
    private func checkIsAsItWas<List: SharedIDModel>(_ list: [List], _ tasks: [TaskItem]) throws {
        guard hasWaited else { return }
        try checkIsAsItWas(list)
        try checkIsAsItWas(tasks.filter(isVisible))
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
