import SwiftUI
import TipKit

/// Where Today's button in the bar is, for the tip that points at it.
struct TodayButtonPlace: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

#if os(iOS)
/// Where the Flipboard is: behind Today (`TabCard`), and at the top left. Told once to everybody, over the bar, with the arrow on Today's button.
///
/// It looks like one of the popover tips (`hitTip`) and is none. A popover takes the first touch outside it to close itself, and this one tells
/// of a touch on the very button it points at. Nor does it lie on anything: beside the "+", where the toasts come, it is in nobody's way until it
/// is closed or the Flipboard has been opened.
struct BehindTodayTip: View {
    let button: Anchor<CGRect>?
    let placement: IslandPlacement
    let page: MobileTab

    @Environment(PopoutController.self) private var popouts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isShown = button != nil && page != .flipboard && HITTips.isNext(.flipboardPlace)
        // Out of sight under a card and for a toast, not taken away: TipKit counts how often it comes up, and it has one time (`MaxDisplayCount`).
        let isFree = popouts.state.showsAddButton && !showsAToast
        ZStack {
            if let button, isShown {
                GeometryReader { shell in tip(at: shell[button], in: shell.size) }
                    .opacity(isFree ? 1 : 0)
                    .allowsHitTesting(isFree)
                    .accessibilityHidden(!isFree)
                    .transition(.opacity)
            }
        }
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: isShown && isFree)
    }

    /// One of `PopoutHost`'s, whose place beside the "+" it is.
    private var showsAToast: Bool {
        popouts.listToast != nil || popouts.toast.isVisible || popouts.moveToast != nil || popouts.addedToast != nil
    }

    @ViewBuilder
    private func tip(at button: CGRect, in shell: CGSize) -> some View {
        switch placement {
        case .bottom:
            let sides = PopoutHost.phoneToastInsets
            card(pointing: .bottom, at: button.midX - sides.leading)
                .frame(width: shell.width - sides.leading - sides.trailing, height: button.minY, alignment: .bottom)
                .padding(.leading, sides.leading)
        case .side(let edge):
            // Beside the upright bar, as wide as the lists leave room for.
            let isLeading = edge == .leading, room = (isLeading ? shell.width - button.maxX : button.minX) - HITSpacing.l
            card(pointing: isLeading ? .leading : .trailing)
                .frame(width: room, alignment: isLeading ? .leading : .trailing)
                .position(x: isLeading ? button.maxX + room / 2 : button.minX - room / 2, y: button.midY)
        }
    }

    private func card(pointing edge: Edge, at middle: CGFloat? = nil) -> some View {
        TipView(HITTip(.flipboardPlace))
            .tipViewStyle(HITTipStyle())
            .tipBackground(.clear)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Edge.Set(edge), TipOutline.arrow.height)
            .background {
                TipOutline(edge: edge, middle: middle)
                    .fill(Theme.elevated)
                    .stroke(Theme.separator, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
            }
    }
}

/// A card and the arrow on one of its edges, in one line, shaped as the system's popovers are. The arrow is within the rectangle.
private struct TipOutline: Shape {
    let edge: Edge
    /// Where along the edge the arrow is; nil: in its middle.
    let middle: CGFloat?

    static let arrow = CGSize(width: 24, height: 12)

    func path(in rect: CGRect) -> Path {
        let (length, half) = (Self.arrow.height, Self.arrow.width / 2)
        var card = rect
        let place: CGAffineTransform
        switch edge {
        case .leading:
            (card.origin.x, card.size.width) = (rect.minX + length, rect.width - length)
            place = CGAffineTransform(translationX: card.minX, y: middle ?? card.midY).rotated(by: .pi / 2)
        case .trailing:
            card.size.width -= length
            place = CGAffineTransform(translationX: card.maxX, y: middle ?? card.midY).rotated(by: -.pi / 2)
        default:
            card.size.height -= length
            place = CGAffineTransform(translationX: middle ?? card.midX, y: card.maxY)
        }
        let arrow = BubblePointer().path(in: CGRect(x: -half, y: 0, width: 2 * half, height: length)).applying(place)
        return RoundedRectangle(cornerRadius: 24, style: .continuous).path(in: card).union(arrow)
    }
}
#endif
