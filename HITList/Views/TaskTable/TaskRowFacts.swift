#if os(macOS)
import AppKit
import SwiftUI
import HITListCore

/// What a list says of its rows besides their tasks: of all of them, or of a section's.
struct TaskRowStyle: Equatable {
    var showsProject = true
    var hidesDay = false
    var compact = false
    var now = Date()

    /// The hour changes what a row says, never how tall it is.
    func isAsTall(as other: TaskRowStyle) -> Bool {
        (showsProject, hidesDay, compact) == (other.showsProject, other.hidesDay, other.compact)
    }
}

/// What a task's row says, as plain values: `TaskRow` puts it together as views, `TaskRowPicture` as ink, `TaskRowHeight` measures it.
/// The three agree or a test fails (`TaskRowPictureTests`).
struct TaskRowFacts: Equatable {
    /// A small thing on the row's second line (`MetaItem`).
    struct Item: Equatable {
        var text: String?
        var symbol: SymbolInk.Look?
        var color: Color
        /// Room for something else than words: the faces of whom a shared task is shared with.
        var room: CGFloat = 0
    }

    let title: String
    let isChecked: Bool
    let checkColor: Color
    /// The description's first line.
    let notes: String?
    /// The date, the reminder, the checklist and the labels, in that order.
    let items: [Item]
    /// The same with one label and how many more, for a line too narrow for them all; nil with one label or none.
    let fewer: [Item]?
    /// The Group at the line's end.
    let group: Item?

    @MainActor init(_ task: TaskItem, _ style: TaskRowStyle) {
        let isSwitch = TaskRow.showsSwitch(task, now: style.now, completing: false)
        title = task.title
        isChecked = task.isCompleted
        checkColor = isChecked ? Theme.secondaryText : task.priorityValue.color
        notes = TaskNotes.firstLine(of: task.notes)
        var first: [Item] = []
        if isSwitch {
            first.append(Item(symbol: .small("switch.2"), color: isChecked ? Theme.secondaryText : HITColor.dueToday))
        } else if let due = task.dueDate {
            let color = isChecked ? Theme.secondaryText : HITColor.due(due, hasTime: task.hasDueTime, now: style.now), repeats = task.recurrence != nil
            if !style.hidesDay {
                first.append(Item(text: DueFormatter.text(for: due, hasTime: task.hasDueTime, now: style.now), symbol: .small(repeats ? "repeat" : "calendar"), color: color))
            } else if task.hasDueTime {
                first.append(Item(text: DueFormatter.timeText(for: due), symbol: .small(repeats ? "repeat" : "clock"), color: color))
            } else if repeats {
                first.append(Item(symbol: .small("repeat"), color: color))
            }
        }
        if let reminder = TaskRow.reminderText(for: task, now: style.now) { first.append(Item(text: reminder, symbol: .small("bell"), color: Theme.secondaryText)) }
        if let checklist = TaskRow.checklistText(for: task) { first.append(Item(text: checklist, symbol: .small("checklist"), color: Theme.secondaryText)) }
        let labels = task.labelList, words = labels.map(Self.item)
        items = first + words
        let one = labels.firstIndex { HiddenFromClaude.shared.hides($0.name) } ?? 0
        fewer = labels.count > 1 ? first + [words[one], Item(text: "+\(labels.count - 1)", color: Theme.secondaryText)] : nil
        group = style.showsProject ? task.project.map { Item(text: $0.name, symbol: .dot, color: Color(itemHex: $0.colorHex)) } : nil
    }

    /// A shared task's row, for its measures alone: with its faces it is always the live one.
    @MainActor init(_ row: SharedRow, _ style: TaskRowStyle) {
        let task = row.task
        title = task.title.value
        isChecked = task.isCompleted
        checkColor = Theme.secondaryText
        notes = TaskNotes.firstLine(of: task.notes.value)
        var line: [Item] = []
        if row.sendProblem != nil { line.append(Item(text: SharedSendProblem.rowWords, symbol: .small("exclamationmark.icloud"), color: Theme.secondaryText)) }
        if let due = task.due.value {
            if !style.hidesDay {
                line.append(Item(text: DueFormatter.text(for: due.date, hasTime: due.hasTime, now: style.now), symbol: .small("calendar"), color: Theme.secondaryText))
            } else if due.hasTime {
                line.append(Item(text: DueFormatter.timeText(for: due.date), symbol: .small("clock"), color: Theme.secondaryText))
            }
        }
        if !row.people.isEmpty { line.append(Item(color: Theme.secondaryText, room: SharedAvatarStack.width(count: row.people.count, size: TaskRowHeight.metaLine))) }
        items = line
        fewer = nil
        group = style.showsProject ? Item(text: SharedTasksGroup.name, symbol: .dot, color: Theme.secondaryText) : nil
    }

    /// In the label's own color; the one that hides the task from Claude with its lock.
    @MainActor private static func item(_ label: TaskLabel) -> Item {
        let hides = HiddenFromClaude.shared.hides(label.name)
        return Item(text: "@" + label.name, symbol: hides ? .small(HiddenFromClaude.symbol, size: 10, width: 9) : nil,
                    color: hides ? HiddenFromClaude.tint : Color(itemHex: label.colorHex))
    }

    /// How the second line is laid out where the Group stands on it (`TaskMetaLine`): the first of these that fits.
    enum Arrangement {
        case oneLine, oneLineOfFewer, twoLines, twoLinesOfFewer
        var isTwoLines: Bool { self == .twoLines || self == .twoLinesOfFewer }
    }

    /// `scale`: words take whole pixels, so on a coarse screen a little more room.
    @MainActor func arrangement(in width: CGFloat, scale: CGFloat = 2) -> Arrangement {
        guard let group else { return .oneLine }
        let all = Self.width(items, scale), own = Self.width([group], scale), less = fewer.map { Self.width($0, scale) }
        /// A gap on either side of the room between them, and the least there is of that.
        let apart = 2 * Self.gap + HITSpacing.s
        if all + apart + own <= width { return .oneLine }
        if let less, less + apart + own <= width { return .oneLineOfFewer }
        return fewer != nil && max(all, own) > width ? .twoLinesOfFewer : .twoLines
    }

    /// What of the date, the labels and the rest stands on the line.
    @MainActor func items(in width: CGFloat) -> [Item] {
        switch arrangement(in: width) {
        case .oneLine, .twoLines: items
        case .oneLineOfFewer, .twoLinesOfFewer: fewer ?? items
        }
    }

    static let gap = HITSpacing.s + 2
    static let symbolGap: CGFloat = 4

    /// Side by side, as wide as they like to be.
    @MainActor static func width(_ items: [Item], _ scale: CGFloat = 2) -> CGFloat {
        items.reduce(0) { $0 + width($1, scale) } + gap * CGFloat(max(0, items.count - 1))
    }

    @MainActor static func width(_ item: Item, _ scale: CGFloat = 2) -> CGFloat {
        let words = item.text.map { SetWords.of($0, HITType.rowMetaFont).width(at: scale) } ?? 0
        return item.room + words + (item.symbol?.width ?? 0) + (item.symbol != nil && item.text != nil ? symbolGap : 0)
    }
}

/// A line of type, kept: the same dates, labels and Groups stand on row after row.
@MainActor
struct SetWords {
    let line: CTLine
    private let exactWidth: CGFloat
    /// As `Text` counts it: up to the next pixel.
    func width(at scale: CGFloat) -> CGFloat { (exactWidth * scale).rounded(.up) / scale }
    var width: CGFloat { width(at: 2) }
    /// How far below the top of its line the letters stand: on whole points where there is an emoji among them.
    let baseline: CGFloat

    private struct Key: Hashable { let text: String, size: CGFloat }
    private static var kept: [Key: SetWords] = [:]

    static func of(_ text: String, _ font: NSFont) -> SetWords {
        let key = Key(text: text, size: font.pointSize)
        if let known = kept[key] { return known }
        let words = NSAttributedString(string: text, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
        let line = CTLineCreateWithAttributedString(words)
        let new = SetWords(line: line, exactWidth: CTLineGetTypographicBounds(line, nil, nil, nil),
                           baseline: text.utf8.allSatisfy { $0 < 128 } || !hasEmoji(line) ? font.ascender : font.ascender.rounded(.up))
        if kept.count > 4000 { kept.removeAll() }
        kept[key] = new
        return new
    }

    private static func hasEmoji(_ line: CTLine) -> Bool {
        (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).contains { run in
            guard let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return false }
            return CTFontGetSymbolicTraits(font as! CTFont).contains(.traitColorGlyphs)
        }
    }
}
#endif
