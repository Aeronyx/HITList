import SwiftUI

/// The way to the Flipboard that everybody finds: a round button at the top left of Inbox, Today and Upcoming, across from Filter and Settings
/// (round 46; George: "as well as Top Left above Today so we don't hide it from users who don't know about the force touch option"). The
/// other way is behind Today (`TabCard`).
///
/// On the Flipboard itself it stands in the same spot, lit, and leads back to the page one came from: there and back with the finger in one
/// place. Browse has the person's name there, and a row for the Flipboard; a list pushed on a page has Back.
///
/// It is an item of the page's bar, as the two at the top right are (`screenChrome`): the system's glass, a glyph of the pill's size
/// (`PillGlyph`), and it stays while the list scrolls. On the Duo's outer display the system has that corner at the top of its column.
enum FlipboardWay: Equatable {
    case there, back

    /// What the button on a page's first screen does; nil: that page has none.
    init?(on page: MobileTab) {
        switch page {
        case .inbox, .today, .upcoming: self = .there
        case .flipboard: self = .back
        case .browse: return nil
        }
    }
}

#if os(iOS)
struct FlipboardButton: View {
    let way: FlipboardWay
    /// The shell, which shows the page.
    let pages: ShellPages?

    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let page = MobileTab.flipboard, isLit = way == .back
        Button {
            TapHaptic.selectionChanged()
            if isLit {
                pages?.leaveTheFlipboard()
            } else {
                pages?.show(page)
                HITTips.wasUsed(.flipboardPlace)
            }
        } label: {
            Label {
                Text(page.title)
            } icon: {
                Image(uiImage: PillGlyph.image(page.symbol, look: PillGlyph.Look(role: .page(isLit: isLit), bold: legibilityWeight == .bold, scale: displayScale,
                                                                                 accent: UIColor(isLit ? Theme.accent : Theme.secondaryText))))
            }
            .labelStyle(.iconOnly)
        }
        // Held at the accessibility text sizes: the glyph large with its name, as the pill's controls show theirs.
        .accessibilityShowsLargeContentViewer {
            Image(systemName: page.symbol)
            Text(page.title)
        }
        // The system's bar passes neither a trait nor a value on (as at the gear): its name says what a press does.
        .accessibilityLabel(isLit ? "Back" : page.title)
        .accessibilityIdentifier("tab-\(page.rawValue)")
    }
}
#endif
