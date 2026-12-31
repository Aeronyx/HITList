import Foundation
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Where a page was left (round 44, brief 233): which of its rows was at the top, not how many points down it was, so a task
/// completed, added or synced meanwhile moves nothing under the person's eyes.
struct PagePlace: Codable, Equatable {
    enum Spot: Codable, Equatable {
        /// Where the page opens by itself (`PageOpening`).
        case opening
        /// Its very top, the large title in full.
        case top
        /// The rows at the top of the screen, the uppermost first. The page comes back to the first of them that is still there.
        case rows([Anchor])
        /// So many points down: a page with no rows (the Flipboard, the Week layout's hours).
        case points(Double)
    }

    /// A row, and how far below the top of what can be seen it began (less than 0: partly above it).
    struct Anchor: Codable, Equatable {
        let row: String
        let drop: Double
    }

    var spot: Spot
    var keptAt: Date
    /// The day it was kept on (`PagePlaces.day`), for a page that goes with the day.
    var day: String
    /// Today: up among the overdue tasks, above where it opens.
    var isAboveTheDay = false
    /// Upcoming: how many days the list reached, and the day the strip stood on, counted from today. The Week layout: its first day,
    /// counted from the week's (`UpcomingWeekWindow.offset`).
    var days: Int?
    var focus: Int?
}

/// A page whose place is kept, and for how long.
struct PlacePage: Hashable {
    enum Keeping { case never, whileRunning, acrossLaunches }

    let id: String
    let keeping: Keeping
    /// Its opening goes with the day: tomorrow it opens there again, wherever it was left today.
    var goesWithTheDay = false

    static let inbox = PlacePage(id: "inbox", keeping: .acrossLaunches)
    static let today = PlacePage(id: "today", keeping: .acrossLaunches, goesWithTheDay: true)
    static let upcoming = PlacePage(id: "upcoming", keeping: .acrossLaunches, goesWithTheDay: true)
    static let browse = PlacePage(id: "browse", keeping: .acrossLaunches)
    static let flipboard = PlacePage(id: "flipboard", keeping: .acrossLaunches)
    /// Opened again after a launch, the Week layout shows the present hour.
    static let week = PlacePage(id: "upcoming.week", keeping: .whileRunning, goesWithTheDay: true)

    /// `isPushed`: opened from Browse on the iPhone, where a list is gone when its tab is left (George, 2026-11-07) and always
    /// opens at its top. Completed has a scroll of its own (its field, its pages).
    static func list(_ item: SidebarItem, isPushed: Bool) -> PlacePage {
        switch item {
        case .today: .today
        case .completed: PlacePage(id: "completed", keeping: .never)
        default: PlacePage(id: "\(item)", keeping: isPushed ? .never : .whileRunning)
        }
    }
}

/// The places of the pages, on this device alone. A page's `ListPlaceView` asks here where to open and says where it is left.
/// Nothing observes it: no view is drawn again because a list was scrolled.
@MainActor
final class PagePlaces {
    /// `var` for the tests, each of which starts with none.
    static var shared = PagePlaces(defaults: AppGroup.defaults,
                                   forgets: CommandLine.arguments.contains("-forgetPlaces") || ModelContainerFactory.hostsTests)
    static let key = "pages.places"
    /// How long Today stays up in Overdue for somebody who went to look at another page. After it the day's own tasks matter again.
    static let overdueLasts: TimeInterval = 5 * 60

    /// The page on show; nil while it is one without a place (Browse's search results, Settings, the Mac's board).
    weak var live: ListPlaceView?

    private let defaults: UserDefaults
    private let clock: () -> Date
    private var places: [PlacePage: PagePlace] = [:]
    private var observers: [NSObjectProtocol] = []

    /// `forgets`: `-forgetPlaces`, for screen tests that open one store many times: every launch opens as the first does.
    init(defaults: UserDefaults, forgets: Bool = false, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.clock = clock
        if forgets {
            defaults.removeObject(forKey: Self.key)
        } else if let data = defaults.data(forKey: Self.key), let kept = try? JSONDecoder().decode([String: PagePlace].self, from: data) {
            for page in [PlacePage.inbox, .today, .upcoming, .browse, .flipboard] {
                // Up in Overdue is a place for a moment, not one to start the app at.
                if let place = kept[page.id], !place.isAboveTheDay { places[page] = place }
            }
        }
        watchTheApp()
    }

    /// Where `page` is to open; nil: where it opens by itself.
    func place(of page: PlacePage) -> PagePlace? {
        guard page.keeping != .never, let place = places[page] else { return nil }
        let now = clock()
        if page.goesWithTheDay, place.day != Self.day(now) { return nil }
        if place.isAboveTheDay, now.timeIntervalSince(place.keptAt) >= Self.overdueLasts { return nil }
        return place
    }

    func keep(_ spot: PagePlace.Spot, of page: PlacePage, isAboveTheDay: Bool = false, days: Int? = nil, focus: Int? = nil) {
        guard page.keeping != .never else { return }
        let now = clock()
        places[page] = PagePlace(spot: spot, keptAt: now, day: Self.day(now), isAboveTheDay: isAboveTheDay, days: days, focus: focus)
    }

    /// Reads the place of the page on show, before another takes its place.
    func keepLive() { live?.keep() }

    /// The tab, or the sidebar's row, of the page on show pressed once more: to where the page opens, and from there to its top.
    func pressedAgain() { live?.pressedAgain() }

    /// The page on show stands at its very top, or has nowhere to go.
    var isAtTheTop: Bool { live?.isAtTheTop ?? true }

    func save() {
        let lasting = places.filter { $0.key.keeping == .acrossLaunches }
        guard let data = try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: lasting.map { ($0.key.id, $0.value) })) else { return }
        defaults.set(data, forKey: Self.key)
    }

    /// A day as the places name it: "2026-12-28", where the person is.
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Left for another app, put away or quit: written then, as the app may not be asked again before it is ended.
    private func watchTheApp() {
        let center = NotificationCenter.default
        #if os(iOS)
        let leaving = [UIApplication.willResignActiveNotification]
        // To the person the app opens again, whether iOS had ended it meanwhile or not.
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.live?.cameBack() }
        })
        #else
        let leaving = [NSApplication.willResignActiveNotification, NSApplication.willTerminateNotification]
        #endif
        for name in leaving {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.keepLive()
                    self?.save()
                }
            })
        }
    }
}
