import SwiftUI
#if DEBUG || RESPONSE_PROBE
import SwiftData
import HITListCore
#endif

#if os(iOS)
/// The iPhone shell (compact width): one screen per tab (Inbox, Today, Upcoming, Flipboard), each in its
/// own `NavigationStack`, Browse pushed onto the current tab's stack (`MobileDestination.browse`), the floating island `MobileTabBar` near the bottom and the oval "+" above its right
/// end. The island and the "+" are on every tab and every pushed screen (a Group, a label, a filter); the
/// "+" hides while a popout is up. `ContentView` applies `popoutHost` outside this view, so popouts draw
/// over the island. On iOS 26 the island and the "+" are Liquid Glass (`hitGlass`) in one `HITGlassContainer`.
///
/// `place` (kept by `ContentView`) is where the shell starts and what it reports back: the tab and what
/// is pushed on it, so an iPhone Duo folding from its inner display opens on the list the sidebar had,
/// and unfolding hands the sidebar the list on show here (brief 45).
///
/// Where the system puts its bars in a column on one edge (the Duo's outer display, `\.islandPlacement`), the
/// island stands upright in that column with the "+" at its foot, and the lists keep the whole height
/// (`IslandPlacement`, brief 50). The tab, the pushed screens and any open popout stay as they are when it
/// changes sides: only the chrome moves.
struct MobileShell: View {
    @Environment(PopoutController.self) private var popouts
    @Environment(\.islandPlacement) private var placement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The system's bar column, measured: on the Duo's outer display it is the trailing safe area.
    @State private var bar = BarColumn()
    @Binding var place: ShellPlace
    /// The page on show. Settings → General → Start screen at launch (through `place`); Today unless chosen otherwise.
    @State private var tab: MobileTab
    /// The tab the island shows, a frame ahead of the page (`turn(to:)`).
    @State private var chosen: MobileTab
    @State private var nextFrame = NextFrame()
    /// How many times the page has changed: each page lies over the one it takes the place of (`HITMotion.tabSwitchTransition`).
    @State private var turns = 0
    /// The pushed screens of the tab on show: `MobileDestination.browse` and the `SidebarItem` lists pushed
    /// from Browse. A tab left for another goes back to its first screen (`popToRoot`); only the start place
    /// (`place`, handed over by a fold) arrives with screens already pushed.
    @State private var paths: [MobileTab: NavigationPath]
    /// The same screens as values (`PhoneStack`): a `NavigationPath` can't be read back.
    @State private var stacks: [MobileTab: PhoneStack]
    @State private var now = Date()
    /// What the magnifying glass at the top right does, on every screen.
    @State private var browse = BrowseOpener()
    /// The on-screen keyboard is up: the upright island and its "+" step aside (`IslandPlacement.showsChrome`).
    @State private var keyboardUp = false

    init(place: Binding<ShellPlace>) {
        _place = place
        let start = place.wrappedValue
        let stack = PhoneStack(start.routes)
        _tab = State(initialValue: start.tab)
        _chosen = State(initialValue: start.tab)
        _paths = State(initialValue: start.routes.isEmpty ? [:] : [start.tab: stack.path])
        _stacks = State(initialValue: start.routes.isEmpty ? [:] : [start.tab: stack])
    }

    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        // Only the tab on show is built, so the list on screen is the one whose `.quickAddEntry` sets
        // `popouts.listContext` for the "+" (its onAppear runs on every switch and every pop).
        let placement = placement
        ZStack(alignment: placement.alignment) {
            // A change of tab fades the new screen in over the old one (`HITMotion.tabSwitch`, brief 58): the stack is identified
            // by its tab, so the old one leaves and the new one arrives through the transition. Only this layer
            // animates: the island has its own motion and popouts are drawn outside the shell. The incoming
            // list's onAppear sets `popouts.listContext` as it is inserted; the outgoing one, fading, sets nothing.
            ZStack {
                stack(for: tab)
                    .compositingGroup() // faded as one picture (`HITMotion.TabSwitch`)
                    .transition(HITMotion.tabSwitchTransition)
                    .zIndex(Double(turns))
                    .id(tab)
            }
            .animation(HITMotion.tabSwitch(reduceMotion: reduceMotion), value: tab)
            // Beside the upright island the rows' type is a step larger (brief 63).
            .environment(\.listIslandPlacement, placement)
            // Lists scroll under the chrome and show through the gaps around the island; the margin
            // keeps their last row reachable. (A safeAreaInset on the stack did not reach the lists
            // inside it on iOS 26: Browse's last row ended behind the island.)
            .companionListMargin(placement.listBottomMargin, besideThePlus: !placement.isSide)
            .modifier(SideMargin(edge: placement == .side(.leading) ? .leading : .trailing,
                                 length: placement.listSideMargin(columnWidth: barColumnWidth(placement))))
            chrome(placement)
            #if DEBUG
            ShellDebugReadout(popouts: popouts)
            #endif
        }
        // The quick-add card docks above the keyboard; the island stays put underneath it.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onGeometryChange(for: BarColumn.self) { BarColumn($0) } action: { bar = $0 }
        .onChange(of: chosen) { _, new in
            // What is open goes with the tap. A card opened after it, before the page has turned, is the person's next step.
            popouts.closeAll()
            turn(to: new)
        }
        // Leaving a tab takes it back to its first screen (brief 63, George: Browse opened on a tab should be
        // gone when you come back to it). Its stack is still fading out, and keeps the frame it left on.
        .onChange(of: tab) { left, new in
            turns += 1
            if chosen != new { chosen = new } // a page Siri, a link or a widget asked for: at once, as the app may not be in front yet
            popToRoot(left)
            report()
        }
        .onReceive(clock) { now = $0 }
        .onReceive(CalendarChange.moments) { now = $0 } // brief 82's follow-up: a new zone or day shows at once, not at the next minute
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
            let screen = (note.object as? UIScreen)?.bounds.height ?? end.maxY
            let up = KeyboardCover.isUp(frameEnd: end, screenHeight: screen)
            if up != keyboardUp { withAnimation(HITMotion.quick(reduceMotion: reduceMotion)) { keyboardUp = up } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if keyboardUp { withAnimation(HITMotion.quick(reduceMotion: reduceMotion)) { keyboardUp = false } }
        }
        // Siri / Shortcuts "Open Today / Inbox / Upcoming" (brief 46).
        .intentRouting(tab: $tab)
        .onAppear {
            // By the bindings alone: a closure over the shell would hold the opener that holds it.
            let paths = $paths, stacks = $stacks, tab = $tab
            browse.open = { [weak browse] screen in
                let tab = tab.wrappedValue
                let depth = paths.wrappedValue[tab]?.count ?? 0
                switch stacks.wrappedValue[tab, default: PhoneStack()].browseStep(from: screen, depth: depth) {
                case .push?: paths.wrappedValue[tab, default: NavigationPath()].append(MobileDestination.browse)
                case .back(let screens)?: paths.wrappedValue[tab]?.removeLast(screens)
                case .search?: browse?.searchRequests += 1
                case nil: break
                }
            }
        }
        #if DEBUG || RESPONSE_PROBE
        .modifier(ProbeHooks(tab: $chosen, open: probeOpen))
        #endif
    }

    #if DEBUG
    /// Brief 168, for UI tests, with `-debugShell YES` only: the list the "+" adds to (`popouts.listContext`), read
    /// from one 1-pt element, `debug-shell` (`MobileTabsKeptUITests`).
    private struct ShellDebugReadout: View {
        let popouts: PopoutController

        var body: some View {
            if UserDefaults.standard.bool(forKey: "debugShell") {
                Text("context=\(String(describing: popouts.listContext))")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("debug-shell")
            }
        }
    }
    #endif

    #if DEBUG || RESPONSE_PROBE
    /// Brief 168: the autopilot's orders (`ResponseAutopilot`), carried out through the shell's own state: a tab as the
    /// island's tap sets it, Settings as the screen menu's sheet shows it.
    private struct ProbeHooks: ViewModifier {
        @Binding var tab: MobileTab
        /// Brief 193: a list opened as Browse's row opens it (a tab's own list: that tab), or Browse itself (nil).
        let open: (SidebarItem?) -> Void
        @Environment(PopoutController.self) private var popouts
        @Environment(\.modelContext) private var context
        @State private var settings: SettingsSheetRequest?

        func body(content: Content) -> some View {
            content
                .onChange(of: ProbeDriver.shared.order) { _, order in
                    switch order?.command {
                    case .tab(let new)?: tab = new
                    case .openSettings?: settings = SettingsSheetRequest()
                    case .closeSettings?: settings = nil
                    case .addTask(let line)?: ProbeDriver.add(line, in: context)
                    case .complete(let title)?: ProbeDriver.complete(title, in: context)
                    case .undo(let title)?: ProbeDriver.undo(title, in: context)
                    case .open(let item)?: open(item)
                    case .browse?: open(nil)
                    case .search(let text)?: ProbeDriver.type(text)
                    default: break
                    }
                }
                .onAppear {
                    let popouts = popouts
                    ProbeDriver.shared.contextReader = { "\(popouts.listContext)" }
                    ProbeDriver.shared.modelContext = context
                }
                .sheet(item: $settings) { request in SettingsView(page: request.page).slateSheet() }
        }
    }
    #endif

    #if DEBUG || RESPONSE_PROBE
    /// The autopilot's "open" (brief 193): a tab's own list switches to that tab; any other list is pushed on the tab on
    /// show behind Browse, as Browse's row pushes it; nil pushes Browse alone.
    private func probeOpen(_ item: SidebarItem?) {
        if let item, let own = ShellPlace.tab(for: item) {
            if own == tab { popToRoot(own) } else { tab = own }
            return
        }
        var path = NavigationPath()
        path.append(MobileDestination.browse)
        if let item { path.append(item) }
        stacks[tab] = PhoneStack()
        paths[tab] = path
    }
    #endif

    /// The system's bar column on the island's side: the safe area on that edge.
    private func barColumnWidth(_ placement: IslandPlacement) -> CGFloat {
        switch placement {
        case .bottom: 0
        case .side(.leading): bar.insets.leading
        case .side: bar.insets.trailing
        }
    }

    /// The outer camera's middle, measured from the bar column's left edge, when the system reports it.
    private func cameraCentre(_ placement: IslandPlacement) -> CGFloat? {
        guard let camera = bar.camera else { return nil }
        return placement == .side(.leading) ? camera.midX + bar.insets.leading : camera.midX - bar.width
    }

    /// The shell's safe area, its width, and the always-on camera (an `occlusion` reserved region, iOS 27.1),
    /// which the system's vertical bar lines up with.
    private struct BarColumn: Equatable {
        var insets = EdgeInsets()
        var width: CGFloat = 0
        var camera: CGRect?

        init() {}

        init(_ proxy: GeometryProxy) {
            insets = proxy.safeAreaInsets
            width = proxy.size.width
            #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                camera = proxy.reservedRegions(kind: .occlusion).first(where: \.isActive)?.frame
            }
            #endif
        }
    }

    @ViewBuilder
    private func chrome(_ placement: IslandPlacement) -> some View {
        switch placement {
        case .bottom:
            VStack(alignment: .trailing, spacing: IslandMetrics.addButtonGap) {
                FloatingAddButton(glass: true) { popouts.openQuickAdd() }
                    .padding(.trailing, IslandMetrics.sideInset)
                tabBar(axis: .horizontal)
            }
        case .side(let edge):
            // Upright in the bar column, the "+" at its foot, standing on the home indicator's gap. The column
            // is the safe area on that edge, so the stack steps out of it; where the column is narrower than the
            // island, the island keeps its width and the lists their margin (`listSideMargin`).
            let column = max(barColumnWidth(placement), IslandMetrics.sideColumnWidth)
            // Out of the way while the keyboard is up (brief 106): the keys covered the "+" and most of the island.
            // Taken out and put back new, as `IslandAddButton` is, never switched off and on in place: after
            // `allowsHitTesting` and `accessibilityHidden` came back the "+" reported the whole column as its frame
            // (a second quick add in a row opened whatever lay under the column's middle instead), and interactive
            // glass ignores the first tap after hit testing returns.
            ZStack {
                if placement.showsChrome(keyboardUp: keyboardUp) {
                    VStack(spacing: IslandMetrics.sideAddButtonGap) {
                        tabBar(axis: .vertical)
                            .overlay(alignment: CompanionPerch.alignment(.island)) { CompanionPerch.island(pushed: !(paths[tab]?.isEmpty ?? true)) }
                        IslandAddButton { popouts.openQuickAdd() }
                    }
                    .transition(.opacity)
                }
            }
            // On the system's centre line: under the camera, as its own controls are.
            .offset(x: IslandPlacement.sideOffset(columnWidth: column, cameraCentre: cameraCentre(placement)))
            .padding(.bottom, IslandMetrics.bottomGap + BarColumnDebug.statusPad)
            .frame(width: column)
            .ignoresSafeArea(.container, edges: edge == .leading ? .leading : .trailing)
            .transition(.opacity)
        }
    }

    private func tabBar(axis: Axis) -> some View {
        MobileTabBar(selection: $chosen, day: Calendar.current.component(.day, from: now), axis: axis) { reselected in
            // Tapping the current tab again goes back to its first screen; on it, to where it opens and then to its top.
            let isPushed = !(paths[reselected] ?? NavigationPath()).isEmpty
            popToRoot(reselected)
            report()
            if !isPushed { PagePlaces.shared.pressedAgain() }
        }
    }

    /// Takes `tab` back to its first screen: re-tapping it, or leaving it for another tab.
    private func popToRoot(_ tab: MobileTab) {
        paths[tab] = nil
        stacks[tab] = nil
    }

    private func path(_ tab: MobileTab) -> Binding<NavigationPath> {
        Binding(get: { paths[tab] ?? NavigationPath() }, set: { path in
            paths[tab] = path
            stacks[tab, default: PhoneStack()].sync(count: path.count)
            report()
        })
    }

    /// A pushed screen is on show on `tab`'s stack, at its path's depth.
    private func appeared(_ route: MobileRoute, on tab: MobileTab) {
        stacks[tab, default: PhoneStack()].appeared(route, depth: paths[tab]?.count ?? 0)
        report()
    }

    /// Shows the page of the tab just tapped, one frame after the island has shown the tap (round 43). Building a page takes
    /// the main thread a tenth of a second and more, in which nothing the app draws moves: with the two together the tap looked
    /// unheard for that long. The island is drawn first and its pill is on its way by itself (`IslandPill`).
    private func turn(to new: MobileTab) {
        guard new != tab else { return }
        nextFrame.run {
            guard chosen == new else { return }
            PagePlaces.shared.keepLive()
            tab = new
        }
    }

    /// Hands `ContentView` where this shell is.
    private func report() {
        let now = ShellPlace(tab: tab, routes: stacks[tab]?.routes ?? [])
        if place != now { place = now }
    }

    @ViewBuilder
    private func stack(for tab: MobileTab) -> some View {
        NavigationStack(path: path(tab)) {
            root(tab)
                .environment(\.mobileChrome, MobileChrome(screen: .tabRoot, browse: browse))
                .navigationDestination(for: SidebarItem.self) { item in
                    ListScreen(item: item)
                        .environment(\.mobileChrome, MobileChrome(screen: .list, browse: browse))
                        .onAppear { appeared(.list(item), on: tab) }
                }
                .navigationDestination(for: MobileDestination.self) { destination in
                    switch destination {
                    case .browse:
                        BrowseView()
                            .environment(\.mobileChrome, MobileChrome(screen: .browse, browse: browse))
                            // Brief 212: search's "All N completed matches" pushes Completed on this stack.
                            .environment(\.pushList) { paths[tab, default: NavigationPath()].append($0) }
                            .onAppear { appeared(.browse, on: tab) }
                    }
                }
        }
    }

    /// The lists' margin on the island's side, only where the bar column is too narrow for it (else the lists'
    /// own margins, untouched).
    private struct SideMargin: ViewModifier {
        let edge: Edge.Set
        let length: CGFloat

        func body(content: Content) -> some View {
            if length > 0 { content.contentMargins(edge, length, for: .automatic) } else { content }
        }
    }

    @ViewBuilder
    private func root(_ tab: MobileTab) -> some View {
        switch tab {
        case .inbox: ListScreen(item: .inbox)
        case .today: ListScreen(item: .today)
        case .flipboard: ListScreen(item: .flipboard)
        case .upcoming: ListScreen(item: .upcoming)
        }
    }
}

/// Runs something once what has just been changed is on its way to the screen.
@MainActor
final class NextFrame {
    private var link: CADisplayLink?
    private var ticks = 0
    private var work: (() -> Void)?

    /// `work` in the frame after the one that shows what was changed before this call, in place of any still waiting.
    func run(_ work: @escaping () -> Void) {
        self.work = work
        ticks = 0
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// The first tick can still come before the change is drawn, in the same frame (it did every other time); the second can't.
    @objc private func tick() {
        ticks += 1
        guard ticks > 1 else { return }
        link?.invalidate()
        link = nil
        let work = work
        self.work = nil
        work?()
    }
}
#endif
