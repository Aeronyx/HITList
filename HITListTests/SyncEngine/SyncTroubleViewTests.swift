import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Round 45, brief 240: what stands on Settings → iCloud & data while iCloud can't be reached, drawn as the page draws it. The
/// pictures are kept with the run (made-up states, no iCloud).
@MainActor
final class SyncTroubleViewTests: XCTestCase {
    override func tearDown() async throws {
        show(nil)
        SyncEngineBoard.shared.launched(.mirror, actions: nil)
    }

    /// The Debug demo's state, for this process alone (the registration domain is written to no file).
    private func show(_ name: String?) {
        UserDefaults.standard.register(defaults: [SyncEngineDemo.key: name ?? ""])
        guard let name, let status = SyncEngineDemo.status(name, now: Date(), refused: []) else { return }
        let actions = SyncEngineBoard.Actions(syncNow: {}, resume: {}, answerPurge: { _ in }, move: { _, _ in })
        SyncEngineBoard.shared.show(status, engine: .own, actions: actions,
                                    nextTry: status.trouble.map { _ in Date().addingTimeInterval(24.5) }, unanswered: status.trouble == nil ? 0 : 300)
    }

    /// Draws a view 393 points wide (an iPhone 16) in the dark, keeps the picture, and gives its height.
    private func height(of view: some View, _ name: String, width: CGFloat = 393) throws -> CGFloat {
        let content = view
            .modelContainer(ModelContainerFactory.preview())
            .padding(HITSpacing.l)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background(Theme.background)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, name)
        #if os(macOS)
        let picture = XCTAttachment(image: NSImage(cgImage: image, size: .zero))
        #else
        let picture = XCTAttachment(image: UIImage(cgImage: image))
        #endif
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        return CGFloat(image.height) / renderer.scale
    }

    /// The words, Try Now in Sync now's place, and a VPN's line only where one is named: each takes the room it needs.
    func testTheSyncGroupInEachTroubledState() throws {
        try XCTSkipIf(CloudSyncMonitor.shared.isOnline == false, "without a network the offline words stand here")
        var heights: [String: CGFloat] = [:]
        for name in ["synced", "unreachable", "vpn3", "busy"] {
            show(name)
            XCTAssertEqual(CloudSyncMonitor.shared.canTryNow, name != "synced", name)
            XCTAssertEqual(CloudSyncMonitor.shared.tunnelNote, name == "vpn3" ? SyncWords.tunnelNote : nil, name)
            heights[name] = try height(of: ICloudSyncGroup(), "sync-group-\(name)")
        }
        let calm = try XCTUnwrap(heights["synced"]), plain = try XCTUnwrap(heights["unreachable"]), vpn = try XCTUnwrap(heights["vpn3"])
        XCTAssertLessThan(abs(plain - calm), 24, "nothing jumps when trouble comes and goes but a line that wraps")
        XCTAssertGreaterThan(vpn, plain + HITRowMetrics.minHeight, "the VPN's line and the row of what waits")
    }

    #if os(macOS)
    func testTheMacsPageWhileICloudCannotBeReached() throws {
        for name in ["unreachable", "vpn3"] {
            show(name)
            _ = try height(of: MacSettingsSectionContent(section: .iCloud), "mac-\(name)", width: 560)
        }
    }
    #endif

    /// The Account page says the same words, and offers the same.
    func testTheAccountPageOffersTryNowOnlyInTrouble() throws {
        try XCTSkipIf(CloudSyncMonitor.shared.isOnline == false, "without a network the offline words stand here")
        show("synced")
        let calm = try height(of: HITGroup("iCloud account") { AccountStatusRow(state: .signedIn); SyncNowRows(onlyInTrouble: true) }, "account-synced")
        show("unreachable")
        let trouble = try height(of: HITGroup("iCloud account") { AccountStatusRow(state: .signedIn); SyncNowRows(onlyInTrouble: true) }, "account-unreachable")
        XCTAssertGreaterThan(trouble, calm + HITRowMetrics.minHeight - 1)
    }
}
