import XCTest
@testable import HITList

/// Round 44, brief 233: how long a page's place is kept. The rules alone; `ListPlaceKeeperTests` has them in lists.
@MainActor
final class PagePlacesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var now = Date()

    override func setUp() async throws {
        suite = "PagePlacesTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// The app's places, as a launch finds them.
    private func launch(forgets: Bool = false) -> PagePlaces {
        PagePlaces(defaults: defaults, forgets: forgets) { [self] in now }
    }

    private let rows = PagePlace.Spot.rows([.init(row: "a", drop: -12.5), .init(row: "b", drop: 46)])
    private let label = PlacePage.list(.label(UUID()), isPushed: false)

    func testAPlaceIsKeptThroughTheDayAndAcrossLaunches() {
        let places = launch()
        for page in [PlacePage.inbox, .today, .upcoming, .browse, .flipboard, label] {
            XCTAssertNil(places.place(of: page))
            places.keep(rows, of: page, days: 60, focus: 3)
            now += 3 * 3600
            XCTAssertEqual(places.place(of: page)?.spot, rows, page.id)
        }
        places.save()
        let after = launch()
        for page in [PlacePage.inbox, .today, .upcoming, .browse, .flipboard] { XCTAssertEqual(after.place(of: page), places.place(of: page), page.id) }
        XCTAssertNil(after.place(of: label), "a Group's, a label's or a filter's place lasts while the app runs")
    }

    func testWhatGoesWithTheDayOpensAnewTomorrow() {
        let places = launch()
        for page in [PlacePage.inbox, .today, .upcoming, .week, .browse, .flipboard] { places.keep(rows, of: page) }
        now += 11 * 3600 + 3599 // a second before midnight
        XCTAssertNotNil(places.place(of: .today))
        now += 1
        for page in [PlacePage.today, .upcoming, .week] { XCTAssertNil(places.place(of: page), page.id) }
        for page in [PlacePage.inbox, .browse, .flipboard] { XCTAssertNotNil(places.place(of: page), "\(page.id) has no day") }
    }

    func testAPlaceUpInOverdueIsKeptForFiveMinutes() {
        let places = launch()
        places.keep(rows, of: .today, isAboveTheDay: true)
        now += 299
        XCTAssertEqual(places.place(of: .today)?.spot, rows)
        now += 1
        XCTAssertNil(places.place(of: .today), "Today opens at today again")
        places.keep(.top, of: .today, isAboveTheDay: true)
        XCTAssertEqual(places.place(of: .today)?.spot, .top, "the very top is up there too")
        places.save()
        XCTAssertNil(launch().place(of: .today), "and never across a launch")
        places.keep(rows, of: .today)
        places.save()
        XCTAssertEqual(launch().place(of: .today)?.spot, rows, "among the day's own tasks it is")
    }

    func testNothingIsKeptOfAListOpenedFromBrowseNorOfCompleted() {
        let places = launch()
        for page in [PlacePage.list(.project(UUID()), isPushed: true), .list(.completed, isPushed: false)] {
            places.keep(rows, of: page)
            XCTAssertNil(places.place(of: page))
        }
        XCTAssertEqual(PlacePage.list(.today, isPushed: true), .today, "Today is a tab of its own")
        XCTAssertNotEqual(PlacePage.list(.project(UUID()), isPushed: false).id, PlacePage.list(.project(UUID()), isPushed: false).id)
    }

    func testALaunchForAScreenTestForgets() {
        let places = launch()
        places.keep(rows, of: .inbox)
        places.save()
        XCTAssertNil(launch(forgets: true).place(of: .inbox))
        XCTAssertNil(launch().place(of: .inbox), "for good")
    }

    func testEverySpotSurvivesTheDefaults() {
        for spot in [rows, .top, .opening, .points(812.25)] {
            let places = launch()
            places.keep(spot, of: .inbox, days: 90, focus: 41)
            places.save()
            XCTAssertEqual(launch().place(of: .inbox), PagePlace(spot: spot, keptAt: now, day: "2026-12-28", days: 90, focus: 41))
        }
    }

    func testOtherWordsInTheDefaultsAreNoPlace() {
        defaults.set(Data("{\"today\":{\"spot\":7}}".utf8), forKey: PagePlaces.key)
        XCTAssertNil(launch().place(of: .today))
    }
}
