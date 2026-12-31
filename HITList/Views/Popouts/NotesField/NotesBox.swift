import SwiftUI
import HITListCore

/// A task's description with its box, and its formatting buttons at the box's lower edge while it is written in (round 45, brief 244;
/// George: "The description editing/markup tools are great, but oddly placed far below the text box that they relate to"). All three cards
/// draw it: quick add as one of its fields, whose box is always there; the editor and a shared task's as plain words under the title, on the
/// title's own edge, which get their box only while they are written in.
///
/// The words never move for it. The box is drawn around them in room they have anyway, and the buttons grow out under them; what stands
/// below the box goes down by the buttons' height and comes back. (The iPhone's quick add stands on the keyboard and can only grow upward:
/// there its foot makes the room, `QuickAddFoot`.)
struct NotesBox: View {
    @Binding var text: String
    var focus: Binding<Bool>
    let formatter: NotesFormatter
    var place = NotesLook.Place.card
    var maxLines = 12
    /// A shared task its reader may not change: the words alone.
    var isEditable = true
    /// The card is on its way out: the box goes with it as it is, whatever becomes of the keyboard.
    var isGoing = false
    /// The text's name for the screen tests.
    let identifier: String
    /// The buttons come or go: told in the same moment, for what makes room for them elsewhere in the card.
    var onTools: (Bool) -> Void = { _ in }
    /// Esc (`NotesField.onExit`).
    let onExit: () -> Void
    let onSubmit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isUp = false

    /// Between the words and the box's edges.
    static func insets(_ place: NotesLook.Place) -> EdgeInsets {
        switch place {
        // `HITField`'s.
        case .box: EdgeInsets(top: HITSpacing.s + 2, leading: HITSpacing.m, bottom: HITSpacing.s + 2, trailing: HITSpacing.m)
        // As far over the first capitals as the border is under the title's descenders.
        case .card: EdgeInsets(top: 7, leading: EditorMetrics.inset - outsets.leading, bottom: HITSpacing.s, trailing: HITSpacing.m)
        }
    }
    /// Between the editor's box and what is around it in the title card: its border at the sides, the title, the Group. The words keep this
    /// room at rest too, where no box is seen.
    static let outsets = EdgeInsets(top: 6, leading: HITSpacing.s, bottom: HITSpacing.xs, trailing: HITSpacing.s)
    /// What stands under the last line while the description is written in, to be in sight with it.
    static func foot(_ place: NotesLook.Place) -> CGFloat { insets(place).bottom + NotesFormatBar.height + outsets.bottom }

    private static let space = "notesBox"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HITRadius.field, style: .continuous)
        NotesBoxLayout(open: isUp ? 1 : 0) {
            words
            // Always there, so that it can say where it stands; the buttons only when they are up.
            ZStack(alignment: .top) {
                if isUp { NotesFormatBar(formatter: formatter).transition(Unfolding()) }
            }
            .visualEffect { [space = Self.space] row, proxy in row.offset(y: NotesFormatBar.lift(proxy, in: space)) }
        }
        .background {
            // As `HITFieldChrome` draws a field, but with the glow under the box alone: around it all it shone through the letters.
            shape.fill(Theme.elevated)
                .shadow(color: isUp ? Theme.accent.opacity(0.25) : .clear, radius: 4)
                .opacity(isBox ? 1 : 0)
        }
        .overlay { shape.strokeBorder(isUp ? Theme.accent : .clear, lineWidth: HITFieldChrome.ringWidth).allowsHitTesting(false) }
        .coordinateSpace(.named(Self.space))
        .animation(isUp ? HITMotion.enter(reduceMotion: reduceMotion) : HITMotion.exit(reduceMotion: reduceMotion), value: isUp)
        .onChange(of: formatter.isUp && isEditable, initial: true) { _, isUp in
            guard !isGoing, isUp != self.isUp else { return }
            self.isUp = isUp
            onTools(isUp)
        }
    }

    private var isBox: Bool { place == .box || isUp }

    private var words: some View {
        let capitals = NotesLook.current(place, typeSize: typeSize).font.capHeight
        return HStack(alignment: .firstTextBaseline, spacing: place == .box ? HITSpacing.s : EditorMetrics.gap) {
            Image(systemName: "text.alignleft")
                .font(.system(size: place == .box ? 13 : EditorMetrics.iconSize, weight: .medium))
                .foregroundStyle(isUp ? Theme.accent : Theme.secondaryText)
                .frame(width: place == .box ? nil : EditorMetrics.iconColumn)
                // Its middle on the middle of the first line's capitals.
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capitals / 2 }
                .opacity(isBox ? 1 : 0)
                .accessibilityHidden(true)
            NotesField(placeholder: "Description", text: $text, focus: focus, formatter: formatter, place: place, maxLines: maxLines,
                       isEditable: isEditable, foot: Self.foot(place), onExit: onExit, onSubmit: onSubmit)
                .accessibilityIdentifier(identifier)
        }
        .padding(Self.insets(place))
    }
}

/// The words, and under them the buttons' room, which opens to its height. Laid out anew at each step of its way, so that what stands below
/// the box goes along with it at every frame (an animated `frame(height:)` is there at once for whatever is around it: the Group lay across
/// the buttons as they went), and in step with quick add's foot.
private struct NotesBoxLayout: Layout {
    /// 0: closed, 1: open.
    var open: CGFloat

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    private func words(_ width: CGFloat?, _ subviews: Subviews) -> CGSize {
        subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let words = words(proposal.width, subviews)
        return CGSize(width: words.width, height: words.height + NotesFormatBar.height * open)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let height = words(bounds.width, subviews).height
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + height), proposal: ProposedViewSize(width: bounds.width, height: NotesFormatBar.height))
    }
}

/// The buttons come out from under the words and go back there, cut to the box as it opens and closes. (The box itself cuts nothing: in a list on
/// the Mac the words would then stand in a layer that changes its size inside the table's own animation, and went 17 pt up and back.)
private struct Unfolding: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .frame(height: phase.isIdentity ? NotesFormatBar.height : 0, alignment: .top)
            .clipShape(.rect(bottomLeadingRadius: HITRadius.field, bottomTrailingRadius: HITRadius.field, style: .continuous))
            .opacity(phase.isIdentity ? 1 : 0)
    }
}
