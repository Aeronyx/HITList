import XCTest

/// Brief 199: what Shared Tasks now tells a person, on the iPhone, with the sample shared lists (in memory, no CloudKit)
/// and its Debug states: a change iCloud refused shows on its row, in its editor and in Sharing…; Sharing… offers no
/// Invite before this device has fetched its lists; the off screen and the invitation say the switch is per device;
/// signed out, quick add says "sign in". With `HITLIST_SHOTS_DIR` set (a folder on the Mac) it saves each picture.
final class SharedStrangersUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
    }

    func testTheOffScreenSaysItIsSwitchedOnPerDevice() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 15))
        app.buttons["browseButton"].firstMatch.tap()
        let group = app.buttons["browse-shared-tasks"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        group.tap()
        XCTAssertTrue(app.buttons["sharedTurnOn"].waitForExistence(timeout: 5), "the off screen")
        XCTAssertTrue(text(containing: "device by device").waitForExistence(timeout: 5), "it says the switch is per device")
        shot("1-off-screen")
    }

    func testTheInvitationSaysItIsSwitchedOnPerDevice() {
        app.launchArguments += ["-sharedTasksSampleInvitation", "YES"]
        app.launch()
        XCTAssertTrue(text(containing: "invited you to").waitForExistence(timeout: 15), "the invitation")
        XCTAssertTrue(text(containing: "Joining switches Shared Tasks on for this device").exists)
        XCTAssertTrue(text(containing: "On your other devices").exists, "and the other devices")
        shot("2-invitation")
    }

    func testSharingOffersNoInviteBeforeTheFirstFetch() {
        app.launchArguments += ["-seedSharedTasksSample", "YES", "-sharedTasksSampleFetching", "YES", "-openSharedTasks", "YES"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["sharedLooking"].waitForExistence(timeout: 15), "looking for the lists")
        XCTAssertFalse(app.descendants(matching: .any)["sharedInvite"].exists, "no Invite People… yet")
        shot("3-sharing-before-first-fetch")
    }

    func testARefusedChangeShowsOnItsRowItsEditorAndInSharing() {
        app.launchArguments += ["-seedDemoData", "YES", "-seedSharedTasksSample", "YES", "-sharedTasksSampleUnsent", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 15))
        app.buttons["tab-today"].tap()
        let oatMilk = app.cells.containing(NSPredicate(format: "label == %@", "Oat milk")).firstMatch
        XCTAssertTrue(oatMilk.waitForExistence(timeout: 10), "the shared task in Today")
        XCTAssertTrue(oatMilk.staticTexts["Not in iCloud"].exists, "its row says its change isn't in iCloud")
        shot("4-row-not-in-icloud")

        oatMilk.staticTexts["Oat milk"].firstMatch.tap()
        let line = app.descendants(matching: .any)["sharedEditorUnsent"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), "its editor says why")
        XCTAssertTrue(line.label.contains("Sam's iCloud storage is full"), line.label)
        shot("5-editor-not-in-icloud")
        app.buttons["Close"].firstMatch.tap()

        app.buttons["browseButton"].firstMatch.tap()
        let group = app.buttons["browse-shared-tasks"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        group.tap()
        app.buttons["viewOptions"].firstMatch.tap()
        let sharing = app.buttons["sharingButton"].firstMatch
        XCTAssertTrue(sharing.waitForExistence(timeout: 5))
        sharing.tap()
        let lines = app.descendants(matching: .any).matching(identifier: "sharedUnsentLine")
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 5), "Sharing… says it on the set")
        XCTAssertTrue(text(containing: "Your iCloud storage is full").exists, "to the owner, about their own storage")
        XCTAssertTrue(app.buttons["sharedTryAgain"].firstMatch.exists, "with Try Again")
        shot("6-sharing-not-in-icloud")
        app.swipeUp()
        shot("7-sharing-not-in-icloud-mine")
    }

    func testSignedOutQuickAddSaysSignIn() {
        app.launchArguments += ["-seedSharedTasksSample", "YES", "-sharedTasksSampleSignedOut", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 15))
        app.buttons["quickAddButton"].firstMatch.tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Milk #Shared ")
        XCTAssertTrue(app.buttons["Group: Shared Tasks"].firstMatch.waitForExistence(timeout: 10), "the chip names Shared Tasks")
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(text(containing: "Sign in to iCloud to use Shared Tasks.").waitForExistence(timeout: 10),
                      "quick add says sign in, not \"still connecting\"")
        shot("8-quick-add-signed-out")
    }

    // MARK: Helpers

    private func text(containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func shot(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
