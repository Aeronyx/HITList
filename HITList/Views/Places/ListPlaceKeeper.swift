import SwiftUI

/// Where a page opens when no place of it is kept.
enum PageOpening: Equatable {
    case top
    /// At a section, its header in sight; at the list's end where the section does not fill the page.
    case section(String)
    /// So many points down: the Week layout, at the present hour.
    case points(CGFloat)
}

extension View {
    /// This list opens where it was left, or at `opening`, and its place is kept (round 44, brief 233).
    ///
    /// `sections`: every section and row the list draws, in order. The keeper does nothing while they are not the ones on the screen, so
    /// a section added to a list has to be added here too (`ListPlaceKeeperTests` counts them on every page).
    func keepsPlace(_ page: PlacePage, now: Date, opening: PageOpening = .top, days: Int? = nil, focus: Int? = nil,
                    sections: @escaping () -> [PlaceSection]) -> some View {
        modifier(KeepsPlace(keeper: ListPlaceKeeper(page: page, day: PagePlaces.day(now), opening: opening, days: days, focus: focus,
                                                    sections: sections)))
    }

    /// The same for a scroll view, which has no rows: so many points down. `pressedAgain`: what a second press on its tab does
    /// before that.
    func keepsScrollPlace(_ page: PlacePage, now: Date, opening: PageOpening = .top, days: Int? = nil,
                          pressedAgain: (() -> Void)? = nil) -> some View {
        modifier(KeepsPlace(keeper: ListPlaceKeeper(page: page, day: PagePlaces.day(now), opening: opening, days: days,
                                                    pressedAgain: pressedAgain)))
    }
}

private struct KeepsPlace: ViewModifier {
    let keeper: ListPlaceKeeper

    func body(content: Content) -> some View {
        content.background { keeper.allowsHitTesting(false).accessibilityHidden(true) }
    }
}

struct ListPlaceKeeper {
    let page: PlacePage
    let day: String
    var opening = PageOpening.top
    var days: Int?
    var focus: Int?
    var sections: (() -> [PlaceSection])?
    var pressedAgain: (() -> Void)?

    /// What a list is opened for, once: the page, and for one that goes with the day the day.
    struct Occasion: Equatable {
        let page: PlacePage
        let day: String?
    }

    var occasion: Occasion { Occasion(page: page, day: page.goesWithTheDay ? day : nil) }
}

#if os(iOS)
extension ListPlaceKeeper: UIViewRepresentable {
    func makeUIView(context: Context) -> ListPlaceView { ListPlaceView(keeper: self) }
    func updateUIView(_ view: ListPlaceView, context: Context) { view.keeper = self }
}
#else
extension ListPlaceKeeper: NSViewRepresentable {
    func makeNSView(context: Context) -> ListPlaceView { ListPlaceView(keeper: self) }
    func updateNSView(_ view: ListPlaceView, context: Context) { view.keeper = self }
}
#endif

/// Behind a list: opens it at its place in the layout that draws it first, so nobody sees it move, and reads the place back once when
/// the list has come to rest, when its page is left and when the app is.
///
/// The Mac and the iPad keep one list from Today to a Group to a label (`TaskListView`): it is opened anew for each.
final class ListPlaceView: PlacePlatformView {
    var keeper: ListPlaceKeeper {
        didSet {
            guard opened != keeper.occasion || held != nil else { return }
            // Another list chosen right after a scroll, by whatever way: the table still draws the one that is left.
            if isWaiting, keeper.page != oldValue.page { keep(oldValue) }
            layOutAgain()
        }
    }

    private let places: PagePlaces
    private var list: PlacedList?
    /// What the list was last opened for.
    private var opened: ListPlaceKeeper.Occasion?
    private var held: Held?
    private var isPlacing = false
    private var lastMoved: TimeInterval = 0
    /// A look at the place is on its way (`moved`).
    private(set) var isWaiting = false
    /// How often the place was read after a scroll (the tests count).
    private(set) var reads = 0

    /// Once the list has moved, its place is read when it has lain still this long.
    static let rest: TimeInterval = 0.25
    private static let near: CGFloat = 1.5

    /// An opening that is still being looked after.
    ///
    /// In its first frame whatever moves the list is put right: the Mac's table learns how tall its rows are only after it has been laid
    /// out, and then moves by itself to what it takes for the same place. After that, for a moment and until the person scrolls, only rows
    /// that come late are made up for: the calendar's events and iCloud's news after a launch, the Flipboard's tiles once their width is
    /// known.
    private struct Held {
        static let lasts: TimeInterval = 2
        let place: PagePlace?
        let at: TimeInterval
        var goal: Goal
        var rowsAbove: Int
        var isInFirstFrame = true

        /// At a row somebody left the page at. That row gone, nothing is held; where the page opens by itself may well be another
        /// section a moment later.
        var isAtARow: Bool { if case .rows = place?.spot { true } else { false } }
    }

    private enum Goal: Equatable {
        case top
        /// A row, or a section's header, by its name and where it is now, and how far under the top of the page it is to stand.
        case row(String, PlaceRow, drop: CGFloat)
        case points(CGFloat)
    }

    init(keeper: ListPlaceKeeper) {
        self.keeper = keeper
        places = .shared
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: - The view

    #if os(iOS)
    private func layOutAgain() { setNeedsLayout() }

    override func layoutSubviews() {
        super.layoutSubviews()
        settle()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        cameOrWent()
    }

    override func willMove(toWindow new: UIWindow?) {
        if new == nil { keep() }
        super.willMove(toWindow: new)
    }
    #else
    private func layOutAgain() { needsLayout = true }

    override func layout() {
        super.layout()
        settle()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cameOrWent()
    }

    override func viewWillMove(toWindow new: NSWindow?) {
        if new == nil { keep() }
        super.viewWillMove(toWindow: new)
    }
    #endif

    private func cameOrWent() {
        if window != nil {
            places.live = self
            layOutAgain()
        } else if places.live === self {
            places.live = nil
        }
    }

    // MARK: - Opening

    /// Opens the list for what it now shows, once, as soon as its rows are there.
    private func settle() {
        guard window != nil, !isPlacing else { return }
        if list?.isInWindow != true { find() }
        guard let list, list.isInWindow else { return }
        if opened == keeper.occasion { return hold(list) }
        if opened?.page == keeper.page, list.isTouched { // midnight, under a finger
            opened = keeper.occasion
            return
        }
        guard let sections = sections(drawnBy: list) else { return }
        open(list, sections)
    }

    private func find() {
        list = PlacedList.over(self, hasRows: keeper.sections != nil)
        list?.onMove = { [weak self] in self?.moved() }
        list?.onResize = { [weak self] in self?.settle() }
    }

    /// The page's sections, if they are the ones the list draws at this moment; none for a page without rows.
    private func sections(of keeper: ListPlaceKeeper, drawnBy list: PlacedList) -> [PlaceSection]? {
        guard let sections = keeper.sections?() else { return [] }
        return list.draws(sections) ? sections : nil
    }

    private func sections(drawnBy list: PlacedList) -> [PlaceSection]? { sections(of: keeper, drawnBy: list) }

    private func open(_ list: PlacedList, _ sections: [PlaceSection]) {
        let isAnew = opened != nil
        opened = keeper.occasion
        held = nil
        let place = places.place(of: keeper.page)
        guard let goal = goal(for: place, in: sections) else { return }
        go(to: goal, in: list, sections, andItsBars: isAnew)
        held = Held(place: place, at: Self.clock, goal: goal, rowsAbove: rows(above: goal, in: sections))
        afterThisFrame { [weak self] in self?.held?.isInFirstFrame = false }
    }

    private func hold(_ list: PlacedList) {
        guard let held else { return }
        guard Self.clock - held.at < Held.lasts else { return self.held = nil }
        guard let sections = sections(drawnBy: list) else { return }
        guard let goal = goal(for: held.place, in: sections) else { return self.held = nil }
        if held.isAtARow, case .row(let was, _, _) = held.goal, case .row(let now, _, _) = goal, was != now { return self.held = nil }
        let above = rows(above: goal, in: sections)
        let isShort = if case .points(let y) = goal { list.top < y - Self.near } else { false }
        guard held.isInFirstFrame || goal != held.goal || above != held.rowsAbove || isShort else { return }
        self.held?.goal = goal
        self.held?.rowsAbove = above
        if let top = top(of: goal, in: list, sections), abs(top - list.top) >= 0.5 { go(to: goal, in: list, sections) }
    }

    private func rows(above goal: Goal, in sections: [PlaceSection]) -> Int {
        guard case .row(_, let place, _) = goal else { return 0 }
        return sections[..<place.section].reduce(0) { $0 + $1.rows.count } + (place.row ?? 0)
    }

    /// Once what has been laid out in this turn of the run loop is on its way to the screen: Core Animation's own observer, of order
    /// 2,000,000, has been by.
    private func afterThisFrame(_ work: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_000_001) { _, _ in
            MainActor.assumeIsolated(work)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func goal(for place: PagePlace?, in sections: [PlaceSection]) -> Goal? {
        switch place?.spot {
        case .top: return .top
        case .points(let y): return .points(y)
        case .rows(let anchors):
            var rows: [String: PlaceRow] = [:]
            for (s, section) in sections.enumerated() {
                for (r, row) in section.rows.enumerated() { rows[row] = PlaceRow(section: s, row: r) }
            }
            for anchor in anchors {
                if let row = rows[anchor.row] { return .row(anchor.row, row, drop: anchor.drop) }
            }
            return openingGoal(of: keeper, in: sections)
        case .opening, nil: return openingGoal(of: keeper, in: sections)
        }
    }

    private func openingGoal(of keeper: ListPlaceKeeper, in sections: [PlaceSection]) -> Goal? {
        switch keeper.opening {
        case .top: .top
        case .points(let y): .points(y)
        case .section(let id): sections.firstIndex { $0.id == id }.map { .row(id, PlaceRow(section: $0, row: nil), drop: 0) }
        }
    }

    /// The `top` that brings `goal` about, no farther than the content goes.
    private func top(of goal: Goal, in list: PlacedList, _ sections: [PlaceSection]) -> CGFloat? {
        let top: CGFloat? = switch goal {
        case .top: 0
        case .points(let y): y
        case .row(_, let place, let drop): list.y(of: place, in: sections).map { $0 - drop }
        }
        return top.map { min(max(0, $0), list.lowestTop) }
    }

    /// There at once. The heights of rows not built yet are guesses, so the list is laid out and asked again until it says the same twice.
    /// `andItsBars`: from somewhere else on the page, where its title may have another size. (A page's first layout sees to that itself.)
    private func go(to goal: Goal, in list: PlacedList, _ sections: [PlaceSection], andItsBars: Bool = false) {
        isPlacing = true
        defer { isPlacing = false }
        list.still {
            guard goal != .top else { return list.goToTop() }
            if case .row(_, let place, _) = goal { list.approach(place, in: sections) }
            for _ in 0..<6 {
                list.layOut()
                if andItsBars { list.layOutBars() }
                guard let top = top(of: goal, in: list, sections), abs(top - list.top) >= 0.5 else { break }
                list.top = top
            }
        }
    }

    // MARK: - Keeping

    private func moved() {
        guard !isPlacing, held?.isInFirstFrame != true else { return }
        held = nil
        lastMoved = Self.clock
        guard !isWaiting else { return }
        isWaiting = true
        lookLater()
    }

    private func lookLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rest) { [weak self] in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    private func look() {
        guard list?.isTouched != true, Self.clock - lastMoved >= Self.rest * 0.9 else { return lookLater() }
        isWaiting = false
        reads += 1
        keep()
        places.save()
    }

    /// Says where the list is now, unless it was never opened for what it shows.
    func keep() { keep(keeper) }

    private func keep(_ keeper: ListPlaceKeeper) {
        guard keeper.page.keeping != .never, opened == keeper.occasion, let list,
              let sections = sections(of: keeper, drawnBy: list) else { return }
        let top = list.top
        let opening = openingGoal(of: keeper, in: sections).flatMap { self.top(of: $0, in: list, sections) }
        let spot: PagePlace.Spot
        if let opening, abs(top - opening) <= Self.near {
            spot = .opening
        } else if top <= Self.near {
            spot = .top
        } else if keeper.sections == nil {
            spot = .points(top)
        } else {
            spot = .rows(list.rowsInSight(of: sections).prefix(12).map { PagePlace.Anchor(row: $0.id, drop: $0.y - top) })
        }
        let isAboveTheDay = if case .section = keeper.opening, let opening { top < opening - Self.near } else { false }
        places.keep(spot, of: keeper.page, isAboveTheDay: isAboveTheDay, days: keeper.days, focus: keeper.focus)
    }

    var isAtTheTop: Bool { list.map { $0.top <= Self.near } ?? true }

    /// For the tests: whether the page names the rows its list draws.
    var drawsWhatItNames: Bool { list.map { sections(drawnBy: $0) != nil } ?? false }

    // MARK: - Asked to move

    /// The tab of the page on show pressed once more: to where the page opens, and from there to its very top.
    func pressedAgain() {
        guard let first = keeper.pressedAgain else { return goBack() }
        first()
        afterThisFrame { [weak self] in self?.goBack() } // where the page opens may have changed with it
    }

    private func goBack() {
        guard let list, let sections = sections(drawnBy: list) else { return }
        let goal = openingGoal(of: keeper, in: sections) ?? .top
        let isThere = top(of: goal, in: list, sections).map { abs($0 - list.top) <= Self.near } ?? true
        if isThere, case .points = goal { return } // midnight is no place to go to
        glide(to: isThere ? .top : goal, in: list, sections)
    }

    func goToTop() {
        guard let list else { return }
        glide(to: .top, in: list, [])
    }

    /// Back in the app after a while: a place that has run out meanwhile (`PagePlaces.overdueLasts`) is given up, as when the page is
    /// opened. Not under an open task.
    func cameBack() {
        guard keeper.page.goesWithTheDay, opened == keeper.occasion, places.place(of: keeper.page) == nil,
              let list, !list.hasSelection, let sections = sections(drawnBy: list) else { return }
        open(list, sections)
    }

    /// The last stretch of the way is scrolled, the rest of it skipped: how far it is can only be told from there, and hundreds of rows
    /// flying by show nobody anything.
    private func glide(to goal: Goal, in list: PlacedList, _ sections: [PlaceSection]) {
        held = nil
        let from = list.top
        if goal != .top || PlacedList.reducesMotion { go(to: goal, in: list, sections, andItsBars: true) }
        let there = goal == .top ? 0 : list.top, way = there - from, bars = list.bars
        guard abs(way) > Self.near, !PlacedList.reducesMotion else { return moved() }
        isPlacing = true
        list.still {
            list.top = there - min(max(way, -list.height * 0.8), list.height * 0.8)
            list.layOut()
        }
        isPlacing = false
        list.glide(to: top(of: goal, in: list, sections) ?? there, under: bars)
    }
}
