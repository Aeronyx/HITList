import SwiftUI

/// Every screen's trailing toolbar, in one place so the same things sit in the same order on every
/// screen and every platform: the small sync bolt (`SyncBolt`) alone in the empty space, then the
/// controls in one pill (our `ToolbarPill` on the Mac; the system's toolbar group on iPhone and iPad, each glyph a
/// `PillGlyph` image of one width). First the screen's main control (`viewOptions`: the filter-lines view options on a
/// task list and Upcoming, New… on Browse, the flip sound on the Flipboard), on the iPhone then Browse (`BrowseButton`),
/// and last the gear that opens Settings at once (`SettingsGearButton`; brief 99: George, "the top right (...) button on
/// Mac should just be the Settings button"). Every screen passes **one** control for the first slot (brief 184: Upcoming's
/// Layout is a choice inside its view options, not a button beside them), so the pill is the same on every screen of a
/// device (`ScreenPillUITests` and `MacScreenPillTests` measure each).
///
/// The iPhone's three (brief 234; George: "Settings should always be top right and I don't want to move the Browse button
/// around inconsistently"): Settings is always the last and Browse always the one before it, on a tab, on Browse and on
/// every list pushed from it. Until 1.0.2 one place held both, the magnifying glass on a tab and the gear from Browse on.
///
/// The screen's `menu` items (Review Inbox…, Edit Group…, Jump to today, Add Switch…) live in its
/// view-options control, under a divider (`ViewOptionsMenu` and `ScreenOptionButton` read them from
/// `screenMenuItems`), on every platform.
///
/// Where the system's bars run down one edge (the iPhone Duo's outer display, `ScreenControlsPlacement.titleRow`, brief
/// 106) the three leave the system's column for the large title's row: the column is the system's status, Back, the tab
/// island and the "+", and the bolt and the pill (`TitleRowControls`) stand at the trailing end of the title's row, which
/// stays while the list scrolls under it.
///
///     .screenChrome {
///         ViewOptionsMenu { Toggle("Show completed", isOn: $showCompleted) }
///     } menu: {
///         Button { processing = true } label: { Label("Review Inbox…", systemImage: "tray.and.arrow.down") }
///     }
extension View {
    func screenChrome<Options: View, Items: View>(@ViewBuilder viewOptions: @escaping () -> Options,
                                                  @ViewBuilder menu: @escaping () -> Items) -> some View {
        modifier(ScreenChrome(viewOptions: viewOptions, menu: menu))
    }
}

private struct ScreenChrome<Options: View, Items: View>: ViewModifier {
    let viewOptions: () -> Options
    let menu: () -> Items
    @State private var settingsRequest: SettingsSheetRequest?
    #if os(iOS)
    @Environment(\.mobileChrome) private var mobileChrome
    @Environment(\.islandPlacement) private var islandPlacement
    #endif
    #if os(macOS)
    @Environment(SettingsRouter.self) private var settingsRouter: SettingsRouter?
    #endif

    /// Settings: a sheet on iPhone and iPad, the Settings page in this window's detail column on the Mac.
    private func openAppSettings() {
        #if os(iOS)
        settingsRequest = SettingsSheetRequest()
        #else
        settingsRouter?.open()
        #endif
    }

    /// The sync bolt's way in: Settings at iCloud (the sync state, the log, what to do when something doesn't sync).
    private func openSyncSettings() {
        #if os(iOS)
        settingsRequest = SettingsSheetRequest(page: .iCloud)
        #else
        settingsRouter?.open(at: .iCloud)
        #endif
    }

    #if os(iOS)
    private let trailing: ToolbarItemPlacement = .topBarTrailing
    #else
    private let trailing: ToolbarItemPlacement = .automatic
    #endif

    #if os(macOS)
    /// The view-options control and the Settings gear, each the same width whatever its glyph (brief 66), in our capsule.
    /// The pill is the toolbar's last item on the Flipboard, which has no "+", so it keeps 26.7.1's inset from the edge
    /// there.
    private var pill: some View {
        ToolbarPill {
            viewOptions()
                .environment(\.screenMenuItems, AnyView(menu()))
            SettingsGearButton(action: openAppSettings)
        }
        .menuStyle(.button)
        .buttonStyle(ToolbarPillControlStyle())
        .trailingEdgeInset()
    }
    #endif

    #if os(macOS)
    /// The bolt and the pill in one toolbar item (brief 94): a toolbar item takes clicks only inside its own bounds, and
    /// the bolt drawn 12 pt right of an item of its own took them on a 4 pt strip at its left edge. Side by side in one
    /// item, with our spacing, the bolt is drawn exactly where it was and all of it is the item's.
    private var boltAndPill: some View {
        HStack(spacing: ToolbarPillMetrics.boltSpacing) {
            SyncBolt(action: openSyncSettings)
            pill
        }
    }
    #endif

    #if os(iOS)
    private var controlsPlacement: ScreenControlsPlacement {
        ScreenControlsPlacement(islandPlacement: islandPlacement, isPhoneShell: mobileChrome != nil)
    }

    /// The pill's controls, always in this order: the screen's own, Browse on the iPhone, Settings.
    @ViewBuilder
    private var pillControls: some View {
        viewOptions()
            .environment(\.screenMenuItems, AnyView(menu()))
        if let mobileChrome {
            BrowseButton(screen: mobileChrome.screen) { mobileChrome.browse?.open(mobileChrome.screen) }
        }
        SettingsGearButton(action: openAppSettings)
    }

    /// The bolt in the system's bar, with the place Browse's first-run tip hangs from.
    private var toolbarBolt: some View {
        SyncBolt(action: openSyncSettings)
            .background { if mobileChrome?.screen == .tabRoot { BrowseTipAnchor() } }
    }

    /// The bolt and the pill in the large title's row (brief 106), for `.titleRow`.
    private var titleRowControls: some View {
        TitleRowControls { SyncBolt(action: openSyncSettings) } controls: { pillControls }
    }

    @ToolbarContentBuilder
    private var phoneToolbar: some ToolbarContent {
        if controlsPlacement == .titleRow {
            // Where the bars stand in a column the system draws a screen's first plain trailing item in the large
            // title's row, and shortens the title for it; the rest it stacks down the column. So the bolt and the pill
            // are that one item. (Drawn by us over the title's row instead, they took no taps: the navigation bar,
            // in front of the screen, kept them.)
            if #available(iOS 26, *) {
                ToolbarItem(placement: trailing) { titleRowControls }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: trailing) { titleRowControls }
            }
        } else {
            // The bolt stands apart from the controls: on iOS 26 that means outside the toolbar's shared glass;
            // before, toolbar items have no shared background anyway.
            if #available(iOS 26, *) {
                ToolbarItem(placement: trailing) { toolbarBolt }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: trailing) { toolbarBolt }
            }
            // The system's own group (its glass, taps, hover, Large Content Viewer and plain glyphs without glass), each
            // glyph on one width of image (`PillGlyph`, brief 184) so the system makes every control, and the pill, one width.
            ToolbarItemGroup(placement: trailing) {
                pillControls
                    .environment(\.pillGlyphs, true)
            }
        }
    }
    #endif

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            // The title's row stays while the list scrolls under it, so the controls in it can always be reached.
            .modifier(PinsTheTitleRow(isOn: controlsPlacement == .titleRow))
            .toolbar { phoneToolbar }
            .sheet(item: $settingsRequest) { request in SettingsView(page: request.page).slateSheet() }
            #else
            .toolbar {
                // Our own capsule around the two controls, with the toolbar's shared glass hidden for it (brief 70): the
                // glass was an outline on 26.7.1 and filled grey on 27.2. macOS 15 has no shared glass. The bolt shares
                // its item (`boltAndPill`).
                if #available(macOS 26, *) {
                    ToolbarItem(placement: trailing) { boltAndPill }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: trailing) { boltAndPill }
                }
            }
            #endif
    }
}

/// The view-options control: "Show completed", sort and the like, behind the filter-lines icon. The screen's
/// former "…" items follow under a divider (`screenMenuItems`).
struct ViewOptionsMenu<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.screenMenuItems) private var screenItems

    var body: some View {
        // Give every item an icon: macOS 26 lines a menu's titles up only within each group between dividers (an icon
        // in one group and none in the other left "Show completed" 17 pt left of "Edit Group…", brief 99).
        Menu {
            content
            if let screenItems { Section { screenItems } }
        } label: {
            PillIcon(title: "View options", systemImage: "line.3.horizontal.decrease")
                .labelStyle(.iconOnly)
                #if os(macOS)
                .foregroundStyle(ToolbarPillMetrics.menuGlyph)
                #endif
        }
        .menuIndicator(.hidden)
        .help("View options")
        .accessibilityIdentifier("viewOptions")
    }
}

/// The gear, the pill's last control on every platform (brief 99; it was a "…" holding the screen's actions,
/// Settings… and the version): Settings at once, no menu. In the menus' accent on the Mac, so the pill reads as it did
/// with the "…". ⌘, and the sidebar's own Settings row are unchanged.
struct SettingsGearButton: View {
    let action: () -> Void
    private let control = MobileTopControl.settings

    var body: some View {
        Button(action: action) {
            #if os(macOS)
            Image(systemName: control.symbol)
                .foregroundStyle(ToolbarPillMetrics.menuGlyph)
                .updateMark(AppUpdateMark.isShown)
            #else
            PillIcon(title: control.title, systemImage: control.symbol, role: .button, isMarked: AppUpdateMark.isShown)
                .labelStyle(.iconOnly)
            #endif
        }
        #if os(iOS)
        .largeContent(control.symbol, control.title)
        #endif
        .accessibilityLabel(control.title)
        .accessibilityValue(AppUpdateMark.isShown ? AppUpdateMark.words : "")
        .accessibilityIdentifier(control.identifier)
        .help(control.title)
    }
}

/// A pill control's glyph. In the iPhone's and iPad's toolbar group (`pillGlyphs`) it is `PillGlyph`'s image, so the
/// system gives every control one width; everywhere else (the Mac, the Duo's title row) the symbol as it always was.
/// `role` says how 0.9.20's system drew it: a menu's glyph (the screen's control) at medium weight in the system's paler
/// tint, a button's (the magnifying glass, the gear) at regular weight in the accent.
struct PillIcon: View {
    let title: String
    let systemImage: String
    var role: PillGlyphRole = .menu
    /// The update's dot at its shoulder (`AppUpdateMark`).
    var isMarked = false
    @Environment(\.pillGlyphs) private var pillGlyphs
    #if os(iOS)
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.displayScale) private var displayScale
    #endif

    var body: some View {
        #if os(iOS)
        if pillGlyphs {
            let look = PillGlyph.Look(role: role, bold: legibilityWeight == .bold, scale: displayScale,
                                      accent: UIColor(Theme.accent), isMarked: isMarked)
            Label {
                Text(title)
            } icon: {
                Image(uiImage: PillGlyph.image(systemImage, look: look))
            }
            // Held at the accessibility text sizes the system's Large Content Viewer shows the symbol large, with the
            // label's name under it.
        } else {
            Label(title, systemImage: systemImage).updateMark(isMarked)
        }
        #else
        Label(title, systemImage: systemImage)
        #endif
    }
}

/// How 0.9.20's toolbar group drew a pill glyph.
enum PillGlyphRole: Hashable {
    /// A menu's glyph (the screen's control): medium weight, in the system's paler tint (a template image gets it).
    case menu
    /// A button's (the magnifying glass, the gear): regular weight, in the accent (an image drawn in the accent).
    case button
}

extension EnvironmentValues {
    /// Set by `screenChrome` on the iPhone's and iPad's toolbar group: the pill's glyphs are `PillGlyph`'s.
    @Entry var pillGlyphs = false
}

#if os(iOS)
/// The pill's glyphs on iPhone and iPad (brief 184; George, 2026-12-01: "the top right button box on iOS should be a
/// consistent width"). The system's toolbar group makes each control as wide as its image's alignment rectangle plus
/// 14 pt (on an iPhone 16 the filter lines 41.3, the magnifying glass 39.7, the gear 41, Browse's New 44.7, the flip
/// speaker 45), and it ignores a frame given to an item, but it keeps an image's alignment rectangle. So each glyph is
/// the symbol itself, as the system drew it, on an alignment rectangle of one width: every control is as wide as the
/// next and the pill the same on every screen. A glyph wider than its rectangle hangs over it evenly, into the system's
/// 14 pt. Being the symbol, it is drawn by the system at the screen's scale, takes Bold Text's step as a symbol does, and
/// shows large in the Large Content Viewer; the system keeps its glass, taps, hover and what it draws without glass.
enum PillGlyph {
    /// Every glyph that stands in the pill, and its role.
    static let glyphs: [(name: String, role: PillGlyphRole)] = [
        ("line.3.horizontal.decrease", .menu), ("speaker.wave.2", .menu), ("speaker.slash", .menu),
        ("folder.badge.plus", .menu), (MobileTopControl.browse.symbol, .button), (MobileTopControl.settings.symbol, .button),
    ]
    /// The toolbar's glyph size.
    static let pointSize: CGFloat = 17
    /// From the middle of one glyph to the middle of the next (brief 234; George: "spaced slightly too far apart"). It was
    /// 61. The one number to change, and 52 is as close as the system's group goes: it makes no control narrower than
    /// 36 pt and keeps 16 between two (with its margins removed, iOS 27's `contentMarginsRemoved`, 44 and 8: 52 again).
    static let spacing: CGFloat = 52
    /// What the system keeps between two controls of a group.
    static let systemGap: CGFloat = 16
    /// What the system adds to an image's alignment width for a toolbar item (41.33 for the filter lines' 27.33).
    static let itemPadding: CGFloat = 14
    /// Every control's width. (Its half of the gaps beside it takes taps too: 52 pt in all.)
    static var itemWidth: CGFloat { spacing - systemGap }
    /// The alignment rectangle's width every glyph is centred in.
    static var alignmentWidth: CGFloat { itemWidth - itemPadding }

    /// How a glyph is drawn: its role, Bold Text, the screen's scale and the theme's accent (a button's colour). The
    /// cache is keyed by all of them, so a change of any (Bold Text switched while the app is open, a 2x iPad, a theme)
    /// makes the image afresh.
    struct Look: Hashable {
        var role: PillGlyphRole
        var bold = false
        var scale: CGFloat = 3
        var accent: UIColor = .systemBlue
        var isMarked = false

        var weight: UIImage.SymbolWeight { PillGlyph.weight(role, bold: bold) }

        func hash(into hasher: inout Hasher) {
            hasher.combine(role)
            hasher.combine(bold)
            hasher.combine(scale)
            hasher.combine(isMarked)
            if role == .button { hasher.combine(accent.description) }
        }

        static func == (a: Look, b: Look) -> Bool {
            a.role == b.role && a.bold == b.bold && a.scale == b.scale && a.isMarked == b.isMarked
                && (a.role == .menu || a.accent.description == b.accent.description)
        }
    }

    /// The weight each role is asked for. 0.9.20's system drew the menus' glyphs at medium and the buttons' at regular;
    /// under Bold Text the menus' at black and the buttons' at semibold (measured on its pictures: the filter lines' item
    /// 41.33 → 42.33 pt, New's 44.67 → 45.67, their ink nearly doubled; the magnifying glass 39.67 → 40, the gear
    /// 41 → 41.33). A symbol takes Bold Text's own step of two weights wherever it is drawn, so under Bold Text the menus'
    /// is asked for at bold (bold and the step make black) and the buttons' stays regular (regular and the step make
    /// semibold).
    static func weight(_ role: PillGlyphRole, bold: Bool = false) -> UIImage.SymbolWeight {
        switch (role, bold) {
        case (.menu, false): .medium
        case (.menu, true): .bold
        case (.button, _): .regular
        }
    }

    /// The symbol as the system will draw it: the look's weight, Bold Text's step when it is on, the screen's scale.
    static func symbol(_ name: String, look: Look) -> UIImage? {
        let traits = UITraitCollection {
            $0.legibilityWeight = look.bold ? .bold : .regular
            $0.displayScale = look.scale
        }
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: look.weight, scale: .large)
            .withTraitCollection(traits)
        return UIImage(systemName: name, withConfiguration: configuration)
    }

    static func symbol(_ name: String, role: PillGlyphRole) -> UIImage? { symbol(name, look: Look(role: role)) }

    /// How far the symbol's alignment rectangle is widened on its left and right to reach `alignmentWidth` (narrowed, where
    /// negative), the left on the screen's pixel grid (so the glyph is drawn as sharp as before) and the right taking the rest.
    static func widening(of symbol: UIImage, scale: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let insets = symbol.alignmentRectInsets
        let alignment = symbol.size.width - insets.left - insets.right
        // (A hair added before rounding down: 8 pixels must not come out as 7.999.)
        let left = ((alignmentWidth - alignment) / 2 * scale + 0.001).rounded(.down) / scale
        return (left, alignmentWidth - alignment - left)
    }

    nonisolated(unsafe) private static var cache: [CacheKey: UIImage] = [:]

    struct CacheKey: Hashable {
        let name: String
        let look: Look
    }

    /// Whether `name` in `look` has been drawn and kept.
    static func isCached(_ name: String, look: Look) -> Bool { cache[CacheKey(name: name, look: look)] != nil }

    /// `name` as the pill shows it: the symbol, its alignment rectangle `alignmentWidth` wide. A menu's is a template (the
    /// system tints it paler, as it tinted 0.9.20's menu glyphs); a button's is drawn in the accent.
    static func image(_ name: String, look: Look) -> UIImage {
        let key = CacheKey(name: name, look: look)
        if let cached = cache[key] { return cached }
        guard let symbol = symbol(name, look: look) else { return UIImage() }
        let insets = symbol.alignmentRectInsets
        let widening = widening(of: symbol, scale: look.scale)
        let tinted = look.role == .button ? symbol.withTintColor(look.accent, renderingMode: .alwaysOriginal)
            : symbol.withRenderingMode(.alwaysTemplate)
        let aligned = tinted.withAlignmentRectInsets(UIEdgeInsets(top: insets.top, left: insets.left - widening.left,
                                                                  bottom: insets.bottom, right: insets.right - widening.right))
        let image = look.isMarked ? AppUpdateMark.marked(aligned, scale: look.scale) : aligned
        cache[key] = image
        return image
    }

    static func image(_ name: String, role: PillGlyphRole, accent: UIColor) -> UIImage {
        image(name, look: Look(role: role, accent: accent))
    }
}
#endif

/// A screen's view-options control when it is a single action rather than a menu (the Flipboard's flip
/// sound): a plain button, or, where the screen has items of its own (`screenMenuItems`: the Flipboard's Add
/// Switch… and New Switchboard…), a menu whose click or tap still runs the action and whose long press shows
/// those items.
struct ScreenOptionButton<Label: View>: View {
    var action: () -> Void
    @ViewBuilder var label: Label
    @Environment(\.screenMenuItems) private var screenItems

    var body: some View {
        if let screenItems {
            Menu { screenItems } label: {
                label
                    #if os(macOS)
                    .foregroundStyle(ToolbarPillMetrics.buttonGlyph)
                    #endif
            } primaryAction: { action() }
                .menuIndicator(.hidden)
        } else {
            Button(action: action) {
                label
                    #if os(macOS)
                    .foregroundStyle(ToolbarPillMetrics.buttonGlyph)
                    #endif
            }
        }
    }
}

/// The trailing pill's controls on the Mac (brief 66): each takes the same frame whatever its glyph, so the pill
/// keeps its width from screen to screen (the Flipboard's speaker is wider than the filter lines and pushed the pill
/// out to the left). 34 pt holds the widest glyph, `speaker.wave.2`, with room either side, and makes the pill
/// 67.5 pt on every screen (it was 71 on a list and 74 on the Flipboard). Inside the toolbar's shared glass a taller
/// item was scaled down to fit; the pill is ours now (brief 70, `ToolbarPill`), outside the glass, and each control is
/// its full height.
enum ScreenControlMetrics {
    static let width: CGFloat = 34
    static let height: CGFloat = 36
}

extension View {
    /// `ScreenControlMetrics`' frame on the Mac; as it was on iPhone and iPad.
    func screenControlFrame() -> some View {
        #if os(macOS)
        frame(width: ScreenControlMetrics.width, height: ScreenControlMetrics.height)
        #else
        self
        #endif
    }
}

// MARK: - Browse and Settings at the top right (briefs 35 and 234)

/// The iPhone's two controls that are the same on every screen, and the gear of every platform: their look and words.
enum MobileTopControl: Equatable {
    case browse, settings

    var symbol: String {
        switch self {
        case .browse: "magnifyingglass"
        case .settings: "gearshape"
        }
    }

    /// The accessibility label and help.
    var title: String {
        switch self {
        case .browse: "Browse"
        case .settings: "Settings"
        }
    }

    var identifier: String {
        switch self {
        case .browse: "browseButton"
        case .settings: "settingsButton"
        }
    }
}

/// Which of the iPhone's screens this is.
enum MobileScreenKind: Equatable {
    /// A tab's first screen.
    case tabRoot
    case browse
    /// A list pushed from Browse.
    case list
}

/// Set by `MobileShell` on each screen it shows; nil on iPad and the Mac, whose sidebar stands where Browse would.
struct MobileChrome: Equatable {
    var screen: MobileScreenKind
    /// The way to Browse, which the magnifying glass takes. The shell's own object, not a closure: an environment value with a
    /// closure in it is never the same twice, and the toolbar was built again each time the shell was drawn (round 43).
    var browse: BrowseOpener?

    static func == (a: Self, b: Self) -> Bool { a.screen == b.screen && a.browse === b.browse }
}

/// The magnifying glass's way to Browse, from wherever on the tab's stack it is tapped (`MobileShell` says how, by
/// `PhoneStack.browseStep`): Browse is pushed, gone back to, or, on Browse itself, asked for its search field.
@MainActor @Observable
final class BrowseOpener {
    @ObservationIgnored var open: (MobileScreenKind) -> Void = { _ in }
    /// Counts the times the magnifying glass was tapped on Browse itself, for its search field to take the caret
    /// (`HITField.focusRequests`). Only Browse reads it.
    var searchRequests = 0
}

extension EnvironmentValues {
    @Entry var mobileChrome: MobileChrome?
    /// The screen's `screenChrome` menu items, for its view-options control.
    @Entry var screenMenuItems: AnyView?
}

#if os(iOS)
/// The magnifying glass, always the one before Settings: to Browse, and on Browse to its search field.
private struct BrowseButton: View {
    let screen: MobileScreenKind
    let action: () -> Void
    private let control = MobileTopControl.browse
    @Environment(\.pillGlyphs) private var inToolbarGroup

    var body: some View {
        // On Browse the tap goes to the search field, and that is what VoiceOver says there.
        let title = screen == .browse ? "Search" : control.title
        Button {
            // Whoever uses it needs no telling.
            if screen == .tabRoot { HITTip(.browse).invalidate(reason: .actionPerformed) }
            action()
        } label: {
            PillIcon(title: title, systemImage: control.symbol, role: .button).labelStyle(.iconOnly)
        }
        .hitTip(screen == .tabRoot && !inToolbarGroup ? HITTip(.browse) : nil)
        .largeContent(control.symbol, title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(control.identifier)
        .help(title)
    }
}

/// Where Browse's first-run tip hangs in the system's bar: an empty place as large as the magnifying glass's control, lying
/// under it. The button can't carry the tip itself: TipKit shows none on a bar button with a `Label`, and with a bare
/// image, which it takes, the system goes by the image's full width and the glass came out wider than its neighbours. So
/// the tip belongs to the bolt, which is a view of ours in the same bar, two places before the glass.
private struct BrowseTipAnchor: View {
    /// On its side the Duo's outer display stacks the same items down a column: the glass is two places below the bolt.
    @Environment(\.barColumnSide) private var column

    var body: some View {
        let toTheGlass = 2 * PillGlyph.spacing
        Color.clear
            .frame(width: PillGlyph.itemWidth, height: PillGlyph.itemWidth)
            .hitTip(HITTip(.browse))
            .offset(x: column.stops == nil ? toTheGlass : 0, y: column.stops == nil ? 0 : toTheGlass)
            .accessibilityHidden(true)
    }
}

private extension View {
    /// Held at the accessibility text sizes: the glyph large with its name, as the other controls' viewers show.
    func largeContent(_ symbol: String, _ title: String) -> some View {
        accessibilityShowsLargeContentViewer {
            Image(systemName: symbol)
            Text(title)
        }
    }
}
#endif

// MARK: - The title row's controls (brief 106)

/// Where a screen's own controls (the bolt, the view options, the magnifying glass and the gear) stand.
enum ScreenControlsPlacement: Equatable {
    /// In the system's toolbar: the top bar on every iPhone, the toolbar on the iPad and the Mac.
    case toolbar
    /// At the trailing end of the large title's row, which stays while the list scrolls (`TitleRowControls`): where the
    /// system's bars stand in a column down one edge (the iPhone Duo's outer display). That column has room for the
    /// system's status, Back, the tab island and the "+", and no more: the system stacked the pill under Back, onto the
    /// island's top cell on every pushed screen and, with a call widening the camera island, on every screen
    /// (`BarColumnBudget`). The bolt stands with the pill, as on every other iPhone, rather than in the title's row alone.
    case titleRow

    init(islandPlacement: IslandPlacement, isPhoneShell: Bool) {
        self = isPhoneShell && islandPlacement.isSide ? .titleRow : .toolbar
    }

    /// Whether the system's bar column holds the screen's controls.
    var inSystemColumn: Bool { self == .toolbar }

    /// `.titleRow`: the point-high, still scroll view above the screen's list that keeps the title's row from folding away.
    static let titleRowAnchor: CGFloat = 1

    /// Whether the large title's row stays while the list scrolls under it.
    var pinsTitleRow: Bool { self == .titleRow }
}

extension EnvironmentValues {
    /// Where the controls stand in the large title's row (`.titleRow`), a screen's own control shown first in their item,
    /// at the bolt's gap: Browse's profile picture (brief 115). Nil elsewhere.
    @Entry var titleRowLeading: AnyView? = nil
}

/// The title row's controls, measured (`MobileChromeTests` pins them). The pill is the toolbar's, drawn by us: three
/// targets side by side in a glass capsule, the glyphs at the toolbar's 17 pt.
enum TitleRowControlMetrics {
    static let controls = 3
    /// Each control's target. 40 pt wide rather than 44: the targets touch, so nothing lies between them to miss, and
    /// three of 44 left the longest titles ("Completed", 183 pt) no room beside them.
    static let control = CGSize(width: 40, height: 44)
    /// Inside the capsule, before the first glyph's target and after the last.
    static let pillPadding: CGFloat = 4
    static var pillWidth: CGFloat { CGFloat(controls) * control.width + 2 * pillPadding }
    static var pillHeight: CGFloat { control.height }
    /// From the bolt's frame to the pill: the bolt reads as the pill's neighbour, not a control in it.
    static let boltGap: CGFloat = 6
    /// After the pill, inside the item: the system sets the title row's last item against the bar column's edge, 3 pt
    /// from the island; this keeps the pill on the rows' trailing side instead.
    static let trailing: CGFloat = 12
    /// The item's width: the bolt, its gap, the pill and the room after it.
    static var width: CGFloat { SyncBolt.frame.width + boltGap + pillWidth + trailing }
    /// The glyphs: the system toolbar's size on iPhone.
    static let glyphSize: CGFloat = 17
}

#if os(iOS)
/// The bolt and the pill (`ScreenControlsPlacement.titleRow`): the system's title-row item, so the system lays it out
/// beside the large title (shortening a long title before it), takes its taps and reads it to VoiceOver after Back and
/// the title. The pill is glass, as the island and the system's own controls in the column are.
struct TitleRowControls<Bolt: View, Controls: View>: View {
    @ViewBuilder var bolt: Bolt
    @ViewBuilder var controls: Controls
    /// A screen's own first control (Browse's profile picture), the bolt's gap before the bolt.
    @Environment(\.titleRowLeading) private var leading

    var body: some View {
        let capsule = Capsule(style: .continuous)
        HStack(spacing: TitleRowControlMetrics.boltGap) {
            if let leading { leading }
            bolt
                // The bolt is drawn `SyncBolt.nudge` right of its slot for the toolbar's spacing; here it has our own.
                .offset(x: -SyncBolt.nudge)
            HStack(spacing: 0) { controls }
            .menuStyle(.button)
            .buttonStyle(TitleRowControlStyle())
            .padding(.horizontal, TitleRowControlMetrics.pillPadding)
            .frame(height: TitleRowControlMetrics.pillHeight)
            .hitGlass(in: capsule, tint: Theme.surface.opacity(0.6), fallback: Theme.surface, fallbackShadow: .chrome)
            .overlay { capsule.strokeBorder(Theme.separator, lineWidth: 0.5).allowsHitTesting(false) }
            .contentShape(capsule)
        }
        .padding(.trailing, TitleRowControlMetrics.trailing)
    }
}

/// Each control in the title row's pill: its glyph at the toolbar's size in the accent, its target, a soft dip while
/// pressed. Used for the menus too (`.menuStyle(.button)`), so no system bezel is drawn around them.
private struct TitleRowControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: TitleRowControlMetrics.glyphSize))
            .imageScale(.medium)
            .foregroundStyle(Theme.accent)
            .frame(width: TitleRowControlMetrics.control.width, height: TitleRowControlMetrics.control.height)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
            .animation(HITMotion.quick, value: configuration.isPressed)
    }
}

/// Keeps the large title's row on screen while the list scrolls (`.titleRow`): the navigation bar folds its large title
/// away with the scroll view at the top of the screen. Here that is a point-high scroll view that never scrolls, so the
/// title and the controls in its row stay where they are while the list under it scrolls, as Browse's search field and
/// Upcoming's week strip already kept theirs. (A point of nothing above the list was enough for a `List`; the
/// Flipboard's `ScrollView` still took the bar with it.) The list starts a point lower; at rest nothing else moves. The
/// screen's background goes up under the title again from here (the list's no longer reaches the bar: the title's row
/// was black).
private struct PinsTheTitleRow: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn {
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    Color.clear.frame(height: ScreenControlsPlacement.titleRowAnchor)
                }
                .frame(height: ScreenControlsPlacement.titleRowAnchor)
                .scrollDisabled(true)
                .scrollIndicators(.hidden)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                content
            }
            .background(Theme.background)
        } else {
            content
        }
    }
}
#endif
