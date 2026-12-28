import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Round 42: a saved filter follows the Group or label it names when that gets another name.
@MainActor
final class FilterNamesTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<SavedFilter>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        try context.save()
    }

    private func filter(_ query: String) -> SavedFilter {
        let filter = SavedFilter(name: query, query: query)
        filter.updatedAt = .distantPast
        context.insert(filter)
        return filter
    }

    func testFiltersFollowAGroup() throws {
        let work = Project(name: "Work"), naming = filter("#Work & today"), other = filter("#Workshop | @Work")
        context.insert(work)
        work.name = "Day job"
        XCTAssertEqual(FilterNames.follow(.group, from: "Work", to: "Day job", in: context).map(\.name), ["#Work & today"])
        XCTAssertEqual(naming.query, "#\"Day job\" & today")
        XCTAssertGreaterThan(naming.updatedAt, .distantPast, "the other devices take it")
        XCTAssertEqual(other.query, "#Workshop | @Work")
        XCTAssertEqual(other.updatedAt, .distantPast, "and one that names it not is not touched")
    }

    func testFiltersFollowALabel() throws {
        let label = TaskLabel(name: "blocked"), naming = filter("@waiting | #waiting")
        context.insert(label)
        FilterNames.follow(.label, from: "waiting", to: "blocked", in: context)
        XCTAssertEqual(naming.query, "@blocked | #waiting")
    }

    /// Two devices each made one of the name: the filter may mean the other.
    func testWhileAnotherHasTheNameNothingChanges() throws {
        let one = Project(name: "Work"), naming = filter("#Work")
        context.insert(one)
        context.insert(Project(name: "work"))
        one.name = "Job"
        XCTAssertEqual(FilterNames.follow(.group, from: "Work", to: "Job", in: context).count, 0)
        XCTAssertEqual(naming.query, "#Work")
        // Another case of the same letters is the same name to a filter, written as it is now.
        FilterNames.follow(.group, from: "work", to: "WORK", in: context)
        XCTAssertEqual(naming.query, "#WORK")
    }
}
