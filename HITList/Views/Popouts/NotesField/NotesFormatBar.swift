import SwiftUI
import HITListCore

/// The formatting buttons of a description (round 44, brief 232): bold, italic, underline; bullets, numbers; a level out, a level in.
/// They stand at the start of the card's last line, beside its pill, where nothing else is, and only while the description is being written
/// in: on the iPhone that is right above the keyboard, and nothing moves when they come or go. (Not as the keyboard's own bar: the
/// keyboard would then change its height between the title and the description, and the cards with it.)
///
/// A lit button is on at the caret. Where the line is too narrow for all seven (quick add on an iPhone, the board's card) they scroll
/// sideways as the chips above them do.
struct NotesFormatBar: View {
    let formatter: NotesFormatter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if formatter.isWriting {
                ViewThatFits(in: .horizontal) {
                    buttons(hasRules: true)
                    buttons(hasRules: false)
                    QuickAddChipRow(signature: [Int: String]()) { buttons(hasRules: false) }
                }
                .transition(.opacity)
            }
        }
        .animation(HITMotion.quick(reduceMotion: reduceMotion), value: formatter.isWriting)
        // Before the empty space beside it, which would take half of what there is.
        .layoutPriority(1)
    }

    /// Each button reads for itself whether it is lit, so a caret that moves draws one or two of them again.
    private func buttons(hasRules: Bool) -> some View {
        HStack(spacing: 0) {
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
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notesFormatBar")
    }

    private var rule: some View {
        Rectangle().fill(Theme.separator).frame(width: 1, height: 18).padding(.horizontal, HITSpacing.xs).accessibilityHidden(true)
    }
}

private struct NotesFormatButton: View {
    let key: NotesKey
    let symbol: String
    let formatter: NotesFormatter

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    #if os(macOS)
    static let size = CGSize(width: 28, height: 28), glyph: CGFloat = 13, plate: CGFloat = 26
    #else
    static let size = CGSize(width: 36, height: 44), glyph: CGFloat = 16, plate: CGFloat = 34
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
                .frame(width: NotesFormatButton.plate, height: NotesFormatButton.plate)
                .background(shape.fill(isOn ? Theme.accent.opacity(0.18) : configuration.isPressed || isHovered ? Theme.elevated : .clear))
                .frame(width: NotesFormatButton.size.width, height: NotesFormatButton.size.height)
                .contentShape(Rectangle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
        }
    }
}
