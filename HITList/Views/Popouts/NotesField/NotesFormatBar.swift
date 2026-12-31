import SwiftUI
import HITListCore

/// The formatting buttons of a description (round 44, brief 232): bold, italic, underline; bullets, numbers; a level out, a level in. A row
/// under a thin line, at the lower edge of the description's own box (`NotesBox`; until 1.0.3 it stood in the card's last line, "oddly
/// placed far below the text box", as George put it).
///
/// A lit button is on at the caret. All seven stand side by side at any width a card has: where 44 pt each is too much, they share what
/// there is.
struct NotesFormatBar: View {
    let formatter: NotesFormatter

    /// The line and the row under it. On the iPhone as much as quick add's foot saves by standing on one line (`QuickAddFoot`), so that
    /// there the words stay where they are: 32 pt of chips and the 8 under them.
    #if os(macOS)
    nonisolated static let height: CGFloat = 35
    #else
    nonisolated static let height: CGFloat = 40
    #endif
    static let line: CGFloat = 1
    /// The row one sees: under the line and within the box's border, which is drawn over the row's foot.
    static let row: CGFloat = height - line - HITFieldChrome.ringWidth

    /// From the box's edge to the first button, whose middle is then under the middle of the box's icon.
    #if os(macOS)
    private static let inset: CGFloat = 5
    #else
    private static let inset: CGFloat = 0
    #endif

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(Theme.secondaryText.opacity(0.28)).frame(height: Self.line).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                buttons(hasRules: true)
                buttons(hasRules: false)
            }
            .padding(.leading, Self.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // On the iPhone the buttons reach a little further down, into the room under the box.
        .frame(height: Self.height, alignment: .top)
        // Of its own ground, since the words pass under it where it stands above the box's lower edge. A press beside a button, or on one
        // that has nothing to do here, is nobody's: it neither puts the caret elsewhere nor ends the writing.
        .background { Theme.elevated.contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Formatting")
        .accessibilityIdentifier("notesFormatBar")
    }

    /// Each button reads for itself whether it is lit, so a caret that moves draws one or two of them again.
    private func buttons(hasRules: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            NotesFormatButton(key: .bold, symbol: "bold", formatter: formatter)
            NotesFormatButton(key: .italic, symbol: "italic", formatter: formatter)
            NotesFormatButton(key: .underline, symbol: "underline", formatter: formatter)
            if hasRules { rule }
            NotesFormatButton(key: .bullets, symbol: "list.bullet", formatter: formatter)
            NotesFormatButton(key: .numbers, symbol: "list.number", formatter: formatter)
            if hasRules { rule }
            NotesFormatButton(key: .outdent, symbol: "decrease.indent", formatter: formatter)
            NotesFormatButton(key: .indent, symbol: "increase.indent", formatter: formatter)
        }
    }

    private var rule: some View {
        Rectangle().fill(Theme.secondaryText.opacity(0.28)).frame(width: 1, height: 16).padding(.horizontal, HITSpacing.xs)
            .frame(height: Self.row).padding(.top, Self.line).accessibilityHidden(true)
    }

    // MARK: Where the box goes on out of sight

    /// How far above the box's lower edge the row stands. Where the box goes on under the card's foot, which stands over the keyboard, the row
    /// is at the lower edge of what one can see of it.
    nonisolated static func lift(_ row: GeometryProxy, in box: String) -> CGFloat {
        guard let page = row.bounds(of: .scrollView) else { return 0 }
        return lift(edge: page.maxY, above: row.frame(in: .named(box)).minY)
    }

    /// `edge`: the lower edge of what one can see, down from the row's own top; `above`: the box's part over the row. The box's first line
    /// stays free, however little of the box is in sight.
    nonisolated static func lift(edge: CGFloat, above: CGFloat) -> CGFloat {
        max(min(0, edge - height), -max(0, above - firstLine))
    }

    /// The first line of a box with the room over it.
    nonisolated static let firstLine: CGFloat = 34
}

private struct NotesFormatButton: View {
    let key: NotesKey
    let symbol: String
    let formatter: NotesFormatter

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    /// What takes a press: the whole row and its line. On the iPhone and the iPad 44 pt each way, the last 4 of them under the box, where
    /// nothing is.
    #if os(macOS)
    static let size = CGSize(width: 28, height: 35), narrowest: CGFloat = 26, glyph: CGFloat = 13, plate = CGSize(width: 26, height: 24)
    #else
    static let size = CGSize(width: 44, height: 44), narrowest: CGFloat = 32, glyph: CGFloat = 16, plate = CGSize(width: 32, height: 30)
    #endif

    private var isOn: Bool {
        switch key {
        case .bold: formatter.style.contains(.bold)
        case .italic: formatter.style.contains(.italic)
        case .underline: formatter.style.contains(.underline)
        case .bullets: formatter.list == .bullet
        case .numbers: formatter.list == .number
        default: false
        }
    }

    /// A level is a list's.
    private var isUsable: Bool { formatter.list != nil || (key != .indent && key != .outdent) }

    var body: some View {
        Button { formatter.editor?.press(key) } label: {
            Image(systemName: symbol).font(.system(size: Self.glyph, weight: .medium))
        }
        .buttonStyle(Style(isOn: isOn, isHovered: isHovered && isUsable))
        .disabled(!isUsable)
        .hitHover { isHovered = $0 }
        .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isHovered)
        .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isOn)
        .accessibilityLabel(key.shortcut.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("notes-\(key.rawValue)")
        .help(key.help)
    }

    private struct Style: ButtonStyle {
        let isOn: Bool
        let isHovered: Bool
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: HITRadius.chip, style: .continuous)
            configuration.label
                .foregroundStyle(isOn ? Theme.accent : HITColor.text)
                .frame(width: NotesFormatButton.plate.width, height: NotesFormatButton.plate.height)
                .background(shape.fill(isOn ? Theme.accent.opacity(0.18)
                                       : configuration.isPressed || isHovered ? HITColor.text.opacity(0.1) : .clear))
                // In the middle of the row one sees; what takes the press goes on under it.
                .frame(height: NotesFormatBar.row)
                .padding(.top, NotesFormatBar.line)
                .frame(minWidth: NotesFormatButton.narrowest, idealWidth: NotesFormatButton.size.width, maxWidth: NotesFormatButton.size.width)
                .frame(height: NotesFormatButton.size.height, alignment: .top)
                .contentShape(Rectangle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
        }
    }
}
