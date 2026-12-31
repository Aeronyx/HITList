import SwiftUI
#if os(macOS)
import AppKit
#endif

// The popouts' chip pickers. A chip says what it opens with `pickerAnchor(_:isPresented:content:)`; the
// popout's root says where cards are drawn with `pickerOverlay()`, once.
//
// Mac: the open card is drawn inside the window, never as an `NSPopover` (which hangs past the window's
// edge). It sits below its chip (above it when there is no room), clamped inside the window
// (`PickerPlacement`), in `Theme.surface` or Liquid Glass with a hairline border, 14 pt corners and a soft
// shadow. Click outside, Escape and picking close it; Tab moves into it. The popout panel clips what it
// draws, so the card is not drawn by the popout itself: `pickerOverlay()` resolves the chip's anchor and
// hands the card to one transparent layer over the window's content (`PickerLayerHost`). A row of a list
// has no popout around it and hands its card to the layer itself (`pickerPopover`).
//
// The date menu (brief 242) is a menu there: it has the keys at once (`PickerKeys`), stays where it opened
// through its steps and never covers the task's title (`PickerPlacement.menu`).
//
// iPhone and iPad: the same cards as SwiftUI popovers (a popover on iPhone too), and the date menu on an
// iPhone as a sheet from the bottom, under the thumb (`PickerSheet.swift`).

/// Which picker a chip opens; it decides the card's width.
enum PickerKind: Hashable, CaseIterable {
    /// `month`: a calendar alone, to jump to a day (Upcoming's board).
    case date, deadline, month, priority, reminder, group, labels, repeating, location

    /// The date menu: it has steps, and on the Mac the keys.
    var isMenu: Bool { self == .date || self == .deadline }

    /// The height kept for the date menu where it opens: as many rows as it may have there, and the calendar.
    var menuHeight: CGFloat { DateMenuMetrics.reserve(rows: self == .date ? 8 : 6, hasTitle: self == .deadline) }

    /// The date menu on a phone comes from the bottom of the screen, under the thumb (brief 242); every other card, and all of them on an
    /// iPad, from its chip.
    func isSheet(in width: UserInterfaceSizeClass?) -> Bool { isMenu && width != .regular }

    /// Every card fits well inside the 560 pt panel.
    var width: CGFloat {
        switch self {
        case .date, .deadline: DateMenuMetrics.width
        #if os(macOS)
        case .month: 344
        #else
        case .month: 360
        #endif
        // iPhone: the regular layout's two columns hold "In 15 minutes" and "Later today…" whole inside its 16 pt insets
        // (brief 114; at 300 they were cut to "In 15 minut…"). The Mac's smaller type fits 300.
        #if os(macOS)
        case .reminder: 300
        #else
        case .reminder: 320
        #endif
        case .location: 300
        case .priority, .group, .labels: 280
        // The Repeat menu's longest choices ("Every 2 weeks on Wednesday") and Custom's Daily · Weekly · Monthly ·
        // Yearly, whole at each platform's control size (brief 97).
        #if os(macOS)
        case .repeating: 320
        #else
        case .repeating: 360
        #endif
        }
    }

    /// iPhone: about how tall the card is in its regular layout at the default text size (measured on the iPhone Duo
    /// simulator); with less room beside its chip a card takes its short layout (`isShort`).
    var phoneHeight: CGFloat {
        switch self {
        // On an iPad: every row the menu may have (an iPhone's sheet has all the screen).
        case .date, .deadline: menuHeight
        case .month: 280
        case .reminder: 491
        case .priority: 90
        case .group, .labels: 352
        case .repeating: 410
        case .location: 140
        }
    }

    /// The Group and labels cards scroll their own lists under a search field that stays put.
    var selfScrolls: Bool { self == .group || self == .labels }

    /// The card has less room beside its chip than its regular layout takes (iPhone; never where `room` is nil).
    func isShort(room: CGFloat?) -> Bool {
        guard let room else { return false }
        return room < phoneHeight
    }

    /// The card's width with `room` beside its chip: the Reminder card's short layout is wider, for its three offsets to a
    /// row (brief 107).
    func width(room: CGFloat?) -> CGFloat {
        self == .reminder && isShort(room: room) ? 360 : width
    }
}

extension View {
    /// Opens `content` as this chip's picker card while `isPresented` is true. Needs a `pickerOverlay()`
    /// further up (the popout's root) on the Mac.
    func pickerAnchor<Card: View>(_ kind: PickerKind, isPresented: Binding<Bool>,
                                  @ViewBuilder content: @escaping () -> Card) -> some View {
        modifier(PickerAnchorModifier(kind: kind, isPresented: isPresented, card: content))
    }

    /// Opens `content` as a picker card on something that is not a popout's chip, where nothing draws a picker layer
    /// (a task row's Reschedule on every list, brief 196). iPhone and iPad: exactly a chip's (`pickerAnchor`). Mac: the
    /// same card in the window, handed to the window's layer by the row itself; it hangs under the row, by the mouse
    /// that asked for it, and never covers the row.
    ///
    /// `probes` false leaves out what stands behind the anchor to say where it is (a UIKit or AppKit view) until it is
    /// wanted: a row asks for it only once it is to open its card (`RowCalendarOpener.armed`), and it must be in place a
    /// moment before the card is asked for, or the card has no place to go by.
    func pickerPopover<Card: View>(_ kind: PickerKind, isPresented: Binding<Bool>, probes: Bool = true,
                                   @ViewBuilder content: @escaping () -> Card) -> some View {
        #if os(macOS)
        modifier(PickerRowModifier(kind: kind, isPresented: isPresented, isReady: probes, card: content))
        #else
        modifier(PickerAnchorModifier(kind: kind, isPresented: isPresented, probes: probes, card: content))
        #endif
    }

    /// Draws the open picker card of any `pickerAnchor` inside this view. Apply once, at the popout's root.
    func pickerOverlay() -> some View {
        modifier(PickerOverlayModifier())
    }

    /// A picker card's frame: `width` wide (nil: the card's own width), slate (or glass) in a 14 pt rounded rectangle,
    /// hairline border, soft shadow. `isSolid`: slate whatever the effects, for a card that is read from top to bottom.
    func pickerCardChrome(width: CGFloat?, isSolid: Bool = false) -> some View {
        modifier(PickerCardChrome(width: width, isSolid: isSolid))
    }
}

extension View {
    /// The task's title, which the date menu keeps off on the Mac (a title with the reminder list on "!" says so by itself).
    func pickerTitle() -> some View {
        #if os(macOS)
        anchorPreference(key: PickerWishesKey.self, value: .bounds) { PickerWishes(title: $0) }
        #else
        self
        #endif
    }

    /// The words of a chip that is wider than they are: on the Mac the date menu may stand beside them.
    func pickerWords() -> some View {
        #if os(macOS)
        anchorPreference(key: PickerWishesKey.self, value: .bounds) { PickerWishes(words: $0) }
        #else
        self
        #endif
    }
}

/// Bumped when Tab moves into the open card; a card focuses its main control when it changes.
private struct PickerFocusRequestKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var pickerFocusRequest: Int {
        get { self[PickerFocusRequestKey.self] }
        set { self[PickerFocusRequestKey.self] = newValue }
    }
}

struct PickerCardChrome: ViewModifier {
    var width: CGFloat?
    /// The date menu: over the editor's pills and rows the glass showed their smudges between its lines, and in a window that is not in
    /// front it went gray and swallowed the hairlines.
    var isSolid = false

    static let shadow = HITGlassShadow(opacity: 0.4, radius: 18, y: 8)

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: HITRadius.card, style: .continuous)
        let card = content.frame(width: width).clipShape(shape)
        Group {
            if isSolid {
                card.background {
                    shape.fill(Theme.surface)
                        .shadow(color: .black.opacity(Self.shadow.opacity), radius: Self.shadow.radius, y: Self.shadow.y)
                }
            } else {
                card.hitGlass(in: shape, tint: Theme.surface.opacity(0.9), fallback: Theme.surface, fallbackShadow: Self.shadow)
            }
        }
        .overlay(shape.strokeBorder(Theme.separator, lineWidth: 1))
    }
}

/// iPhone and iPad: the height the open picker card has on its side of the chip (`PhonePickerPlacement`), for a card
/// with a short layout to take it. Nil on the Mac, whose in-window cards are placed by `PickerPlacement`, but for the
/// date menu, which scrolls past it, and in an iPhone's sheet, which has the screen.
private struct PickerRoomKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

/// The popout drops with the keyboard as one of its chips opens a card (quick add's oval): the card is placed for where
/// the chip will be once it has (brief 107). The value is the bottom safe area the popout stands on, which the keyboard's
/// height includes: the popout drops by the keyboard's height less it. Nil: the popout stays where it is.
private struct PickerSettleInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    var pickerRoom: CGFloat? {
        get { self[PickerRoomKey.self] }
        set { self[PickerRoomKey.self] = newValue }
    }

    var pickerSettleInset: CGFloat? {
        get { self[PickerSettleInsetKey.self] }
        set { self[PickerSettleInsetKey.self] = newValue }
    }
}

// MARK: - iPhone / iPad: popovers

#if !os(macOS)
private struct PickerAnchorModifier<Card: View>: ViewModifier {
    let kind: PickerKind
    @Binding var isPresented: Bool
    /// The anchor probe behind the anchor; false only for a row that has not asked for its calendar (`pickerPopover`).
    var probes = true
    let card: () -> Card

    @Environment(\.pickerSettleInset) private var settleInset
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The chip's own view in UIKit, which knows where it is in the window.
    @State private var probe = PickerAnchorProbe()
    /// The side and room the open card was given, kept while it is open so it never flips under the finger.
    @State private var opened: PhonePickerPlacement.Result?

    private var isSheet: Bool { kind.isSheet(in: sizeClass) }

    func body(content: Content) -> some View {
        // By the room there is, on every width: the Duo's inner display held on its side is 669 pt tall, regular width
        // with no island, and its quick add cards fell off the bottom as the outer display's did (session 108). On an
        // iPad the roomier side is the one the system took, with the room to spare.
        let placement = isSheet ? nil : opened ?? probe.placement(for: kind, settleInset: settleInset)
        content
            // Hidden from accessibility: with the chip's identifier passed down to it, it stood beside the chip's
            // button as a second element of the same name that cannot be tapped (brief 114, quick add's wrapping row).
            .background {
                if probes { PickerChipReveal(isPresented: isPresented, probe: probe).accessibilityHidden(true) }
            }
            // `arrowEdge` is the card's own edge that carries the arrow: its top for a card below the chip (measured on
            // the iPhone Duo simulator, iOS 27.1).
            .popover(isPresented: $isPresented, arrowEdge: placement.map { $0.edge == .below ? .top : .bottom }) {
                if isSheet {
                    // Quick add's card stands on the keyboard, whose place the sheet takes.
                    PickerSheet(takesTheKeyboardsPlace: settleInset != nil, card: card)
                } else {
                    PickerPopoverCard(kind: kind, room: placement?.room, widest: placement?.width, card: card)
                        .presentationBackground(Theme.surface)
                        .presentationCompactAdaptation(.popover)
                }
            }
            .onChange(of: isPresented) { _, open in
                opened = open ? placement : nil
                // As the sheet starts, not once it is there: the card goes with it.
                if isSheet, settleInset != nil {
                    if open { KeyboardObserver.shared.sheetComes() } else { KeyboardObserver.shared.sheetGoes() }
                }
            }
    }
}

/// The card inside its popover: its width, and on iPhone at most the room its side of the chip has. A card taller than
/// that takes its short layout (it reads `pickerRoom`) and, if that is still too tall, scrolls inside the card, never
/// cut at an edge. The Group and labels cards scroll their own lists (`selfScrolls`).
private struct PickerPopoverCard<Card: View>: View {
    let kind: PickerKind
    let room: CGFloat?
    /// The screen's room across (`PhonePickerPlacement.Result.width`); nil: the card's own width.
    let widest: CGFloat?
    let card: () -> Card

    private var width: CGFloat { min(kind.width(room: room), widest ?? .infinity) }

    var body: some View {
        Group {
            if let room, !kind.selfScrolls {
                ScrollView(.vertical) {
                    card().frame(width: width)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: room)
            } else {
                card().frame(width: width)
            }
        }
        .environment(\.pickerRoom, room)
        // A card of a fixed width packed with controls (a month's 42 days, a time field and Repeat side by side): past
        // the first accessibility size the month's numbers ran into each other and the time read "1…" (round 34,
        // brief 173). Every chip's card, here once.
        .dynamicTypeSize(...HITType.controlSizeCap)
        .background(Theme.surface)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        // The card's own frame, without the popover's arrow: what brief 114's inset test measures against.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pickerCard")
    }
}

private struct PickerOverlayModifier: ViewModifier {
    func body(content: Content) -> some View { content }
}

/// Brings a chip into sight as its card opens, as on the Mac (brief 65): the quick-add card's Repeat chip, revealed by
/// "+" → Repeat at the end of the sideways row, opened its popover off the screen's edge (brief 97, iPhone 17). It is
/// also the chip's foothold in UIKit, where its place in the window and the window's safe area are (`probe`).
private struct PickerChipReveal: UIViewRepresentable {
    let isPresented: Bool
    let probe: PickerAnchorProbe

    func makeUIView(context: Context) -> PickerChipRevealView {
        let view = PickerChipRevealView()
        probe.view = view
        return view
    }

    func updateUIView(_ view: PickerChipRevealView, context: Context) {
        probe.view = view
        guard isPresented != view.wasPresented else { return }
        view.wasPresented = isPresented
        if isPresented { view.reveal() }
    }
}

/// Where a chip is, asked as its card opens. A reference held in the chip's state, so reading it redraws nothing.
@MainActor
final class PickerAnchorProbe {
    weak var view: UIView?

    /// The side and room for `kind`'s card from where the chip is now (and, with a `settleInset`, where it will be
    /// once the keyboard has gone); nil before the chip is in a window.
    func placement(for kind: PickerKind, settleInset: CGFloat?) -> PhonePickerPlacement.Result? {
        guard let view, let window = view.window else { return nil }
        let anchor = view.convert(view.bounds, to: window)
        let insets = window.safeAreaInsets
        let area = PhonePickerPlacement.area(in: window.bounds, top: insets.top, leading: insets.left,
                                             bottom: insets.bottom, trailing: insets.right)
        let keyboard = KeyboardObserver.shared.heightUnobserved
        let settle = settleInset.map { max(0, keyboard - $0) } ?? 0
        return PhonePickerPlacement.place(anchor: anchor, area: area, settle: settle)
    }
}

final class PickerChipRevealView: UIView {
    var wasPresented = false

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

    /// Scrolls the nearest enclosing scroll view just far enough to show the whole chip, with a little room.
    func reveal() {
        var view = superview
        while let candidate = view, !(candidate is UIScrollView) { view = candidate.superview }
        guard let scroll = view as? UIScrollView, window != nil else { return }
        scroll.scrollRectToVisible(convert(bounds, to: scroll).insetBy(dx: -PickerPlacement.margin, dy: 0), animated: false)
    }
}
#endif

// MARK: - Mac: the in-window card

#if os(macOS)
/// An open chip's request, carried up to `pickerOverlay()` as a preference.
struct PickerRequest {
    let kind: PickerKind
    let anchor: Anchor<CGRect>
    let dismiss: () -> Void
    let card: AnyView
    /// The part of the chip that says the date, where the chip is as wide as its card (the editor's row; `pickerWords`).
    var words: Anchor<CGRect>? = nil
    /// The quick-add title's reminder list rather than a chip's card (brief 175).
    var list: PickerListMode? = nil
}

/// What `pickerOverlay()` hears from inside the popout.
struct PickerWishes {
    /// The open chip's card, if one is open.
    var request: PickerRequest?
    /// The task's title, which the date menu never covers (brief 242).
    var title: Anchor<CGRect>?
    /// On its way up to the chip around it: `PickerRequest.words`.
    var words: Anchor<CGRect>?
}

/// How the reminder list on "!" uses the layer (brief 175): a width of its own and chrome of its own; the title keeps
/// the keyboard and its caret, so a click anywhere else passes through and Tab is the title's; ↑, ↓, Return and Esc,
/// while the title has the keyboard, are the list's (`onKey`), seen before the card's own shortcuts (Esc on its ×).
struct PickerListMode {
    var width: CGFloat
    var onKey: (ReminderListKey) -> Bool
}

struct PickerWishesKey: PreferenceKey {
    static var defaultValue: PickerWishes { PickerWishes() }

    /// One card at a time: the first open chip wins.
    static func reduce(value: inout PickerWishes, nextValue: () -> PickerWishes) {
        let next = nextValue()
        if value.request == nil { value.request = next.request }
        if value.title == nil { value.title = next.title }
        if value.words == nil { value.words = next.words }
    }
}


private struct PickerAnchorModifier<Card: View>: ViewModifier {
    let kind: PickerKind
    @Binding var isPresented: Bool
    let card: () -> Card

    func body(content: Content) -> some View {
        let binding = $isPresented
        return content
            .background(PickerChipReveal(isPresented: isPresented))
            .transformAnchorPreference(key: PickerWishesKey.self, value: .bounds) { wishes, anchor in
                let words = wishes.words
                wishes.words = nil
                guard binding.wrappedValue else { return }
                wishes.request = PickerRequest(kind: kind, anchor: anchor, dismiss: { binding.wrappedValue = false },
                                               card: AnyView(card()), words: words)
            }
    }
}

/// A card opened by a row of a list (`pickerPopover`): the row hands it to the window's layer itself, since nothing a row
/// says goes past its list. Until the row is to open one, nothing of this is there.
private struct PickerRowModifier<Card: View>: ViewModifier {
    let kind: PickerKind
    @Binding var isPresented: Bool
    let isReady: Bool
    let card: () -> Card
    @Environment(\.hoverCovers) private var covers

    func body(content: Content) -> some View {
        content.background {
            if isReady {
                GeometryReader { proxy in
                    let row = CGRect(origin: .zero, size: proxy.size)
                    PickerPortal(request: isPresented ? PickerPortal.Resolved(
                        kind: kind, anchor: row, dismiss: { isPresented = false }, card: AnyView(card()), title: row, hangsByTheMouse: true,
                        // A row moves the day alone: no time, no repeat.
                        menuHeight: DateMenuMetrics.reserve(rows: 6, hasTitle: false), ground: covers.grounds.first) : nil)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// Brings a chip into sight as its card opens (brief 65): the editor's Deadline and Location pills and a chip
/// the quick-add card's "+" reveals sit past the end of their sideways rows, and the card opened under a chip
/// nobody could see. The row scrolls to show the chip; the card follows it (`PickerPortalView` re-syncs).
private struct PickerChipReveal: NSViewRepresentable {
    let isPresented: Bool

    func makeNSView(context: Context) -> PickerChipRevealView { PickerChipRevealView() }

    func updateNSView(_ view: PickerChipRevealView, context: Context) {
        guard isPresented != view.wasPresented else { return }
        view.wasPresented = isPresented
        guard isPresented else { return }
        DispatchQueue.main.async { [weak view] in view?.reveal() }
    }
}

final class PickerChipRevealView: NSView {
    var wasPresented = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Scrolls the nearest enclosing scroll view just far enough to show the whole chip, with a little room.
    func reveal() {
        guard window != nil, enclosingScrollView != nil else { return }
        scrollToVisible(bounds.insetBy(dx: -PickerPlacement.margin, dy: 0))
    }
}

private struct PickerOverlayModifier: ViewModifier {
    @Environment(\.hoverCovers) private var covers

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(PickerWishesKey.self) { wishes in
                GeometryReader { proxy in
                    PickerPortal(request: wishes.request.map {
                        PickerPortal.Resolved(kind: $0.kind, anchor: proxy[$0.anchor], dismiss: $0.dismiss, card: $0.card,
                                              words: $0.words.map { proxy[$0] }, title: wishes.title.map { proxy[$0] }, list: $0.list,
                                              ground: covers.grounds.first)
                    })
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            // The request stops here; nothing above needs it.
            .transformPreference(PickerWishesKey.self) { $0 = PickerWishes() }
    }
}

/// A zero-hit-testing view filling the popout's root; it knows where the root is in the window, so it
/// can turn the chip's frame into window coordinates for the layer.
struct PickerPortal: NSViewRepresentable {
    struct Resolved {
        let kind: PickerKind
        /// The chip's frame in the popout root's coordinates.
        let anchor: CGRect
        let dismiss: () -> Void
        let card: AnyView
        /// `PickerRequest.words` and `PickerWishes.title`, in the same coordinates.
        var words: CGRect? = nil
        var title: CGRect? = nil
        var list: PickerListMode? = nil
        /// A row as wide as its list: the card hangs where on it the mouse was as it opened, and ends where the row does.
        var hangsByTheMouse = false
        /// The height the date menu is given room for; nil: its kind's (`PickerKind.menuHeight`).
        var menuHeight: CGFloat? = nil
        /// The window's (`hoverWindow`): the card covers all of it, wherever in it the chip is.
        var ground: HoverGround? = nil
    }

    let request: Resolved?

    func makeNSView(context: Context) -> PickerPortalView {
        PickerPortalView()
    }

    func updateNSView(_ view: PickerPortalView, context: Context) {
        view.request = request
    }

    static func dismantleNSView(_ view: PickerPortalView, coordinator: ()) {
        view.request = nil
        view.releaseLayer()
    }
}

final class PickerPortalView: NSView {
    var request: PickerPortal.Resolved? {
        didSet { if request != nil || oldValue != nil { scheduleSync() } }
    }

    deinit {
        // A popout torn down without dismantling its portal must not leave its card behind.
        let id = ObjectIdentifier(self)
        let host = layerHost
        MainActor.assumeIsolated { host?.hide(ownerID: id) }
    }

    private weak var layerHost: PickerLayerHost?
    private var syncScheduled = false
    /// Where the mouse was across the window as the card was asked for (`hangsByTheMouse`); nil while none is.
    private var mouseX: CGFloat?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { releaseLayer(); return }
        // The window's layer is made as soon as a chip that can open a card is on screen, not by the first card:
        // a hosting view's first pass in a window draws without animating, and the first card of every window
        // appeared in one frame (brief 75).
        _ = PickerLayerHost.host(in: window)
        scheduleSync()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        let moved = newOrigin != frame.origin
        super.setFrameOrigin(newOrigin)
        if moved, request != nil { scheduleSync() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let resized = newSize != frame.size
        super.setFrameSize(newSize)
        if resized, request != nil { scheduleSync() }
    }

    /// Coalesces updates and runs after SwiftUI has laid this view out, so the conversion uses its
    /// final frame.
    func scheduleSync() {
        guard !syncScheduled else { return }
        syncScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.syncScheduled = false
            self.sync()
        }
    }

    private func sync() {
        guard let request, let window, let host = PickerLayerHost.host(in: window) else {
            mouseX = nil
            releaseLayer()
            return
        }
        layerHost = host
        var anchor = host.convert(request.anchor, from: self)
        if request.hangsByTheMouse {
            let x = mouseX ?? host.convert(window.mouseLocationOutsideOfEventStream, from: nil).x
            mouseX = x
            anchor = PickerPlacement.part(of: anchor, by: x, width: request.kind.width)
        }
        host.show(owner: self, kind: request.kind, anchor: anchor, card: request.card, dismiss: request.dismiss, list: request.list,
                  ground: request.ground, words: request.words.map { host.convert($0, from: self) },
                  title: request.title.map { host.convert($0, from: self) }, menuHeight: request.menuHeight)
    }

    func releaseLayer() {
        layerHost?.hide(ownerID: ObjectIdentifier(self))
    }
}

/// What the window's picker layer is showing.
@MainActor @Observable
final class PickerLayerModel {
    var card: AnyView?
    var kind: PickerKind = .date
    /// The chip's frame, in the layer's coordinates.
    var anchor: CGRect = .zero
    /// The chip's words and the task's title, for the date menu (`menuPlace`).
    var words: CGRect?
    var title: CGRect?
    var menuHeight: CGFloat?
    /// Where cards may go: the window's content area below the toolbar, in the layer's coordinates.
    var bounds: CGRect = .zero
    /// A new number for every card opened, so each starts fresh and animates in.
    var generation = 0
    var focusRequest = 0
    @ObservationIgnored var dismiss: (() -> Void)?
    /// Where the card was last placed, in the layer's coordinates (for click-outside).
    @ObservationIgnored var cardFrame: CGRect = .zero
    /// The card's keys; its own Escape is asked first.
    @ObservationIgnored let keys = PickerKeys()
    /// The reminder list's width while the layer shows it (brief 175); nil for a chip's card.
    var listWidth: CGFloat?
    /// The reminder list's keys.
    @ObservationIgnored var listKeys: ((ReminderListKey) -> Bool)?
    /// The window under the layer, for what is hovered there (`HITHover.swift`); nil where nothing asks.
    @ObservationIgnored var ground: HoverGround? {
        didSet { if oldValue !== ground { oldValue?.set(false, by: ObjectIdentifier(self)) } }
    }

    var isList: Bool { listWidth != nil }

    /// Where the date menu stands, for as long as it is open; nil for every other card.
    var menuPlace: PickerPlacement.Menu? {
        guard kind.isMenu, !isList, !bounds.isEmpty else { return nil }
        return PickerPlacement.menu(anchor: anchor, words: words, title: title, width: kind.width, height: menuHeight ?? kind.menuHeight,
                                    bounds: bounds)
    }

    func dismissCard() { dismiss?() }

    /// Whether the layer lies over the window's controls just now, for the mouse.
    func coverWindow(_ isUp: Bool) { ground?.set(isUp, by: ObjectIdentifier(self)) }

    /// The reminder list covers only what it lies on: the title and the chips beside it go on answering the mouse. A list that
    /// has gone since (`generation`) has no say.
    func listIsHovered(_ isHovered: Bool, generation: Int) {
        if isList, generation == self.generation { coverWindow(isHovered) }
    }

    /// Escape: the card's own (a step of it goes back) if it has one, else close the card.
    func escapeCard() {
        if let escape = keys.escape { escape() } else { dismissCard() }
    }
}

/// One per window: a transparent hosting view over the window's content that draws the open card. It
/// lets every click through while no card is open. While one is, a local event monitor sees the
/// window's events before anything else (the popouts' × answers Escape as a shortcut even when nothing
/// in the popout has focus): Escape and a click outside the card close it, and Tab moves into it.
final class PickerLayerHost: NSHostingView<PickerLayerRoot> {
    var model: PickerLayerModel { rootView.model }
    private weak var owner: PickerPortalView?
    /// The owner's identity, which outlives it (its `deinit` still has to match).
    private var ownerID: ObjectIdentifier?
    /// Where the keyboard was before the card took it, to give it back on close.
    private weak var previousResponder: NSResponder?
    private var monitor: Any?
    /// Added to (or moved to the front of) the window since the last card showed: its next pass is its first there.
    private var isFreshlyAttached = false

    required init(rootView: PickerLayerRoot) {
        super.init(rootView: rootView)
        sizingOptions = []
        appearance = NSAppearance(named: .darkAqua)
        rootView.model.keys.takeKeyboard = { [weak self] in self?.focusCard() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The window's layer, added on first use and kept frontmost. It lives beside the content view, in the
    /// window's frame view, never inside it: with the Xcode 27.2 SDK a SwiftUI hosting view draws its content
    /// over any view added to it, so every card was laid out (Accessibility saw it) but invisible, on the Mac
    /// everywhere: quick add, the editor, the board (George, 2026-11-08: "the calendar/groups dropdowns are
    /// invisible"). Nil only for a window without a content view.
    static func host(in window: NSWindow) -> PickerLayerHost? {
        guard let contentView = window.contentView else { return nil }
        let container = contentView.superview ?? contentView
        if let existing = container.subviews.lazy.compactMap({ $0 as? PickerLayerHost }).first {
            if container.subviews.last !== existing, existing.model.card == nil {
                existing.removeFromSuperview()
                container.addSubview(existing, positioned: .above, relativeTo: nil)
                existing.isFreshlyAttached = true
            }
            return existing
        }
        let host = PickerLayerHost(rootView: PickerLayerRoot(model: PickerLayerModel()))
        host.frame = container === contentView ? contentView.bounds : contentView.frame
        host.autoresizingMask = [.width, .height]
        container.addSubview(host, positioned: .above, relativeTo: nil)
        host.isFreshlyAttached = true
        return host
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard model.card != nil else { return nil }
        // The reminder list takes only what lands on it: the title beside it keeps its clicks (brief 175).
        if model.isList, !model.cardFrame.contains(convert(point, from: superview)) { return nil }
        return super.hitTest(point)
    }

    private var laidOutSize: NSSize = .zero

    override func layout() {
        super.layout()
        // Only a resized window matters (re-syncing on every layout would loop: sync → render → layout).
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        refreshBounds()
        // A resized window moves the popout; let the open card follow its chip.
        owner?.scheduleSync()
    }

    private func refreshBounds() {
        guard let window else { return }
        let bounds = convert(window.contentLayoutRect, from: nil)
        if bounds != model.bounds { model.bounds = bounds }
    }

    func show(owner: PickerPortalView, kind: PickerKind, anchor: CGRect, card: AnyView, dismiss: @escaping () -> Void,
              list: PickerListMode? = nil, ground: HoverGround? = nil, words: CGRect? = nil, title: CGRect? = nil,
              menuHeight: CGFloat? = nil) {
        refreshBounds()
        let isNew = model.card == nil || ownerID != ObjectIdentifier(owner) || model.kind != kind || model.isList != (list != nil)
        if isNew, isFreshlyAttached {
            // Just added to the window: let it draw once without the card, so the card animates in (`enter`)
            // instead of appearing in one frame. The owner asks again on the next turn of the run loop.
            isFreshlyAttached = false
            DispatchQueue.main.async { [weak owner] in owner?.scheduleSync() }
            return
        }
        isFreshlyAttached = false
        if isNew {
            if !keyboardIsInCard { previousResponder = Self.restorable(window?.firstResponder) }
            model.generation += 1
        }
        self.owner = owner
        ownerID = ObjectIdentifier(owner)
        model.dismiss = dismiss
        model.kind = kind
        if model.listWidth != list?.width { model.listWidth = list?.width }
        model.listKeys = list?.onKey
        if model.anchor != anchor { model.anchor = anchor }
        if model.words != words { model.words = words }
        if model.title != title { model.title = title }
        if model.menuHeight != menuHeight { model.menuHeight = menuHeight }
        model.card = card
        model.ground = ground
        if list == nil { model.coverWindow(true) } else if isNew { model.coverWindow(false) }
        installMonitor()
    }

    func hide(ownerID: ObjectIdentifier) {
        guard self.ownerID == ownerID, model.card != nil else { return }
        owner = nil
        self.ownerID = nil
        model.card = nil
        model.dismiss = nil
        model.keys.forget()
        model.listWidth = nil
        model.listKeys = nil
        model.cardFrame = .zero
        model.coverWindow(false)
        removeMonitor()
        restoreKeyboard()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { removeMonitor() }
    }

    // MARK: Keyboard and clicks

    private var keyboardIsInCard: Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false
    }

    /// Tab: the card becomes the key view and focuses its main control.
    func focusCard() {
        guard model.card != nil, let window else { return }
        if !keyboardIsInCard { previousResponder = Self.restorable(window.firstResponder) }
        window.makeFirstResponder(self)
        model.focusRequest += 1
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                return self.intercept(event)
            }
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Nil swallows the event.
    private func intercept(_ event: NSEvent) -> NSEvent? {
        guard model.card != nil, let window, event.window === window else { return event }
        if model.isList { return interceptForList(event, in: window) }
        switch event.type {
        case .keyDown:
            let modifiers = event.modifierFlags.intersection([.command, .control, .option])
            if event.keyCode == Self.escapeKey, modifiers.isEmpty {
                model.escapeCard()
                return nil
            }
            if model.keys.isMenu, modifiers.isEmpty { return interceptForMenu(event, in: window) }
            if event.keyCode == Self.tabKey, modifiers.isEmpty, !keyboardIsInCard {
                focusCard()
                return nil
            }
            return event
        default:
            if model.cardFrame.contains(convert(event.locationInWindow, from: nil)) { return event }
            model.dismissCard()
            return nil
        }
    }

    /// The date menu (brief 242): the arrows, Return and its letters are its own as soon as it is open, and what it makes nothing of
    /// goes nowhere, least of all into the title it lies over. A time being typed in it keeps the keys it is typed with.
    private func interceptForMenu(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        let isWriting = keyboardIsInCard && window.firstResponder is NSText
        if isWriting, PickerKey.isWriting(event) { return event }
        if let key = PickerKey(event), model.keys.press(key) { return nil }
        return isWriting ? event : nil
    }

    /// The reminder list (brief 175): its keys while the quick-add title has the keyboard; everything else, clicks
    /// included, goes where it was going (the list closes by itself when the caret leaves its "!" word).
    private func interceptForList(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        guard event.type == .keyDown, window.firstResponder is HighlightNSTextView,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
        let key: ReminderListKey
        switch event.keyCode {
        case Self.escapeKey: key = .dismiss
        case Self.upKey: key = .up
        case Self.downKey: key = .down
        case Self.returnKey, Self.enterKey: key = .pick
        default: return event
        }
        return model.listKeys?(key) == true ? nil : event
    }

    private static let escapeKey = PickerKey.escape
    private static let tabKey = PickerKey.tab
    private static let upKey: UInt16 = 126
    private static let downKey: UInt16 = 125
    private static let returnKey: UInt16 = 36
    private static let enterKey: UInt16 = 76

    /// What to give the keyboard back to: a text field's shared field editor stands for its field.
    private static func restorable(_ responder: NSResponder?) -> NSResponder? {
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSView {
            return field
        }
        return responder
    }

    /// Gives the keyboard back if the card had it.
    private func restoreKeyboard() {
        guard let window else { return }
        let responder = window.firstResponder
        let cardHadIt = (responder as? NSView)?.isDescendant(of: self) ?? false
        guard cardHadIt || responder === window else { return }
        if let previous = previousResponder as? NSView, previous.window === window {
            window.makeFirstResponder(previous)
        } else {
            window.makeFirstResponder(nil)
        }
        previousResponder = nil
    }
}

/// The layer's SwiftUI: the click-to-close backdrop and the card, placed by `PickerPlacement`.
struct PickerLayerRoot: View {
    let model: PickerLayerModel
    @HITEffectsSetting private var effects

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The reminder list has no backdrop: the title beside it goes on taking its typing and clicks (brief 175).
            if model.card != nil, !model.isList {
                // Holds the scroll of what is underneath while a card is open (clicks outside are the event monitor's, and
                // the hover ends through the window's ground: no view ends it in another hosting view, `HITHover.swift`).
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.dismissCard() }
                    .accessibilityHidden(true)
            }
            PickerCardLayout(model: model) {
                if let card = model.card {
                    SwiftUI.Group {
                        if let width = model.listWidth {
                            // The list draws its own surface, hairline and shadow.
                            let generation = model.generation
                            card.frame(width: width)
                                .hitHover { model.listIsHovered($0, generation: generation) }
                        } else {
                            // The date menu's steps are not all as wide.
                            card.pickerCardChrome(width: model.kind.isMenu ? nil : model.kind.width, isSolid: model.kind.isMenu)
                        }
                    }
                    .environment(\.pickerFocusRequest, model.focusRequest)
                    .environment(\.pickerKeys, model.keys)
                    .environment(\.pickerRoom, model.menuPlace?.room)
                    .id(model.generation)
                    .transition(cardTransition)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .font(HITType.body)
        .animation(effects.animation(.enter), value: model.generation)
    }

    /// A short fade and settle from the chip's side (`enter`), out with `exit`; a fade when calm.
    private var cardTransition: AnyTransition {
        let isOnChip = model.menuPlace?.growsUp ?? (model.anchor.midY > model.bounds.midY)
        let towardChip: UnitPoint = isOnChip ? .bottom : .top
        let look: AnyTransition = effects.calmMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.97, anchor: towardChip))
        return .asymmetric(insertion: look.animation(effects.animation(.enter)),
                           removal: look.animation(effects.animation(.exit)))
    }
}

/// Places its one subview (the card) at `PickerPlacement.frame`, measured at its ideal size in the
/// same pass, so it never draws first in the wrong place.
struct PickerCardLayout: Layout {
    var anchor: CGRect
    var bounds: CGRect
    /// The date menu's place, one for all its steps.
    var menu: PickerPlacement.Menu?
    /// Told where the card went (click-outside needs it).
    var model: PickerLayerModel

    /// Reads the anchor and bounds here, in the body, so the layer redraws when they change.
    @MainActor
    init(model: PickerLayerModel) {
        anchor = model.anchor
        bounds = model.bounds
        menu = model.menuPlace
        self.model = model
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in rect: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let area = bounds.isEmpty ? CGRect(origin: .zero, size: rect.size) : bounds
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let frame = menu?.frame(for: ideal) ?? PickerPlacement.frame(anchor: anchor, cardSize: ideal, bounds: area)
            let origin = CGPoint(x: rect.minX + frame.minX, y: rect.minY + frame.minY)
            let model = model
            MainActor.assumeIsolated { model.cardFrame = CGRect(origin: origin, size: frame.size) }
            subview.place(at: origin, proposal: ProposedViewSize(frame.size))
        }
    }
}
#endif
