import SwiftUI

/// One plain line in the card about something that didn't happen, with the way to change it.
struct QuickAddNotice: Equatable {
    var words: String
    var settings: URL?
}

struct QuickAddNoticeLine: View {
    let notice: QuickAddNotice
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HITSpacing.s) {
            Text(notice.words)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let settings = notice.settings {
                Button("Settings…") { openURL(settings) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
            }
        }
        .font(HITType.caption)
        // Like the chips under it: at the largest sizes it pushed the title off the screen.
        .dynamicTypeSize(...HITType.controlSizeCap)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickAddNotice")
    }
}
