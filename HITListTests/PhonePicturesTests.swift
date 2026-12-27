import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

#if os(iOS)
/// Pictures of a page of Settings at an iPhone's width, drawn by the test host itself, on demand
/// (`TEST_RUNNER_HITLIST_PHONE_PICTURES=1`): the whole page at once, which no screen shows.
@MainActor
final class PhonePicturesTests: XCTestCase {
    func testPicturesOfTheClaudePage() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_PHONE_PICTURES"] != nil, "on demand")
        let container = ModelContainerFactory.preview()
        let suite = "claude-pictures", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        settings.isAllowed = true
        settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        settings.isAccountOn = true
        let link = InboxLink("https://relay.example.workers.dev/#0123456789abcdef0123456789abcdef")!
        for (name, apps, code) in [("code", "", true), ("connected", #"{"name":"Claude","since":"2026-12-27T18:00:00Z","lastUsedAt":null}"#, false)] {
            PretendConnectorRelay.status = #"{"address":"https://relay.example.workers.dev/mcp","apps":[\#(apps)],"devices":[],"waiting":0}"#
            PretendConnectorRelay.code = #"{"code":"K7MP-2QXW","expiresAt":"\#(Date().addingTimeInterval(570).formatted(.iso8601))"}"#
            var socket: ClaudeAccountConnectorTests.PretendSocket?
            let connector = ClaudeAccountConnector(settings: settings, relay: { .init(link: link, device: "iPhone-1") }, client: .live(protocolClasses: [PretendConnectorRelay.self]),
                                                   makeSocket: { let made = ClaudeAccountConnectorTests.PretendSocket($0); socket = made; return made },
                                                   perform: { _ in MCPToolResult(text: "{}") }, standsInTheBackground: true, log: { _, _ in })
            connector.refresh()
            try await Task.sleep(for: .milliseconds(200))
            await socket?.welcome()
            if code { await connector.makeCode() }
            await connector.refreshStatus()
            let size = CGSize(width: 393, height: code ? 1_900 : 1_750)
            let page = ClaudeSettingsSection(settings: settings, connector: connector).padding(HITSpacing.l).frame(width: size.width, height: size.height, alignment: .top)
                .background(Theme.background).preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body).modelContainer(container)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = UIHostingController(rootView: page.ignoresSafeArea())
            window.makeKeyAndVisible()
            try await Task.sleep(for: .seconds(1.5))
            let picture = UIGraphicsImageRenderer(size: size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            let attachment = XCTAttachment(image: picture)
            attachment.name = "phone claude page \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }
    }
}
#endif
