import SwiftUI
import XCTest
@testable import HITList

/// Round 45: "an update is out", on the iPhone and iPad as on the Mac. One card, once for each version; the dot and the row in Settings
/// until the update is in; asked for at most every four hours, and silence when nobody answers. Nothing here leaves this process.
@MainActor
final class UpdateCardTests: XCTestCase {
    private let running = AppBuild(version: "1.0.4", build: 42)
    private var now = ISO8601DateFormatter().date(from: "2026-12-31T15:00:00Z")!
    private var defaults: UserDefaults!
    private var suite = ""
    private var desk: NoticeDesk!
    private var asked = 0
    private var answer: Data?
    /// Where Update went: a store's URL on the iPhone, the app opened or "restart" on the Mac.
    private var went: [String] = []
    private var kept: [AppUpdate] = []
    private var goes = true

    override func setUp() async throws {
        suite = "UpdateCardTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        desk = NoticeDesk(.init(isInFront: { false }))
        answer = file("1.0.5", 43)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func file(_ version: String, _ build: Int, app: String = "") -> Data {
        Data(#"{"version": "\#(version)", "build": \#(build), "released": "2026-12-31T12:00:00Z"\#(app)}"#.utf8)
    }

    private func update(source: AppUpdateSource = .projectFile, bundle: URL = URL(fileURLWithPath: "/nowhere")) -> AppUpdate {
        #if os(macOS)
        AppUpdate(environment: .init(
            running: running, bundleURL: bundle, defaults: defaults, now: { self.now }, source: source, feedURL: nil, forced: nil,
            fetch: { _ in self.asked += 1; return self.answer }, cardOpen: { false }, somethingPresented: { false },
            relaunchReopensStore: true, relaunch: { failed in self.went.append("restart"); if !self.goes { failed() } },
            open: { self.went.append($0); return self.goes }, desk: desk))
        #else
        AppUpdate(environment: .init(
            running: running, defaults: defaults, now: { self.now }, source: source, feedURL: nil, forced: nil,
            fetch: { _ in self.asked += 1; return self.answer },
            leave: { self.went.append($0.absoluteString); return self.goes }, desk: desk))
        #endif
    }

    /// The desk's part, without its wait.
    private func slideIn() throws -> Notice {
        let notice = try XCTUnwrap(desk.waiting.first ?? desk.card)
        desk.say(notice)
        return notice
    }

    // MARK: The card

    func testOneCardForAVersionAndTheDotUntilItIsIn() async throws {
        let update = update()
        await update.checkOutsideIfDue()
        let card = try slideIn()
        XCTAssertEqual(card.title, "HITList 1.0.5 is out")
        XCTAssertEqual(card.action, "Update")
        XCTAssertNil(card.detail, "no list of changes, and nothing else either")
        desk.putOff()
        XCTAssertNil(desk.card)
        XCTAssertFalse(update.state.isNone, "the dot and the row stay")
        // The next launches say nothing more of it.
        let again = self.update()
        again.refresh(.launch)
        XCTAssertFalse(again.state.isNone, "and the dot is there from the start")
        XCTAssertTrue(desk.waiting.isEmpty)
        // The one after it is news again.
        now += 5 * 3600
        answer = file("1.0.6", 44)
        await again.checkOutsideIfDue()
        XCTAssertEqual(desk.waiting.map(\.title), ["HITList 1.0.6 is out"])
    }

    func testACardThatNobodySawIsShownAtTheNextLaunch() async {
        let first = update()
        await first.checkOutsideIfDue()
        XCTAssertEqual(desk.waiting.count, 1, "its moment never came")
        desk = NoticeDesk(.init(isInFront: { false }))
        let second = update()
        second.refresh(.launch)
        XCTAssertEqual(desk.waiting.count, 1)
        XCTAssertEqual(asked, 1)
    }

    /// The answer changed before the card's moment: there is nothing to say any more.
    func testARetractedReleaseIsNotSaid() async {
        let update = update()
        await update.checkOutsideIfDue()
        XCTAssertEqual(desk.waiting.count, 1)
        now += 5 * 3600
        answer = file("1.0.4", 42)
        await update.checkOutsideIfDue()
        XCTAssertTrue(update.state.isNone)
        XCTAssertTrue(desk.waiting.isEmpty)
    }

    func testUpdateGoesToTheStoreAndSaysSoWhenItCannot() async throws {
        let update = update()
        await update.checkOutsideIfDue()
        _ = try slideIn()
        desk.act()
        await settle { !self.went.isEmpty }
        #if os(macOS)
        XCTAssertEqual(went, [AppUpdateWords.testFlightID])
        #else
        XCTAssertEqual(went, ["itms-beta://"])
        #endif
        XCTAssertNil(desk.card, "it has left for TestFlight")
        // No TestFlight here.
        goes = false
        desk.say(try XCTUnwrap(cardAgain(update)))
        desk.act()
        await settle { self.desk.card != nil }
        XCTAssertEqual(desk.card?.detail, AppUpdateProblem.storeMissing(.projectFile).sentence(version: "1.0.5"))
        XCTAssertEqual(desk.card?.title, "HITList 1.0.5 is out")
        // Pressed in Settings, it is said there and not on a card.
        desk.putOff()
        update.act()
        await settle { update.problem != nil }
        XCTAssertNil(desk.card)
    }

    private func cardAgain(_ update: AppUpdate) -> Notice? {
        defaults.removeObject(forKey: AppUpdate.Keys.told)
        let fresh = self.update()
        kept.append(fresh) // the card asks it, as the app's own is asked
        fresh.refresh(.launch)
        return desk.waiting.first
    }

    private func settle(_ done: () -> Bool) async { for _ in 0..<500 where !done() { await Task.yield() } }

    #if os(macOS)
    /// A build already on the disk: the same card, and Update restarts into it.
    func testABuildOnTheDiskIsTheSameVersionAndUpdateRestarts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "UpdateCardTests-\(UUID().uuidString)")
        let contents = folder.appending(path: "HITList.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let update = update(bundle: folder.appending(path: "HITList.app"))
        await update.checkOutsideIfDue()
        _ = try slideIn()
        desk.putOff()
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.0.5", "CFBundleVersion": "43"], format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        update.refresh(.bundleChanged)
        XCTAssertEqual(update.state, .ready(AppBuild(version: "1.0.5", build: 43)))
        XCTAssertTrue(desk.waiting.isEmpty, "told of already")
        defaults.removeObject(forKey: AppUpdate.Keys.told)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.0.5", "CFBundleVersion": "44"], format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        update.refresh(.bundleChanged)
        XCTAssertEqual(try slideIn().detail, "HITList restarts to use it")
        goes = false
        desk.act()
        XCTAssertEqual(went, ["restart"])
        XCTAssertEqual(desk.card?.detail, AppUpdateProblem.failed.sentence(version: "1.0.5"))
    }
    #endif

    // MARK: How often, and whom

    func testFourHoursAfterAnAnswerAndAnHourAfterNone() {
        func isDue(answered: TimeInterval?, tried: TimeInterval? = nil) -> Bool {
            AppUpdateRules.isDue(lastCheck: answered.map { now.addingTimeInterval(-$0) }, lastAttempt: tried.map { now.addingTimeInterval(-$0) }, now: now)
        }
        XCTAssertTrue(isDue(answered: nil))
        XCTAssertFalse(isDue(answered: 4 * 3600 - 1))
        XCTAssertTrue(isDue(answered: 4 * 3600))
        XCTAssertFalse(isDue(answered: nil, tried: 3599))
        XCTAssertTrue(isDue(answered: nil, tried: 3600))
        XCTAssertFalse(isDue(answered: 9 * 3600, tried: 60))
        XCTAssertTrue(isDue(answered: -60, tried: -60), "a clock set back does not wait")
    }

    func testNoAnswerIsSilence() async {
        answer = nil
        let update = update()
        await update.checkOutsideIfDue()
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(update.state.isNone)
        XCTAssertNil(update.problem)
        XCTAssertTrue(desk.waiting.isEmpty)
        now += 3600
        answer = file("1.0.5", 43)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2)
        XCTAssertFalse(update.state.isNone)
    }

    /// The iPhone's and the Mac's apps are one record in the store: each believes only its own listing, and learns from it where to go.
    func testTheAppStoreAnswersForThisDevice() throws {
        let id = "com.trammells.hitlist"
        let both = Data(#"""
        {"resultCount":2,"results":[
          {"kind":"software","bundleId":"com.trammells.hitlist","version":"1.0.7","trackId":123,"currentVersionReleaseDate":"2026-12-05T08:00:00Z"},
          {"kind":"mac-software","bundleId":"com.trammells.hitlist","version":"1.0.6","trackId":123,"currentVersionReleaseDate":"2026-12-04T08:00:00Z"}]}
        """#.utf8)
        let ours = try XCTUnwrap(AppUpdateRules.parseLookup(both, bundleID: id))
        let query = AppUpdateRules.lookupURL(bundleID: id).query
        #if os(macOS)
        XCTAssertEqual(ours.version, "1.0.6")
        XCTAssertEqual(query, "bundleId=com.trammells.hitlist&entity=macSoftware")
        #else
        XCTAssertEqual(ours.version, "1.0.7")
        XCTAssertEqual(query, "bundleId=com.trammells.hitlist&entity=software")
        #endif
        XCTAssertEqual(ours.appID, 123)
    }

    #if os(iOS)
    func testTheStoreOpensAtHITListWhereTheAnswerSaysHow() {
        XCTAssertEqual(AppUpdateRules.storeURL(.appleLookup, appID: 123).absoluteString, "itms-apps://apps.apple.com/app/id123")
        XCTAssertEqual(AppUpdateRules.storeURL(.projectFile, appID: nil).absoluteString, "itms-beta://")
        XCTAssertNil(AppUpdateRules.parseProjectFile(file("1.0.5", 43))?.appID)
        let named = AppUpdateRules.parseProjectFile(file("1.0.5", 43, app: #", "app": 456"#))
        XCTAssertEqual(AppUpdateRules.storeURL(.projectFile, appID: named?.appID).absoluteString, "itms-beta://beta.itunes.apple.com/v1/app/456")
    }

    func testADebugBuildAsksNobodyAndATestHostNeverStarts() {
        let live = AppUpdate.Environment.live
        XCTAssertNil(live.source)
        XCTAssertNil(live.feedURL)
        XCTAssertNil(live.forced)
        AppUpdate.start()
        XCTAssertNil(AppUpdate.shared)
        XCTAssertFalse(AppUpdateMark.isShown)
    }

    /// The gear with its dot stands in the pill as the gear without: the same width, so nothing in it moves.
    func testTheDotLeavesThePillAsItWas() {
        for scale in [2.0, 3.0] {
            let plain = PillGlyph.image("gearshape", look: .init(role: .button, scale: scale))
            let marked = PillGlyph.image("gearshape", look: .init(role: .button, scale: scale, isMarked: true))
            func aligned(_ image: UIImage) -> CGSize {
                let insets = image.alignmentRectInsets
                return CGSize(width: image.size.width - insets.left - insets.right, height: image.size.height - insets.top - insets.bottom)
            }
            XCTAssertEqual(aligned(marked).width, aligned(plain).width, accuracy: 0.34)
            XCTAssertEqual(aligned(marked).height, aligned(plain).height, accuracy: 0.34)
            let picture = XCTAttachment(image: marked)
            picture.name = "The gear with the dot @\(Int(scale))x"
            picture.lifetime = .keepAlways
            add(picture)
        }
    }
    #endif

    // MARK: Pictures

    #if os(macOS)
    /// The Mac's toolbar draws the gear itself, so its dot lies over it (the iPhone's is drawn into the glyph above).
    func testPictureOfTheMacsGearWithItsDot() throws {
        let gears = HStack(spacing: HITSpacing.xl) {
            ForEach([false, true], id: \.self) { isMarked in
                Image(systemName: "gearshape").foregroundStyle(ToolbarPillMetrics.menuGlyph).updateMark(isMarked)
            }
        }
        .font(.system(size: 15, weight: .medium)).padding(HITSpacing.l).background(Theme.background).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: gears)
        renderer.scale = 4
        let picture = XCTAttachment(image: NSImage(cgImage: try XCTUnwrap(renderer.cgImage), size: .zero))
        picture.name = "The Mac's gear without and with the dot"
        picture.lifetime = .keepAlways
        add(picture)
    }
    #endif

    func testPicturesOfTheRowInSettings() throws {
        let released = AppUpdateState.released(AppRelease(version: "1.0.5", build: 43, released: .distantPast), .projectFile)
        let store = AppUpdateState.released(AppRelease(version: "1.0.5", build: nil, released: .distantPast), .appleLookup)
        for (size, name) in [(DynamicTypeSize.large, "ordinary"), (.accessibility2, "large text")] {
            let page = VStack(alignment: .leading, spacing: SettingsHome.spacing) {
                HITGroup { AppUpdateRow(state: released, running: running, act: {}) }
                HITGroup { AppUpdateRow(state: store, running: running, act: {}) }
                #if os(macOS)
                HITGroup { AppUpdateRow(state: .ready(AppBuild(version: "1.0.5", build: 43)), running: running, problem: .typing, act: {}) }
                #endif
            }
            .padding(HITSpacing.l)
            #if os(macOS)
            .frame(width: 620)
            #else
            .frame(width: 393)
            #endif
            .background(Theme.background)
            .foregroundStyle(HITColor.text)
            .environment(\.colorScheme, .dark)
            .environment(\.dynamicTypeSize, size)
            let renderer = ImageRenderer(content: page)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            #if os(macOS)
            let attachment = XCTAttachment(image: NSImage(cgImage: image, size: .zero))
            #else
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            #endif
            attachment.name = "The update in Settings, \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
