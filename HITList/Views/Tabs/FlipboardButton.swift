import SwiftUI

/// The way to the Flipboard on the iPhone since Browse has the bar's fourth place (round 45; George: "I also don't want Flipboard to go
/// far away", "easily accessible from another place that isn't the home bar and is easy to click"): a round button at the bottom left,
/// across from the "+", on every page and every screen pushed on one.
///
/// It is a button of the bar in all but its place (`TabButton`): a press shows the Flipboard's page, and while the page is up it is lit
/// and the bar lights none of its four; pressed again, the page goes to its top. It goes and comes with the "+".
///
/// To move it: `IslandMetrics.flipboardButton…` says how large it is and how far from the edges, `MobileShell.chrome` which corner it
/// stands in, and `PopoutHost.phoneToastInsets` keeps the toasts clear of it.
struct FlipboardButton: View {
    @Binding var selection: MobileTab
    var onReselect: (MobileTab) -> Void = { _ in }

    @Environment(PopoutController.self) private var popouts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = popouts.state.showsAddButton
        // Taken out and put back as the "+" is (`FloatingAddButton`).
        ZStack {
            if shown {
                TabButton(tab: .flipboard, selection: $selection, onReselect: onReselect) { face(lit: $0) }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: IslandMetrics.flipboardButtonSize, height: IslandMetrics.flipboardButtonSize)
        .animation(HITMotion.enter(reduceMotion: reduceMotion), value: shown)
    }

    /// The island's glass, its glyph and its pill, round.
    private func face(lit: Bool) -> some View {
        Image(systemName: MobileTab.flipboard.symbol)
            .font(.system(size: IslandMetrics.flipboardGlyphSize, weight: lit ? .semibold : .regular))
            .foregroundStyle(lit ? Theme.accent : Theme.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                IslandPill(place: lit ? IslandPillPlace() : nil, color: Theme.accent.opacity(IslandMetrics.pillOpacity), still: reduceMotion)
                    .padding(.horizontal, IslandMetrics.pillInset)
                    .accessibilityHidden(true)
            }
            .hitGlass(in: Circle(), tint: Theme.surface.opacity(0.6), fallback: Theme.surface, fallbackShadow: .chrome)
            .overlay { Circle().strokeBorder(Theme.separator, lineWidth: 0.5) }
            .contentShape(Circle())
    }
}
