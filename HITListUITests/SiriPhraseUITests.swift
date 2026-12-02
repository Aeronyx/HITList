import XCTest

/// Brief 189: Siri takes a task by the Stream ring's names. Each test says one of the Add Task phrases with each of the
/// app's names (HITList, and the Info.plist's alternative names "Task" and "Tars"), waits for Siri's "What's the task?",
/// answers it as a person used to the ring would ("Tars, feed the robot kumquat tomorrow at four"), and finds the task
/// in the Inbox with its day and time; then deletes it from its menu, so each test leaves nothing behind.
///
/// **On demand only** (`TEST_RUNNER_HITLIST_SIRI=1`): it talks to Apple's Siri servers and needs Siri switched on. Run it
/// on an iPhone with Siri on (it needs no demo data):
///
///     TEST_RUNNER_HITLIST_SIRI=1 xcodebuild test -project HITList.xcodeproj -scheme HITListUITests \
///       -destination 'platform=iOS,name=<the phone>' -allowProvisioningUpdates \
///       -only-testing:HITListUITests/SiriPhraseUITests
///
/// The app runs on a store of its own (`HITLIST_STORE_SUFFIX`), kept in front, so the intent runs in this process and
/// writes there. Each title ("Feed the robot kumquat") is one nobody would mistake for a real task. If a test cannot find
/// its task in the app it says so with the title, in case Siri ran the intent in a process of its own on the real store.
/// Siri's answer is never sent unless Siri has asked for the task: an answer said to Siri cold would be a request of its
/// own (a reminder in Apple's Reminders, say).
///
/// On the iOS 27.0 simulator (2026-12-02) Siri answered every HITList phrase, the four from before included, with "I
/// don't see an app for that" (`CommonErrors#AppNotFoundOnDevice`): the simulator's Siri does not reach a third-party
/// app's App Shortcuts, so this class proves nothing there and fails at its first ask.
final class SiriPhraseUITests: XCTestCase {
    private var app: XCUIApplication!

    /// The app's names, as Siri knows them (the Info.plist's `INAlternativeAppNames`).
    private static let names = ["HITList", "Task", "Tars"]
    /// One made-up word per name and phrase: the titles nobody would mistake for a real task.
    private static let fruits = ["kumquat", "papaya", "quince", "lychee", "guava", "loquat", "pomelo", "tamarind",
                                 "persimmon", "rambutan", "jackfruit", "feijoa", "medlar", "durian", "sapodilla"]

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_SIRI"] == "1",
                          "on demand only: TEST_RUNNER_HITLIST_SIRI=1 (Siri on, Apple's servers)")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r189-siri-\(UUID().uuidString.prefix(8))"
        // A menu's Delete without its question, so the cleanup is one tap.
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-pref.confirmDelete", "<false/>"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 30), "the app is up")
    }

    // The Add Task phrases of `HITListShortcuts`, "%@" the app's name.
    func test1AddATaskIn() throws { try sayEachName("Add a task in %@", phrase: 0) }
    func test2AddATaskTo() throws { try sayEachName("Add a task to %@", phrase: 1) }
    func test3NewTask() throws { try sayEachName("New %@ task", phrase: 2) }
    func test4AddTo() throws { try sayEachName("Add to %@", phrase: 3) }
    /// "Hey Siri, Tars": the name alone, as to the ring. The answer starts with the ring's word again, which is never
    /// part of the title (`SpokenTask.text(fromSiri:)`).
    func test5TheNameAlone() throws { try sayEachName("%@", phrase: 4, answerWithTheName: true) }

    // MARK: The steps

    private func sayEachName(_ template: String, phrase: Int, answerWithTheName: Bool = false) throws {
        for (index, name) in Self.names.enumerated() {
            let said = template.replacingOccurrences(of: "%@", with: name)
            let title = "Feed the robot \(Self.fruits[phrase * Self.names.count + index])"
            let words = "feed the robot \(Self.fruits[phrase * Self.names.count + index]) tomorrow at four"
            let answer = answerWithTheName && name != "HITList" ? "\(name), \(words)" : words

            XCUIDevice.shared.siriService.activate(voiceRecognitionText: said)
            let asked = siriSays(within: 15) { $0.localizedCaseInsensitiveContains("task") && $0.contains("?") }
            shot("189 \(said) asked")
            XCTAssertTrue(asked, "“\(said)”: Siri did not ask for the task; it showed \(siriShowed)")
            XCUIDevice.shared.siriService.activate(voiceRecognitionText: answer)
            let added = siriSays(within: 15) { $0.contains("Added") }
            shot("189 \(said) answered")
            XCTAssertTrue(added, "“\(said)” → “\(answer)”: Siri did not say Added; it showed \(siriShowed)")

            app.activate()
            findAndDelete(title, said: said)
        }
    }

    /// The task in the Inbox, due tomorrow at four in the afternoon; then gone through its menu's Delete.
    private func findAndDelete(_ title: String, said: String) {
        app.buttons["tab-inbox"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "taskRow")
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10),
                      "“\(said)”: ‘\(title)’ is not in this run's Inbox. If Siri ran the intent in a process of its own, it is in the real Inbox: delete it there.")
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let four = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: tomorrow)!
        let time = four.formatted(.dateTime.hour().minute())
        XCTAssertTrue(row.label.contains("Tomorrow") && row.label.contains(time),
                      "“\(said)”: due tomorrow at \(time): \(row.label)")
        XCTAssertFalse(row.label.contains("Tars") || row.label.contains("Task,"),
                       "the ring's word is not part of the title: \(row.label)")

        row.press(forDuration: 1.0)
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the row's menu")
        delete.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "‘\(title)’ deleted")
    }

    // MARK: Siri

    private var siri: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.siri") }

    /// What Siri shows (its own process's text, readable as on the 2026-12-02 simulator).
    private func siriTexts() -> [String] {
        // A query on Siri while it comes or goes times out and fails the test: only while it is up.
        let siri = siri
        guard siri.state == .runningForeground else { return [] }
        return siri.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
    }

    /// Every line Siri showed while `siriSays` waited, for a failure's message (Siri's own lines come and go).
    private var siriShowed: [String] = []

    /// Whether Siri shows a line `matching` within `seconds`.
    private func siriSays(within seconds: TimeInterval, _ matching: (String) -> Bool) -> Bool {
        siriShowed = []
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let texts = siriTexts()
            siriShowed += texts.filter { !siriShowed.contains($0) }
            if texts.contains(where: matching) { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
