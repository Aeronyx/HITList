import SwiftUI

/// The card (`NoticeDesk`): what there is to say, "Not now" and the button that does it, both as wide as half the card. No dimming
/// under it and no hurry: it stays until it is answered or swiped away.
struct NoticeCard: View {
    let notice: Notice
    let act: () -> Void
    let putOff: () -> Void

    static let later = "Not now"
    #if os(macOS)
    static let maxWidth: CGFloat = 320
    static let buttonHeight: CGFloat = 30
    #else
    static let maxWidth: CGFloat = 400
    static let buttonHeight: CGFloat = 44
    #endif
    static let radius: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        VStack(alignment: .leading, spacing: HITSpacing.l) {
            HStack(alignment: notice.detail == nil ? .center : .top, spacing: HITSpacing.m) {
                Image(systemName: notice.symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: HITSpacing.xs) {
                    Text(notice.title)
                        .font(HITType.headline)
                        .foregroundStyle(HITColor.text)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("notice-title")
                    if let detail = notice.detail {
                        Text(detail)
                            .font(HITType.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            // Side by side; at the largest text sizes one above the other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: HITSpacing.s) {
                    laterButton
                    actionButton
                }
                VStack(spacing: HITSpacing.s) {
                    actionButton
                    laterButton
                }
            }
        }
        .padding(HITSpacing.l)
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .background(Theme.elevated, in: shape)
        .overlay(shape.strokeBorder(Theme.separator))
        .contentShape(shape)
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .hoverCoversWhileHovered()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notice-card")
    }

    private var laterButton: some View {
        Button(Self.later, action: putOff)
            .buttonStyle(NoticeButtonStyle(kind: .secondary))
            .accessibilityIdentifier("notice-later")
    }

    private var actionButton: some View {
        Button(notice.action, action: act)
            .buttonStyle(NoticeButtonStyle(kind: .primary))
            .accessibilityIdentifier("notice-action")
    }
}

/// `HITButtonStyle`'s colors at the card's size: a thumb's height on the iPhone, and as wide as there is room for.
private struct NoticeButtonStyle: ButtonStyle {
    let kind: HITButtonStyle.Kind

    func makeBody(configuration: Configuration) -> some View { NoticeButton(configuration: configuration, kind: kind) }
}

private struct NoticeButton: View {
    let configuration: ButtonStyle.Configuration
    let kind: HITButtonStyle.Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let look = HITButtonStyle.Appearance(kind: kind, isPressed: configuration.isPressed, isHovered: isHovered, isEnabled: true)
        configuration.label
            .font(HITType.control)
            .lineLimit(1)
            // On the card's own gray the quiet button is as light as the words beside it.
            .foregroundStyle(kind == .primary ? look.foreground : HITColor.text)
            .padding(.horizontal, HITSpacing.l)
            .frame(maxWidth: .infinity, minHeight: NoticeCard.buttonHeight)
            .background(Capsule().fill(kind == .secondary && isHovered ? Theme.separator.opacity(0.6) : look.fill))
            .overlay(Capsule().strokeBorder(look.border, lineWidth: 1))
            .contentShape(Capsule())
            .hitHover { isHovered = $0 }
            .animation(HITMotion.quick(reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isHovered)
    }
}
