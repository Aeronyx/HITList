import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 193, item 7: what HITList's own sync engine reads on a grown store, timed in a hosted test (the measuring
/// builds run with iCloud off, so neither engine runs there). Coming forward (`SyncEngine.cameForward`) asks the brain to
/// compare everything (`SyncCore.localChanged(nil)`), whose store read is `SwiftDataSyncStore.read(nil, …)`: every row of
/// the six models made into a record, on the store's actor (off the main thread). A save asks it to compare the saved
/// keys only (`SyncSaveHints` → `localChanged(keys)` → `read(keys, …)`). On demand only (`HITLIST_MEASURE=1`, through
/// xcodebuild as `TEST_RUNNER_HITLIST_MEASURE=1`): it prints numbers and judges nothing. A Debug build, so slower than
/// the app George runs.
@MainActor
final class GrownStoreEngineTimingTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MEASURE"] == "1", "on demand: HITLIST_MEASURE=1")
    }

    func testTheEngineReadsAtThreeSizes() throws {
        for size in [TaskActions.GrownStoreSize(open: 600, completed: 0), .init(open: 600, completed: 4400),
                     .init(open: 1200, completed: 8800)] {
            let container = ModelContainerFactory.preview()
            try TaskActions.seedGrownStore(size, in: container.mainContext)
            let all = try SwiftDataSyncStore.read(nil, in: container)
            var everything: [Double] = []
            for _ in 0..<5 {
                let t0 = Date()
                _ = try SwiftDataSyncStore.read(nil, in: container)
                everything.append(Date().timeIntervalSince(t0) * 1000)
            }
            let one = try XCTUnwrap(all.first { $0.key.type == "TaskItem" }?.key)
            var single: [Double] = []
            for _ in 0..<20 {
                let t0 = Date()
                _ = try SwiftDataSyncStore.read([one], in: container)
                single.append(Date().timeIntervalSince(t0) * 1000)
            }
            func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
            print(String(format: "ENGINE size %d,%d records %d came-forward read median %.1f worst %.1f ms; one saved key median %.2f worst %.2f ms",
                         size.open, size.completed, all.count, median(everything), everything.max() ?? 0,
                         median(single), single.max() ?? 0))
        }
    }
}
