import SwiftUI

/// "↑ 12 overdue" at the end of the day's header in Today, which opens at the day (`PageOpening`): that something is overdue is always
/// seen, and one press goes up to it.
struct OverdueAbove: View {
    let count: Int
    @Environment(\.listMargin) private var margin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The room under a finger: the header's whole height, which with this in it is 44 pt on the iPhone. A header takes no touch
    /// outside itself, so the button can't simply reach over its edges.
    private static let lineHeight: CGFloat? = {
        #if os(iOS)
        44 - ListMetrics.headerTop - ListMetrics.headerBottom
        #else
        nil
        #endif
    }()

    var body: some View {
        Button { PagePlaces.shared.live?.goToTop() } label: {
            Text("\(Image(systemName: "arrow.up")) \(count) overdue")
                .contentTransition(.numericText(value: Double(count)))
                .foregroundStyle(HITColor.dueOverdue)
                .fixedSize()
                .frame(minHeight: Self.lineHeight, alignment: .bottom)
                .padding(.top, ListMetrics.headerTop)
                .padding(.bottom, ListMetrics.headerBottom)
                .padding(.leading, HITSpacing.l)
                .padding(.trailing, margin)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .pointerStyle(.link)
        #endif
        .padding(.top, -ListMetrics.headerTop)
        .padding(.bottom, -ListMetrics.headerBottom)
        .padding(.leading, -HITSpacing.l)
        .padding(.trailing, -margin)
        .layoutPriority(1)
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: count)
        .accessibilityLabel(count == 1 ? "1 overdue task, show" : "\(count) overdue tasks, show")
        .accessibilityIdentifier("overdueAbove")
    }
}
