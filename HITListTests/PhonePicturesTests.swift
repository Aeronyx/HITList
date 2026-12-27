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
        let claude = #"{"name":"Claude","since":"2026-12-27T18:00:00Z","lastUsedAt":null}"#
        let mac = #"{"device":"Mac-2","platform":"macOS","connected":true,"sees":"Only tasks with @claude"}"#
        for (name, apps, devices, code, fails) in [
            ("code", "", "", true, false), ("connected", claude, "", false, false), ("in trouble", claude, mac, false, true),
        ] as [(String, String, String, Bool, Bool)] {
            PretendConnectorRelay.status = #"{"address":"https://relay.example.workers.dev/mcp","apps":[\#(apps)],"devices":[\#(devices)],"waiting":\#(fails ? 2 : 0)}"#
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
            if fails {
                PretendConnectorRelay.status = nil
                await connector.disconnectApps()
                await connector.refreshStatus()
                socket?.close()
            }
            let page = ClaudeSettingsSection(settings: settings, connector: connector).modelContainer(container)
            try await picture(page, "phone claude page \(name)", height: 1_950)
            // At the largest text they are several times as tall, and a picture has its limits: in parts.
            let groups = ClaudeAccountGroups(connector: connector, rule: settings.rule).modelContainer(container)
            for part in 0..<2 {
                // A page that goes takes its code along.
                if code { await connector.makeCode() }
                try await picture(groups, "phone claude account \(name) largest text \(part + 1)", height: 2_600, from: CGFloat(part) * 2_600, .accessibility5)
            }
        }
    }

    /// `view` as wide as an iPhone, `height` of it beginning at `from`.
    private func picture(_ view: some View, _ name: String, height: CGFloat, from: CGFloat = 0, _ typeSize: DynamicTypeSize = .large) async throws {
        let size = CGSize(width: 393, height: height)
        let page = view.padding(HITSpacing.l).fixedSize(horizontal: false, vertical: true).offset(y: -from)
            .frame(width: size.width, height: size.height, alignment: .top).clipped()
            .background(Theme.background).preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body).dynamicTypeSize(typeSize)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: page.ignoresSafeArea())
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1.5))
        let picture = UIGraphicsImageRenderer(size: size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: picture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        window.isHidden = true
    }
}
#endif
