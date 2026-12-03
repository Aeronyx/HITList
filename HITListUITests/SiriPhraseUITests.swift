import XCTest

/// Brief 189: Siri takes a task by the app's names, HITList and the easter egg "Tars" (the Info.plist's
/// `INAlternativeAppNames`). Each test says Add Task's phrases with one name, waits for HITList's own "What's the task?",
/// answers as a person used to the ring would ("Tars, feed the robot kumquat tomorrow at four"), finds the task in the
/// Inbox with its day and time, and deletes it from its menu.
///
/// **On demand only** (`TEST_RUNNER_HITLIST_SIRI=1`): it talks to Apple's Siri servers and needs Siri switched on. It is
/// written for George's own iPhone, beside his real Reminders, so it can say nothing to anything but HITList:
///
/// - The answer is sent only while HITList's own question is on screen, matched as a whole line ("What’s the task?",
///   curly or straight apostrophe); success is Siri's line starting "Added ‘Feed the robot".
/// - After one phrase fails, every later phrase and test is skipped: nothing more is said to Siri cold.
/// - The safest phrases come first: every phrase with "HITList" (the ones he already uses), then with "Tars"; the name
///   alone after the longer phrases ("HITList", then "Tars").
/// - `tearDown` brings HITList forward, so Siri is never left listening, and every line said to Siri and every line Siri
///   showed is printed and attached ("Siri transcript"), pass or fail.
///
///     TEST_RUNNER_HITLIST_SIRI=1 xcodebuild test -project HITList.xcodeproj -scheme HITListUITests \
///       -destination 'platform=iOS,name=<the phone>' -allowProvisioningUpdates \
///       -only-testing:HITListUITests/SiriPhraseUITests
///
/// The app runs on a store of its own, suffix `r189-siri`, kept in front so the intent runs in this process and writes
/// there; that store and its settings stay on the phone after the run (one pair, the same every run). Each title ("Feed
/// the robot kumquat") is one nobody would mistake for a real task, and each is deleted once found.
///
/// On the iOS 27.0 simulator (2026-12-02) Siri answered every HITList phrase, the four from before included, with "I
/// don't see an app for that" (`CommonErrors#AppNotFoundOnDevice`): the simulator's Siri does not reach a third-party
/// app's App Shortcuts, so this class proves nothing there and stops at its first ask, having answered nothing.
final class SiriPhraseUITests: XCTestCase {
    private var app: XCUIApplication?

    /// Set by any failure: every later phrase and test is skipped.
    private static var stopped = false
    /// Every line said to Siri and every line Siri showed, for the supervisor to tell George.
    private static var transcript: [String] = []

    /// Add Task's longer phrases (`HITListShortcuts`), "%@" the app's name.
    private static let longPhrases = ["Add a task in %@", "Add a task to %@", "New %@ task", "Add to %@"]
    /// One made-up word per phrase: the titles nobody would mistake for a real task.
    private static let fruits = ["kumquat", "papaya", "quince", "lychee", "guava", "loquat", "pomelo", "tamarind",
                                 "persimmon", "rambutan"]

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_SIRI"] == "1",
                          "on demand only: TEST_RUNNER_HITLIST_SIRI=1 (Siri on, Apple's servers)")
        try XCTSkipIf(Self.stopped, "an earlier phrase failed: nothing more is said to Siri")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r189-siri"
        // The cleanup's menu Delete asks first since brief 213 (`findAndDelete` answers it).
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
        app.launch()
        self.app = app
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 30), "the app is up")
    }

    override func tearDown() {
        // HITList forward: Siri is never left listening to the room. This answers nothing.
        app?.activate()
        let log = Self.transcript.joined(separator: "\n")
        print("Siri transcript (\(name)):\n\(log)")
        let attachment = XCTAttachment(string: log)
        attachment.name = "Siri transcript"
        attachment.lifetime = .keepAlways
        add(attachment)
        super.tearDown()
    }

    override func record(_ issue: XCTIssue) {
        if Self.stops(issue) { Self.stopped = true }
        super.record(issue)
    }

    /// A failure stops the run; a warning does not (the simulator's launch records AVAudioSession's main-thread warning
    /// as an issue, which stopped the first run before a word was said).
    private static func stops(_ issue: XCTIssue) -> Bool {
        #if compiler(>=6.4)
        return issue.isFailure
        #else
        return [.assertionFailure, .thrownError, .uncaughtException].contains(issue.type)
        #endif
    }

    func test1HITListPhrases() throws { try sayLongPhrases(name: "HITList", firstFruit: 0) }
    func test2TarsPhrases() throws { try sayLongPhrases(name: "Tars", firstFruit: 4) }
    /// "Hey Siri, HITList": the name alone (it used to be the system's own; now it asks for a task).
    func test3HITListAlone() throws { try exchange(said: "HITList", fruit: 8, answerWithTheName: false) }
    /// "Hey Siri, Tars", as to the ring; the answer starts with "Tars," again, which is never part of the title.
    func test4TarsAlone() throws { try exchange(said: "Tars", fruit: 9, answerWithTheName: true) }

    // MARK: The steps

    private func sayLongPhrases(name: String, firstFruit: Int) throws {
        for (index, template) in Self.longPhrases.enumerated() {
            try XCTSkipIf(Self.stopped, "an earlier phrase failed")
            try exchange(said: template.replacingOccurrences(of: "%@", with: name), fruit: firstFruit + index,
                         answerWithTheName: false)
        }
    }

    /// One phrase, HITList's question, the answer, and the task found and deleted.
    private func exchange(said: String, fruit: Int, answerWithTheName: Bool) throws {
        let app = try XCTUnwrap(app)
        let title = "Feed the robot \(Self.fruits[fruit])"
        let words = "feed the robot \(Self.fruits[fruit]) tomorrow at four"
        let answer = answerWithTheName ? "Tars, \(words)" : words

        Self.transcript.append("said: \(said)")
        XCUIDevice.shared.siriService.activate(voiceRecognitionText: said)
        let asked = siriShows(within: 15) { Self.isHITListsQuestion($0) }
        shot("189 \(said) asked")
        guard asked else {
            XCTFail("“\(said)”: HITList's “What’s the task?” never showed, so nothing was answered. Siri showed: \(siriShowed)")
            return
        }
        Self.transcript.append("said: \(answer)")
        XCUIDevice.shared.siriService.activate(voiceRecognitionText: answer)
        let added = siriShows(within: 15) { $0.hasPrefix("Added ‘Feed the robot") }
        shot("189 \(said) answered")
        guard added else {
            XCTFail("“\(said)” → “\(answer)”: Siri never said “Added ‘Feed the robot…”. Siri showed: \(siriShowed). "
                    + whereAStrayAnswerIs(title))
            return
        }
        app.activate()
        findAndDelete(title, said: said, in: app)
    }

    /// The task in the Inbox, due tomorrow at four in the afternoon; then gone through its menu's Delete.
    private func findAndDelete(_ title: String, said: String, in app: XCUIApplication) {
        app.buttons["tab-inbox"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "taskRow")
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "“\(said)”: ‘\(title)’ is not in this run's Inbox. " + whereAStrayAnswerIs(title))
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let four = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: tomorrow)!
        let time = four.formatted(.dateTime.hour().minute())
        XCTAssertTrue(row.label.contains("Tomorrow") && row.label.contains(time),
                      "“\(said)”: due tomorrow at \(time): \(row.label)")
        XCTAssertFalse(row.label.contains("Tars"), "“Tars,” is not part of the title: \(row.label)")

        row.press(forDuration: 1.0)
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the row's menu")
        delete.tap()
        // The menu's Delete asks (brief 213): the question's own Delete, the last one showing.
        let question = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Delete “", title))
        XCTAssertTrue(question.firstMatch.waitForExistence(timeout: 5), "the delete question")
        let deletes = app.buttons.matching(NSPredicate(format: "label == 'Delete'")).allElementsBoundByIndex
        (deletes.last { $0.isHittable } ?? app.buttons["Delete"].firstMatch).tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "‘\(title)’ deleted")
    }

    /// Where an answer that did not reach this run's store can be.
    private func whereAStrayAnswerIs(_ title: String) -> String {
        "If Siri ran HITList in a process of its own, ‘\(title)’ is in the Debug build's own Development store "
            + "(HITList-Development.store, never the real one): open the Debug HITList and delete it. If the answer went to "
            + "Siri itself, look for ‘\(title)’ in Apple's Reminders and delete it there."
    }

    // MARK: Siri

    /// HITList's own question (`AddTaskIntent.text`'s `requestValueDialog`), as a whole line, either apostrophe.
    static func isHITListsQuestion(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return line == "What’s the task?" || line == "What's the task?"
    }

    private var siri: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.siri") }

    /// What Siri shows (its own process's text, readable as on the 2026-12-02 simulator), only while it is up: a query on
    /// Siri as it comes or goes times out and fails the test.
    private func siriTexts() -> [String] {
        let siri = siri
        guard siri.state == .runningForeground else { return [] }
        return siri.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
    }

    /// Every line Siri showed while `siriShows` last waited.
    private var siriShowed: [String] = []

    /// Whether Siri shows a line `matching` within `seconds`; every new line goes into the transcript.
    private func siriShows(within seconds: TimeInterval, _ matching: (String) -> Bool) -> Bool {
        siriShowed = []
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let texts = siriTexts()
            for line in texts where !siriShowed.contains(line) {
                siriShowed.append(line)
                Self.transcript.append("Siri: \(line)")
            }
            if texts.contains(where: matching) { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        if siriShowed.isEmpty { Self.transcript.append("Siri: (nothing readable)") }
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
