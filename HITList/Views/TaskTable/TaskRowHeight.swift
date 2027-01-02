#if os(macOS)
import AppKit
import CoreText
import SwiftUI
import HITListCore

/// How tall a task's row is, without building it (round 45, brief 241).
///
/// The system's list counted a row it had not built yet as 24 points; they are 58 to 110. So a list of 600 tasks was 17,800 points long
/// as it opened and 43,000 once every row had been seen: its end moved away and came back, its thumb shrank, and rows moved under the
/// eyes. Here every row's height is known before the first frame.
///
/// A row is a title of one line or more, the description's first line where there is one, and one line of small things, which is laid
/// out even when it is empty. The title's lines are broken by the typesetter that SwiftUI's `Text` uses (the same breaks in 3,000 titles
/// of every kind, `TaskRowHeightTests`), and most titles are known to take one line from the widths of their letters alone.
@MainActor
struct TaskRowHeight {
    /// What of a task makes its row's height, whatever the width: read once, and again when the task changes.
    private let title: String
    private let titleMost: CGFloat
    private let hasNotes: Bool
    /// More than the second line can be wide with the Group on it; none without a Group, whose line gives way in itself.
    private let metaMost: CGFloat?
    private let insets: CGFloat
    /// Whether the title shares its line with the lock. Nil: not asked, as the title is too short for that to matter in any list (and a
    /// task's labels are the store's to fetch).
    private let hasLock: Bool?

    init(_ task: TaskItem, _ style: TaskRowStyle) {
        self.init(title: task.title, notes: task.notes, metaMost: style.showsProject ? task.project.map { Self.most(task, group: $0.name) } : nil,
                  hasLock: { task.isHiddenFromClaude }, style)
    }

    /// A shared task's is laid out as one of yours (`SharedListsTests`), the faces in the line's height.
    init(_ row: SharedRow, _ style: TaskRowStyle) {
        self.init(title: row.task.title.value, notes: row.task.notes.value, metaMost: style.showsProject ? Self.most(row) : nil, hasLock: { false }, style)
    }

    private init(title: String, notes: String, metaMost: CGFloat?, hasLock: () -> Bool, _ style: TaskRowStyle) {
        self.title = title
        titleMost = LetterWidths.title.most(title)
        self.hasLock = titleMost > Self.shortTitle ? hasLock() : nil
        hasNotes = TaskNotes.firstLine(of: notes) != nil
        insets = 2 * ListMetrics.rowInsets(compact: style.compact).top
        self.metaMost = metaMost
    }

    /// `width`: the line's, with its insets. `facts`: what the row says, asked for only where the second line may not hold it all.
    func height(in width: CGFloat, scale: CGFloat = 2, facts: () -> TaskRowFacts) -> CGFloat {
        let words = width - 2 * ListMetrics.horizontalInset - Self.titleInset
        var height = insets + ListMetrics.rowLineGap + Self.metaLine, title = words
        if titleMost > words - TaskRowMetrics.lockRoom, hasLock ?? facts().isHidden { title -= TaskRowMetrics.lockRoom }
        height += titleMost <= title ? TaskRowMetrics.lineHeight : max(TaskRowMetrics.lineHeight, CGFloat(TitleLines.count(self.title, width: title)) * TitleLines.line)
        if hasNotes { height += ListMetrics.rowLineGap + Self.notesLine }
        if let metaMost, metaMost > words {
            let facts = facts()
            // The Group under the rest; with nothing else on the line that takes no room itself.
            if facts.arrangement(in: words, scale: scale).isTwoLines { height += ListMetrics.rowLineGap + (facts.items.isEmpty ? 0 : Self.metaLine) }
        }
        return height
    }

    /// A row ends with a whole pixel, as SwiftUI lays it out: 58.5 points are 59 on a screen of one pixel a point.
    nonisolated static func onPixels(_ height: CGFloat, scale: CGFloat) -> CGFloat { (height * scale - 0.01).rounded(.up) / scale }

    /// What stands beside the title: the check circle and its gap, and the gap before the room at the row's end.
    static let titleInset = TaskRowMetrics.checkSize + 2 + 2 * TaskRowMetrics.checkGap
    static let notesLine = LetterWidths.line(of: HITType.rowNotesFont)
    static let metaLine = LetterWidths.line(of: HITType.rowMetaFont)

    /// A title no longer than this has its one line in the narrowest list there is, lock or not: 276 points of it.
    private static let shortTitle: CGFloat = 260

    /// More than a day and a time are in any language: "Wednesday 12:45 PM" is 118.
    private static let date: CGFloat = 200

    /// The second line judged by its letters, which costs nothing; what it says is put together only where that may be too much.
    private static func most(_ task: TaskItem, group: String) -> CGFloat {
        let gap = TaskRowFacts.gap, letters = LetterWidths.meta
        var most = letters.most(group) + 16 + 2 * gap + HITSpacing.s
        if task.dueDate != nil { most += date + gap }
        if task.reminderDate != nil { most += date + gap }
        if !(task.subtasks ?? []).isEmpty { most += 80 }
        // With its "@". (The one that hides the task is not among them: it may be a hair too much.)
        for label in task.labels ?? [] { most += letters.most(label.name) + 14 + gap }
        return most
    }

    private static func most(_ row: SharedRow) -> CGFloat {
        let gap = TaskRowFacts.gap, letters = LetterWidths.meta
        var most = letters.most(SharedTasksGroup.name) + 16 + 2 * gap + HITSpacing.s
        if row.task.due.value != nil { most += date + gap }
        if row.sendProblem != nil { most += letters.most(SharedSendProblem.rowWords) + 16 + gap }
        if !row.people.isEmpty { most += SharedAvatarStack.width(count: row.people.count, size: metaLine) + gap }
        return most
    }
}

/// The lines a title takes.
///
/// Most are told by the typesetter that `Text` asks too. Where that is not certain, SwiftUI is asked itself, once: a title whose line ends
/// within half a point of its room, scripts that break without spaces or run the other way (Thai, Korean, Hebrew …), and words with a soft
/// hyphen in them, as web pages have. A wrong guess would be a gap under a row, or a row cut off. Such a title, where it takes more than a
/// line, is never ink either.
@MainActor
enum TitleLines {
    static let line = LetterWidths.line(of: HITType.rowTitleFont)
    private struct Known { let width: CGFloat, lines: Int, isCertain: Bool }
    private static var kept: [String: Known] = [:]

    static func count(_ title: String, width: CGFloat) -> Int { known(title, width).lines }
    static func isCertain(_ title: String, width: CGFloat) -> Bool { known(title, width).isCertain }

    private static func known(_ title: String, _ width: CGFloat) -> Known {
        guard width > 0 else { return Known(width: width, lines: 1, isCertain: false) }
        if let known = kept[title], known.width == width { return known }
        let told = told(title, width), new = Known(width: width, lines: told ?? asked(title, width), isCertain: told != nil)
        if kept.count > 8000 { kept.removeAll() }
        kept[title] = new
        return new
    }

    /// By the typesetter; nil where a hair more or less room would break the title elsewhere, or a script is not to be told.
    private static func told(_ title: String, _ width: CGFloat) -> Int? {
        guard title.unicodeScalars.allSatisfy(isPlain) else { return nil }
        let words = NSAttributedString(string: title, attributes: attributes), typesetter = CTTypesetterCreateWithAttributedString(words)
        var lines = 0, start = 0
        while start < words.length {
            let next = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            guard next > 0, next == CTTypesetterSuggestLineBreak(typesetter, start, Double(width) - 0.5),
                  next == CTTypesetterSuggestLineBreak(typesetter, start, Double(width) + 0.5) else { return nil }
            start += next
            lines += 1
        }
        return max(1, lines)
    }

    /// Latin, Greek and Cyrillic, their punctuation, signs and emoji. Not the soft hyphen (0xAD): `Text` breaks such a word in other places too.
    private static func isPlain(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x20..<0x7F, 0xA0..<0xAD, 0xAE..<0x590, 0x1E00..<0x2000, 0x2010..<0x2028, 0x2030..<0x2060, 0x20A0..<0x20D0, 0x2100..<0x2C00, 0x200D, 0xFE0F, 0x1F000..<0x1FB00: true
        default: false
        }
    }

    private static let host = NSHostingView(rootView: AnyView(EmptyView()))

    private static func asked(_ title: String, _ width: CGFloat) -> Int {
        host.rootView = AnyView(TaskRowTitle(title: title, isChecked: false).frame(width: width, alignment: .leading))
        defer { host.rootView = AnyView(EmptyView()) }
        return max(1, Int((host.fittingSize.height / line).rounded(.down)))
    }

    /// As `Text` sets a title: it sends a second word down rather than leave one alone on the last line.
    static let attributes: [NSAttributedString.Key: Any] = {
        let style = NSMutableParagraphStyle()
        style.lineBreakStrategy = .standard
        return [.font: HITType.rowTitleFont, .paragraphStyle: style]
    }()
}

/// More than a text can be wide on one line, from its letters alone.
struct LetterWidths {
    static let title = LetterWidths(HITType.rowTitleFont)
    static let meta = LetterWidths(HITType.rowMetaFont)

    private let font: NSFont
    private let widths: [CGFloat]

    init(_ font: NSFont) {
        self.font = font
        widths = (0..<128).map { code in
            var letter = UniChar(code), glyph = CGGlyph()
            guard code >= 32, code < 127, CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1) else { return 0 }
            return CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)
        }
    }

    /// Letters stand closer to each other than their widths say, and never farther apart by more than a hundredth. Other than plain
    /// letters are set in type and measured.
    func most(_ text: String) -> CGFloat {
        var sum: CGFloat = 0
        for unit in text.utf8 {
            guard unit >= 32, unit < 127 else {
                return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), nil, nil, nil) + 1
            }
            sum += widths[Int(unit)]
        }
        return sum * 1.02 + 2
    }

    /// A line of it, as `Text` lays lines out: whole points.
    static func line(of font: NSFont) -> CGFloat { (font.ascender - font.descender + font.leading).rounded(.up) }
}

extension HITType {
    /// The fonts of a row's three kinds of text (`taskTitle`, `subheadline`, `taskMeta`), as AppKit has them.
    static let rowTitleFont = rowFont(taskTitleSize)
    static let rowNotesFont = rowFont(11)
    static let rowMetaFont = rowFont(taskMetaSize)

    private static func rowFont(_ size: CGFloat) -> NSFont { NSFont(name: HITFont.postScriptName(.regular), size: size) ?? .systemFont(ofSize: size) }
}
#endif
