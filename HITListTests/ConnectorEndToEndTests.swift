import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// HITList's real side of the Claude account's connector (its socket, its tools, a store in memory with a demo week) against a
/// real relay on this Mac (`wrangler dev --local`, `relay/stream-inbox`), on demand; `scripts/connector-e2e.sh` runs all of it:
///
///     TEST_RUNNER_HITLIST_RELAY_LINK='http://127.0.0.1:8830/#<key>' TEST_RUNNER_HITLIST_RELAY_SECONDS=60 xcodebuild test …
///
/// It says `E2E …` lines the script reads: its process (which the script ends), the address, the code to sign in with, and how
/// it ended.
@MainActor
final class ConnectorEndToEndTests: XCTestCase {
    func testAnswersARealRelay() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let text = environment["HITLIST_RELAY_LINK"] else { throw XCTSkip("on demand") }
        let link = try XCTUnwrap(InboxLink(text), "no relay's link")
        let seconds = environment["HITLIST_RELAY_SECONDS"].flatMap(TimeInterval.init) ?? 60
        let container = ModelContainerFactory.preview(), context = container.mainContext
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        try context.save()
        if environment["HITLIST_RELAY_GROWN"] == nil {
            TaskActions.seedDemoDataIfRequested(in: context, arguments: ["-seedDemoData"], storeName: "demo")
        } else {
            try TaskActions.seedGrownStore(.init(open: 400, completed: 4_800), in: context)
        }
        let hidden = TaskItem(title: "A present nobody may hear of")
        context.insert(hidden)
        hidden.labels = [try TaskActions.findOrCreateLabel(named: "private", in: context)]
        try context.save()

        let suite = "e2e-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        settings.isAllowed = true
        settings.isAccountOn = true
        settings.mayOrganize = environment["HITLIST_RELAY_MAY_NOT"] == nil
        settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        settings.keepsAccountCopy = environment["HITLIST_RELAY_COPY"] != nil
        let device = environment["HITLIST_RELAY_DEVICE"] ?? "Mac-E2E00001"
        let connector = ClaudeAccountConnector(
            settings: settings, relay: { .init(link: link, device: device) },
            perform: { call in
                var handler = ClaudeToolHandler.live(context: context, rule: settings.rule, door: .account, mayOrganize: settings.mayOrganize)
                handler.wasAsked(at: call.moment(now: Date()))
                let result = handler.call(call.tool, call.arguments)
                print("E2E DID \(call.tool) \(result.isError ? "with an error" : "well"), \(result.text.count) characters")
                return result
            },
            copyText: { try? ClaudeExport.copy(from: ClaudeToolHandler(context: context, rule: settings.rule, mayOrganize: settings.mayOrganize)) },
            standsInTheBackground: true,
            log: { line, _ in print("E2E LOG \(line)") })
        print("E2E PID \(ProcessInfo.processInfo.processIdentifier)")
        connector.refresh()
        connector.hearChanges(of: container)
        for _ in 0..<150 where connector.state != .ready { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(connector.state, .ready)
        await connector.refreshStatus()
        print("E2E ADDRESS \(connector.status?.address.absoluteString ?? "none: \(String(describing: connector.problem))")")
        await connector.makeCode()
        print("E2E CODE \(connector.code?.code ?? "none")")
        let end = Date().addingTimeInterval(seconds)
        var last = connector.state
        while Date() < end {
            try await Task.sleep(for: .milliseconds(200))
            if connector.state != last {
                last = connector.state
                print("E2E STATE \(last)")
            }
        }
        await connector.refreshStatus()
        print("E2E APPS \((connector.status?.apps ?? []).map(\.name)) copy \(connector.status?.copy?.characters ?? 0) waiting \(connector.status?.waiting ?? -1)")
        connector.setOn(false)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(connector.state, .off)
    }
}
