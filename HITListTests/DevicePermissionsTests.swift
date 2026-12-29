#if os(iOS)
import SwiftUI
import XCTest
@testable import HITList

/// Brief 236, item 2: Settings → General → "On this iPhone". Off is said as what it means, never as a fault.
@MainActor
final class DevicePermissionsTests: XCTestCase {
    func testBackgroundRefreshSaysWhatWaits() {
        func words(_ status: UIBackgroundRefreshStatus, lowPower: Bool = false) -> [String] {
            let line = DevicePermissions.backgroundRefresh(status, lowPower: lowPower)
            return [line.value, line.note]
        }
        XCTAssertEqual(words(.available), ["On", "Keeps widgets, reminders and sync fresh while HITList is closed"])
        XCTAssertEqual(words(.available, lowPower: true).first, "On")
        XCTAssertEqual(words(.denied), ["Off", "Widgets, reminders and sync wait until you open HITList"])
        XCTAssertEqual(words(.denied, lowPower: true),
                       ["Off", "Low Power Mode is on. Widgets, reminders and sync wait until you open HITList"])
        let notAllowed = ["Off", "Not allowed on this \(DevicePermissions.device). Widgets, reminders and sync wait until you open HITList"]
        XCTAssertEqual(words(.restricted), notAllowed)
        XCTAssertEqual(words(.restricted, lowPower: true), notAllowed, "a restriction outlasts Low Power Mode")
    }

    func testLiveActivities() {
        XCTAssertEqual(DevicePermissions.liveActivities(allowed: true).value, "On")
        XCTAssertEqual(DevicePermissions.liveActivities(allowed: false).value, "Off")
        XCTAssertEqual(DevicePermissions.liveActivities(allowed: false).note, "No task can be shown on the Lock Screen")
        XCTAssertEqual(DevicePermissions.microphone(.granted).value, "On")
        XCTAssertEqual(DevicePermissions.microphone(.denied).value, "Off")
        XCTAssertNil(DevicePermissions.microphone(.denied).ask, "iOS asks once; after that the switch is on its own page")
        XCTAssertEqual(DevicePermissions.microphone(.undetermined).value, "Not asked")
        XCTAssertNotNil(DevicePermissions.microphone(.undetermined).ask)
    }

    func testTheGroupListsThemAndNamesTheDevice() {
        let permissions = DevicePermissions()
        XCTAssertEqual(permissions.lines.prefix(2).map(\.title), ["Background refresh", "Live Activities"])
        XCTAssertEqual(Set(permissions.lines.map(\.id)).count, permissions.lines.count)
        XCTAssertEqual(DevicePermissions.title, UIDevice.current.userInterfaceIdiom == .pad ? "On this iPad" : "On this iPhone")
        for line in permissions.lines { XCTAssertNotNil(UIImage(systemName: line.systemImage), line.systemImage) }
    }

    /// The group in each state it can be in, at the iPhone 16's width, kept in the .xcresult.
    func testPictures() throws {
        typealias P = DevicePermissions
        let states: [[P.Line]] = [
            [P.backgroundRefresh(.available, lowPower: false), P.liveActivities(allowed: true)],
            [P.backgroundRefresh(.denied, lowPower: false), P.liveActivities(allowed: false)],
            [P.backgroundRefresh(.denied, lowPower: true), P.liveActivities(allowed: true)],
            [P.backgroundRefresh(.restricted, lowPower: false), P.liveActivities(allowed: true)],
        ]
        for (size, name) in [(DynamicTypeSize.large, "ordinary"), (.accessibility3, "large text")] {
            let view = VStack(spacing: HITSpacing.xl) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, lines in DevicePermissionsGroup(lines: lines) }
            }
            .padding(HITSpacing.l)
            .frame(width: 393)
            .background(Theme.background)
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, .dark)
            let image = try XCTUnwrap(WidgetRenders.render(view, scale: 2))
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "On this iPhone, \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
#endif
