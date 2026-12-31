import SwiftUI

extension View {
    /// Draws the notice that has come up (`NoticeDesk`) over the lists. `ContentView` applies it inside `popoutHost`, so a card or a
    /// panel that a person opens lies over it.
    func noticeHost(_ shell: AppShell, desk: NoticeDesk = .shared) -> some View {
        modifier(NoticeHost(shell: shell, desk: desk))
    }
}

/// Where it slides in. iPhone: from below, just above the "+" and whoever sits on it, in a thumb's reach, with the tabs and the "+" in
/// use under it. Mac, iPad and the Duo's inner display: at the window's top right, under the gear, clear of the toasts' corner.
struct NoticeHost: ViewModifier {
    let shell: AppShell
    let desk: NoticeDesk
    @Environment(\.islandPlacement) private var islandPlacement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Preferences.companions, store: AppGroup.defaults) private var companions = true

    private var isPhone: Bool { shell == .tabs }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: isPhone ? .bottom : .topTrailing) {
                if let notice = desk.card {
                    NoticeCard(notice: notice, act: desk.act, putOff: desk.putOff)
                        .toastSwipe(shows: notice.title, onDismiss: desk.putOff)
                        .padding(insets)
                        .transition(transition)
                        .onAppear { AccessibilityNotification.Announcement(notice.title).post() }
                }
            }
            .animation(desk.card == nil ? HITMotion.exit(reduceMotion: reduceMotion) : HITMotion.enter(reduceMotion: reduceMotion),
                       value: desk.card?.topic)
    }

    private var transition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: isPhone ? .bottom : .trailing).combined(with: .opacity)
    }

    private var insets: EdgeInsets {
        let perch = companions && !islandPlacement.isSide ? CompanionPerch.clearance(CompanionCast.current) : 0
        return Self.insets(shell, island: islandPlacement, companion: perch)
    }

    static func insets(_ shell: AppShell, island: IslandPlacement, companion: CGFloat) -> EdgeInsets {
        guard shell == .tabs else {
            #if os(macOS)
            return EdgeInsets(top: HITSpacing.m, leading: HITSpacing.l, bottom: 0, trailing: HITSpacing.l)
            #else
            // Under the iPad's navigation bar, whose controls stand at the same corner.
            return EdgeInsets(top: 60, leading: HITSpacing.l, bottom: 0, trailing: HITSpacing.l)
            #endif
        }
        let side = IslandMetrics.sideInset
        let bottom = island.isSide ? HITSpacing.m : IslandMetrics.chromeHeight + companion + HITSpacing.m
        return EdgeInsets(top: 0, leading: side, bottom: bottom, trailing: side)
    }
}
