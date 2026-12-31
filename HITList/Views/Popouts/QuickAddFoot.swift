import SwiftUI

/// Quick add's foot: the chips' row, then the × and the pill, on one line (the Mac, the iPad's panel) or on two (the iPhone, the board;
/// `QuickAddPopout.Metrics.isOneLine`). One layout that goes from one to the other, never two of them, so the chips' row stays the same view
/// and keeps its place.
///
/// On the iPhone it stands on one line while the description is written in (round 45, brief 244). The card stands on the keyboard and can only
/// grow upward, so whatever comes under the words lifts them; the description's buttons take the room that the chips' own line gives up,
/// 40 pt for 40, frame by frame, and the title and the words stay where they are. The × and the pill never move.
struct QuickAddFoot: Layout {
    /// 0: two lines, 1: one.
    var together: CGFloat
    /// Between the two lines.
    var gap: CGFloat
    /// Between the chips and the × on one line.
    var spacing: CGFloat = HITSpacing.s

    var animatableData: CGFloat {
        get { together }
        set { together = newValue }
    }

    private struct Sizes {
        var buttons: CGSize
        var chipsWidth: CGFloat
        var chipsHeight: CGFloat
        var one: CGFloat { max(buttons.height, chipsHeight) }
    }

    private func sizes(_ width: CGFloat, _ subviews: Subviews) -> Sizes {
        let buttons = subviews[1].sizeThatFits(.unspecified)
        let chipsWidth = max(0, width - (buttons.width + spacing) * together)
        return Sizes(buttons: buttons, chipsWidth: chipsWidth,
                     chipsHeight: subviews[0].sizeThatFits(ProposedViewSize(width: chipsWidth, height: nil)).height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        let sizes = sizes(width, subviews), two = sizes.chipsHeight + gap + sizes.buttons.height
        return CGSize(width: width, height: two + (sizes.one - two) * together)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(bounds.width, subviews)
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.maxY - (sizes.one - sizes.buttons.height) / 2 * together), anchor: .bottomTrailing,
                          proposal: ProposedViewSize(sizes.buttons))
        // From the first line's top to the middle of the one line.
        let above = sizes.chipsHeight + gap + sizes.buttons.height, beside = (sizes.one + sizes.chipsHeight) / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.maxY - (above + (beside - above) * together)), anchor: .topLeading,
                          proposal: ProposedViewSize(width: sizes.chipsWidth, height: sizes.chipsHeight))
    }
}
