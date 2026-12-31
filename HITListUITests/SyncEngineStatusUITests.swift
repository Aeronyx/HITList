import XCTest

/// Brief 144: the bolt and Settings → iCloud & data on HITList's own engine, every state, from the Debug demo
/// (`-syncEngineDemo <state>`: a made-up engine status on a side store, no engine and no iCloud needed). Each test
/// launches a store of its own, reads the bolt's words, opens iCloud & data from the bolt and checks the rows that
/// state has. With `HITLIST_SHOTS_DIR` set (a folder on the Mac), it also saves the pictures for the hand-over sheet.
final class SyncEngineStatusUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ state: String) {
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-s144-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedDemoData", "YES", "-syncEngineDemo", state]
        app.launch()
    }

    private var bolt: XCUIElement { app.buttons["syncBolt"].firstMatch }

    /// Opens iCloud & data from the bolt, as a person would.
    private func openICloudPage() {
        XCTAssertTrue(bolt.waitForExistence(timeout: 15))
        bolt.tap()
        XCTAssertTrue(element("settings-engine-sync-now").waitForExistence(timeout: 8), "the engine's Sync now row")
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Saves the screen as `<state>-<what>.png` in `HITLIST_SHOTS_DIR` (on the Mac), and attaches it to the result.
    private func shot(_ state: String, _ what: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(state)-\(what)"
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(state)-\(what).png"))
    }

    private func check(_ state: String, words: String, holdButtons: [String] = [], extra: [String] = []) {
        launch(state)
        XCTAssertTrue(bolt.waitForExistence(timeout: 15))
        XCTAssertEqual(bolt.label, words, "the bolt's words in \(state)")
        shot(state, "bolt")
        openICloudPage()
        // Round 35: "Waiting to go" only while something waits.
        let waits = ["waiting3", "full12", "vpn3", "busy"].contains(state)
        XCTAssertEqual(element("settings-engine-waiting").exists, waits, "Waiting to go in \(state)")
        // Check iCloud… is the mirror's audit: hidden on the engine.
        XCTAssertFalse(element("settings-check-icloud").exists, "Check iCloud… on the engine")
        shot(state, "icloud")
        for id in extra { XCTAssertTrue(element(id).waitForExistence(timeout: 3), "\(id) in \(state)") }
        guard !holdButtons.isEmpty else { return }
        let first = element(holdButtons[0])
        if !first.isHittable { app.swipeUp(velocity: .slow) }
        for id in holdButtons { XCTAssertTrue(element(id).waitForExistence(timeout: 3), "\(id) in \(state)") }
        shot(state, "hold")
    }

    func testSynced() {
        check("synced", words: "Synced just now")
        // Round 32: on the engine Check iCloud… is the engine's own. The rows that move this store sit at the page's
        // foot in the troubleshooting group (round 35: shown where revealed, and on a Debug side store as here).
        let checkRow = element("settings-engine-check"), move = element("settings-engine-move")
        for _ in 0..<8 where !move.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(checkRow.exists, "Check iCloud… on the engine")
        XCTAssertTrue(move.waitForExistence(timeout: 3), "the group that moves this store")
        shot("synced", "foot")
    }
    func testWaiting() { check("waiting3", words: "3 changes waiting to go to iCloud") }

    /// Round 45 (brief 240): iCloud can't be reached. The bolt says so without a number, the page counts the seconds, and Try
    /// Now stands there and on the Account page; over a VPN that carries nothing a second line names it.
    func testUnreachable() {
        check("unreachable", words: "Can't reach iCloud. HITList keeps trying.")
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Can't reach iCloud. Trying again in ")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 3), "the status line counts down")
        XCTAssertTrue(app.staticTexts["Try Now"].firstMatch.exists)
        XCTAssertFalse(element("settings-sync-vpn-note").exists, "no VPN is claimed")
    }
    func testUnreachableOverAVPN() {
        check("vpn3", words: "Can't reach iCloud, 3 changes wait. HITList keeps trying.", extra: ["settings-sync-vpn-note"])
    }
    func testBusy() { check("busy", words: "iCloud is busy, 1 change waits. HITList keeps trying.") }
    func testChecking() { check("checking", words: "Checking with iCloud…") }
    func testMassDeletion() {
    }
    func testPurged() {
        check("purged", words: "HITList's data was removed from iCloud in Settings.",
              holdButtons: ["settings-engine-remove-here", "settings-engine-send-again"])
    }
    func testNeedsUpdate() {
        check("update", words: "Update HITList to sync: iCloud holds data from a newer version.", extra: ["settings-engine-hold"])
    }
    func testFull() {
        check("full12", words: "iCloud is full: 12 changes are waiting.", holdButtons: ["settings-engine-try-again"])
    }
    func testFailed() {
        check("failed", words: "Sync stopped: this device's sync records could not be read",
              holdButtons: ["settings-engine-try-again"])
    }
    func testRefused() {
        check("refused2", words: "2 items couldn't go to iCloud; Settings → iCloud & data names them",
              extra: ["settings-engine-refused", "settings-engine-refused-names"])
    }
    func testSignedOut() { check("signedout", words: "Not signed in to iCloud") }
}
