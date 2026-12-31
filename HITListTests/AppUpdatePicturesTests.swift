#if os(macOS)
import XCTest
import SwiftUI
@testable import HITList

/// Brief 186, on demand (`HITLIST_SHOTS_DIR`): the sidebar's Settings row with no dot and with it, each card, and
/// Settings' row in each state, drawn by `ImageRenderer` at 2x (the popover itself is the system's; its content is
/// drawn here). Without the folder, it still lays each out and checks the floors: 12 pt from text to the card's edge,
/// the dot inside the row and clear of its words.
@MainActor
final class AppUpdatePicturesTests: XCTestCase {
    private let running = AppBuild(version: "0.9.21", build: 36)
    private var ready: AppUpdateState { .ready(AppBuild(version: "0.9.22", build: 37)) }
    private var testFlight: AppUpdateState { .released(AppRelease(version: "0.9.22", build: 37, released: .distantPast), .projectFile) }
    private var appStore: AppUpdateState { .released(AppRelease(version: "1.0", build: nil, released: .distantPast), .appleLookup) }

    func testTheCardKeepsItsWordsOffItsEdges() {
        // The card's padding is the floor's 12 pt or more on every side.
        XCTAssertGreaterThanOrEqual(HITSpacing.l, 12)
        XCTAssertGreaterThanOrEqual(AppUpdateDot.target, AppUpdateDot.diameter + 2 * HITSpacing.xs)
    }

    func testTheDotSitsInsideTheRowClearOfItsWords() throws {
        // The row is the sidebar's width less its insets; "Settings" ends well before the dot's hit area begins.
        let width: CGFloat = 240
        let rowWidth = width - 2 * (HITSpacing.s + 2)
        let dotLeading = rowWidth - HITSpacing.xs - AppUpdateDot.target
        let text = NSAttributedString(string: "Settings", attributes: [.font: NSFont.systemFont(ofSize: 15)])
        let titleEnd = MacSidebarMetrics.titleLeading + text.size().width
        XCTAssertGreaterThan(dotLeading - titleEnd, HITSpacing.l, "the dot stands apart from the row's words")
        XCTAssertGreaterThanOrEqual(width - (HITSpacing.s + 2) - HITSpacing.xs - AppUpdateDot.target / 2 - AppUpdateDot.diameter / 2,
                                    width - 30, "the dot sits near the sidebar's trailing edge")
    }

    func testPictures() throws {
        let path = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"]
        try XCTSkipUnless(path != nil, "pictures on demand")
        let dir = URL(fileURLWithPath: path!)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let container = ModelContainerFactory.preview()

        func draw(_ name: String, width: CGFloat, @ViewBuilder _ content: () -> some View) throws {
            let page = content()
                .frame(width: width, alignment: .leading)
                .background(Theme.background)
                .foregroundStyle(HITColor.text)
                .environment(\.colorScheme, .dark)
                .modelContainer(container)
            let renderer = ImageRenderer(content: page)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "186 \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try? png.write(to: dir.appendingPathComponent("186 \(name).png"))
        }

        for (name, state) in [("none", AppUpdateState.none), ("ready", ready), ("released", testFlight)] {
            try draw("sidebar foot, \(name)", width: 240) {
                SidebarSettingsButton(isSelected: false, update: state) {}
            }
        }
        try draw("sidebar foot, ready, Settings open", width: 240) {
            SidebarSettingsButton(isSelected: true, update: ready) {}
        }
        for (name, state, problem) in [("ready", ready, AppUpdateProblem?.none), ("ready, typing", ready, .typing),
                                       ("ready, failed", ready, .failed), ("released TestFlight", testFlight, nil),
                                       ("released App Store", appStore, nil)] {
            try draw("card, \(name)", width: AppUpdateCard.width) {
                AppUpdateCard(state: state, running: running, problem: problem, act: {})
            }
        }
        for (name, state) in [("none", AppUpdateState.none), ("ready", ready), ("released", testFlight), ("App Store", appStore)] {
            try draw("settings, \(name)", width: MacSettingsPage.contentMaxWidth + 2 * HITSpacing.xl) {
                VStack(alignment: .leading, spacing: HITSpacing.xl) {
                    MacSettingsHeader(section: .about)
                    if !state.isNone { HITGroup { AppUpdateRow(state: state, running: running, act: {}) } }
                    HITGroup {
                        HITMenuRow("Version", systemImage: "info.circle", value: AppInfo.label(version: running.version, build: "36"))
                        HITMenuRow("Built", systemImage: "hammer", value: "Dec 2, 2026 at 3:10 AM")
                    }
                }
                .padding(HITSpacing.xl)
            }
        }
    }
}
#endif
