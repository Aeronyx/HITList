import XCTest
import SwiftData
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 49: the Claude integration is off and quiet by default; its privacy choice, setup, Test connection and
/// Copy for Claude appear only once it is switched on, after a question that says what Claude will see and do.
@MainActor
final class ClaudeGatingTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        suiteName = "ClaudeGatingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
    }

    // MARK: What Settings → Claude shows

    func testOffShowsOnlyTheSwitch() {
        XCTAssertEqual(ClaudeIntegration.parts(enabled: false, mac: true), [.master])
        XCTAssertEqual(ClaudeIntegration.parts(enabled: false, mac: false), [.master])
    }

    func testOnShowsThePrivacyChoiceAndTheTools() {
        XCTAssertEqual(ClaudeIntegration.parts(enabled: true, mac: true), [.master, .privacy, .permission, .export, .setup, .test, .duet])
        XCTAssertEqual(ClaudeIntegration.parts(enabled: true, mac: false), [.master, .privacy, .export],
                       "no helper to set up on the iPhone and iPad")
    }

    /// Round 42: where the device has a relay, the Claude account's connector is offered, and Duet's detour by a shortcut is not.
    func testWithARelayTheClaudeAccountIsOffered() {
        XCTAssertEqual(ClaudeIntegration.parts(enabled: true, mac: true, relay: true), [.master, .privacy, .permission, .account, .export, .setup, .test])
        XCTAssertEqual(ClaudeIntegration.parts(enabled: true, mac: false, relay: true), [.master, .privacy, .permission, .account, .export])
        XCTAssertEqual(ClaudeIntegration.parts(enabled: false, mac: true, relay: true), [.master], "off is one switch")
        for mac in [true, false] {
            let words = ClaudeIntegration.accessFooter(rule: ClaudeAccessRule(), mac: mac, relay: true)
            XCTAssertTrue(words.contains("make it the same on all"), words)
            XCTAssertFalse(words.contains("can't connect"), "an iPhone's Claude can, with a relay: \(words)")
            XCTAssertTrue(ClaudeIntegration.summary(mac: mac, relay: true).contains("Claude Duet"))
        }
    }

    func testCopyForClaudeIsOfferedOnlyWhileOn() {
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        XCTAssertFalse(settings.isAllowed, "off by default")
        XCTAssertFalse(ClaudeIntegration.offersExport(settings))
        settings.isAllowed = true
        XCTAssertTrue(ClaudeIntegration.offersExport(settings))
    }

    func testWhoeverTurnedOnAllowClaudeKeepsItOn() {
        // 0.6.0's "Allow Claude" wrote this key; the new switch reads the same one, and so does the helper.
        defaults.set(true, forKey: "claude.allowed")
        XCTAssertTrue(ClaudeSettings(defaults: defaults, storeSuffix: nil).isAllowed)
        XCTAssertEqual(ClaudeSettings(defaults: defaults, storeSuffix: nil).allowedKey, ClaudeWire.allowedKey(storeSuffix: nil))
    }

    // MARK: The switch asks first

    func testTurningOnAsksAndGoesOnOnlyOnConfirm() {
        var toggle = ClaudeIntegration.Switch(isOn: false)
        toggle.request(true)
        XCTAssertTrue(toggle.isAsking)
        XCTAssertFalse(toggle.isOn, "nothing is on while the question is up")
        toggle.cancel()
        XCTAssertFalse(toggle.isAsking)
        XCTAssertFalse(toggle.isOn)
        toggle.request(true)
        toggle.confirm()
        XCTAssertTrue(toggle.isOn)
        XCTAssertFalse(toggle.isAsking)
    }

    func testTurningOffNeedsNoQuestion() {
        var toggle = ClaudeIntegration.Switch(isOn: true)
        toggle.request(false)
        XCTAssertFalse(toggle.isOn)
        XCTAssertFalse(toggle.isAsking)
        toggle.confirm()
        XCTAssertFalse(toggle.isOn, "a stray confirm with no question up changes nothing")
        var on = ClaudeIntegration.Switch(isOn: true)
        on.request(true)
        XCTAssertFalse(on.isAsking, "already on: no question")
    }

    /// Claude integration was switched off with the account connected: switched on again that one is there at once, and "HITList sends
    /// nothing on its own" would not be true.
    func testTheQuestionNamesAnAccountStillConnected() {
        for mac in [true, false] {
            let again = ClaudeIntegration.confirmation(rule: ClaudeAccessRule(), mac: mac, account: true).message
            XCTAssertTrue(again.contains("Your Claude account is still connected here"), again)
            XCTAssertFalse(again.contains("sends nothing"), again)
            XCTAssertTrue(again.hasSuffix("Turn this off at any time."), again)
            XCTAssertFalse(ClaudeIntegration.confirmation(rule: ClaudeAccessRule(), mac: mac).message.contains("still connected"))
        }
        XCTAssertTrue(ClaudeIntegration.confirmation(rule: ClaudeAccessRule(), mac: false).message.contains("HITList sends nothing on its own"))
    }

    #if os(macOS)
    /// The label's field on the real page, in a window of the test's, typed into a letter at a time.
    private final class LabelField {
        let window: NSWindow
        let field: NSTextField
        var editor: NSTextView { field.currentEditor() as! NSTextView }

        @MainActor
        init(_ settings: ClaudeSettings, labelRests: Duration) throws {
            let page = ClaudeSettingsSection(settings: settings, labelRests: labelRests).frame(width: 640)
                .modelContainer(ModelContainerFactory.preview()).preferredColorScheme(.dark)
            let controller = NSHostingController(rootView: page)
            controller.sizingOptions = []
            window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            window.setFrame(NSRect(x: -4000, y: -4000, width: 700, height: 1400), display: true)
            window.makeKeyAndOrderFront(nil)
            EventLoop.wait(0.5)
            func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
            field = try XCTUnwrap(views(window.contentView!).compactMap { $0 as? NSTextField }.first(where: \.isEditable), "the label's field")
            window.makeFirstResponder(field)
            EventLoop.wait(0.1)
        }

        /// Types over what is there; `each` after every letter, once the page has had its turn.
        @MainActor
        func type(_ name: String, each: () -> Void = {}) {
            editor.selectAll(nil)
            editor.deleteBackward(nil)
            for letter in name {
                EventLoop.wait(0.05)
                each()
                editor.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            EventLoop.wait(0.05)
            each()
        }

        @MainActor
        func close() {
            window.contentViewController = nil
            window.close()
        }
    }

    private func hiding(_ label: String = "private") -> ClaudeSettings {
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        settings.isAllowed = true
        settings.rule = ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: label)
        return settings
    }

    private func until(_ isSo: () -> Bool) { for _ in 0..<200 where !isSo() { EventLoop.wait(0.05) } }

    /// "privat" is no label of anybody's: with every letter taken for the name, one backspace in it and Claude saw every private task.
    func testALabelHalfTypedChangesNothing() throws {
        let settings = hiding(), page = try LabelField(settings, labelRests: .seconds(3_600))
        defer { page.close() }
        var names = Set<String>()
        page.type("secret") { names.insert(settings.rule.hiddenLabel) }
        XCTAssertEqual(names, ["private"])
        // Return, or a click elsewhere: it is whole.
        page.window.makeFirstResponder(nil)
        until { settings.rule.hiddenLabel == "secret" }
        XCTAssertEqual(settings.rule.hiddenLabel, "secret")
        // Emptied it is no name, and the page shows the one that holds.
        page.window.makeFirstResponder(page.field)
        EventLoop.wait(0.1)
        page.type("")
        page.window.makeFirstResponder(nil)
        until { page.field.stringValue == "secret" }
        XCTAssertEqual(page.field.stringValue, "secret")
        XCTAssertEqual(settings.rule.hiddenLabel, "secret")
    }

    /// Nobody has to press Return: a name that stands is taken, and so is one the page is left with.
    func testALabelThatStandsIsTaken() throws {
        let settings = hiding(), page = try LabelField(settings, labelRests: .milliseconds(20))
        page.type("@Secret ")
        until { settings.rule.hiddenLabel == "Secret" }
        XCTAssertEqual(settings.rule.hiddenLabel, "Secret")
        page.close()

        let left = hiding(), other = try LabelField(left, labelRests: .seconds(3_600))
        other.type("secret")
        XCTAssertEqual(left.rule.hiddenLabel, "private")
        other.close()
        until { left.rule.hiddenLabel == "secret" }
        XCTAssertEqual(left.rule.hiddenLabel, "secret")
    }
    #endif

    func testTheQuestionSaysWhatClaudeSeesAndDoes() {
        let mac = ClaudeIntegration.confirmation(rule: ClaudeAccessRule(), mac: true)
        XCTAssertEqual(mac.confirm, "Turn On")
        for words in ["read", "add", "complete", "change", "deletes nothing unless you allow", "only tasks with @claude", "Anthropic", "off at any time"] {
            XCTAssertTrue(mac.message.contains(words), "Mac question says \(words)")
        }
        let shared = ClaudeIntegration.confirmation(rule: ClaudeAccessRule(mode: .onlyShared, sharedLabel: "ai"), mac: true)
        XCTAssertTrue(shared.message.contains("only tasks with @ai"))
        let allBut = ClaudeIntegration.confirmation(rule: ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "home"), mac: true)
        XCTAssertTrue(allBut.message.contains("all tasks but those with @home"), allBut.message)
        let phone = ClaudeIntegration.confirmation(rule: ClaudeAccessRule(), mac: false)
        XCTAssertTrue(phone.message.contains("Copy for Claude"))
        XCTAssertTrue(phone.message.contains("@claude"))
        XCTAssertTrue(phone.message.contains("sends nothing"))
    }

    // MARK: Claude Duet (brief 216)

    /// The page and its question named two apps; there are three on a Mac, and the action on the iPhone too.
    func testThePageAndItsQuestionNameEveryWayIn() {
        for words in [ClaudeIntegration.summary(mac: true), ClaudeIntegration.confirmation(rule: ClaudeAccessRule(), mac: true).message] {
            for app in ["Claude Desktop", "Claude Code", "Claude Duet"] { XCTAssertTrue(words.contains(app), words) }
        }
        for words in [ClaudeIntegration.summary(mac: false), ClaudeIntegration.confirmation(rule: ClaudeAccessRule(), mac: false).message] {
            XCTAssertTrue(words.contains("Ask HITList") && words.contains("Shortcuts"), words)
        }
        let phone = ClaudeIntegration.accessFooter(rule: ClaudeAccessRule(), mac: false)
        XCTAssertTrue(phone.contains("Claude Duet") && phone.contains("your Mac"), phone)
        let mac = ClaudeIntegration.accessFooter(rule: ClaudeAccessRule(), mac: true)
        XCTAssertTrue(mac.contains("Claude Desktop, Claude Code and Ask HITList get nothing"),
                      "HITList's other Shortcuts actions are the person's own, whatever this switch says: \(mac)")
    }

    /// @private hides in both modes (brief 216, second round), and the default's words say so, by the name it has.
    func testTheDefaultModeSaysThatPrivateHidesHereToo() {
        for mac in [true, false] {
            let words = ClaudeIntegration.accessFooter(rule: ClaudeAccessRule(mode: .onlyShared, hiddenLabel: "home", sharedLabel: "ai"), mac: mac)
            XCTAssertTrue(words.contains("One that is @home as well stays hidden."), words)
            let one = ClaudeIntegration.accessFooter(rule: ClaudeAccessRule(mode: .onlyShared, hiddenLabel: "ai", sharedLabel: "ai"), mac: mac)
            XCTAssertFalse(one.contains("stays hidden"), one)
        }
    }

    /// The steps in order, by the names Duet and Shortcuts give their own controls (Duet 1.261217, macOS 27.2), and the
    /// action by the name it has.
    func testTheStepsForDuetNameWhatThePersonWillSee() {
        XCTAssertEqual(ClaudeIntegration.duetSteps.count, 2)
        let shortcut = ClaudeIntegration.duetSteps[0].detail, choose = ClaudeIntegration.duetSteps[1].detail
        XCTAssertEqual(ClaudeIntegration.shortcutName, String(localized: AskHITListIntent.title))
        for words in [shortcut, choose] { XCTAssertTrue(words.contains(ClaudeIntegration.shortcutName), words) }
        XCTAssertTrue(shortcut.contains("Shortcut Input") && shortcut.contains("Request"), shortcut)
        XCTAssertTrue(choose.contains("Settings → This Mac → Shortcuts"), choose)
        XCTAssertTrue(choose.contains("Set Up…") && choose.contains("Choose…") && choose.contains("Try"), choose)
        XCTAssertEqual(ClaudeIntegration.shortcutsURL.scheme, "shortcuts")
    }

    /// What Duet sees beside the action's answers: whatever is on the screen, in either mode, and what the person's other
    /// shortcuts hand over.
    func testTheDuetGroupSaysWhatTheChoiceDoesNotCover() {
        let allBut = ClaudeIntegration.duetFooter(rule: ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "home"))
        let shared = ClaudeIntegration.duetFooter(rule: ClaudeAccessRule(mode: .onlyShared, sharedLabel: "ai"))
        for words in [allBut, shared] {
            XCTAssertTrue(words.contains("on the screen"), words)
            XCTAssertTrue(words.contains("other Shortcuts actions"), words)
        }
        XCTAssertTrue(allBut.contains("@home tasks too"), allBut)
        XCTAssertTrue(shared.contains("tasks without @ai too"), shared)
    }

    // MARK: Which tasks (brief 55)

    func testTheChoiceReadsAsGeorgeWroteItWithOnlyClaudeFirst() {
        // George, 2026-11-05: "'All tasks but @private' and 'Only tasks with @claude' ... make 'Only tasks with
        // @claude' the default/leftmost option".
        let choices = ClaudeIntegration.modeChoices(for: ClaudeAccessRule())
        XCTAssertEqual(choices.map(\.mode), [.onlyShared, .allExceptHidden], "Only tasks with @claude is the leftmost")
        XCTAssertEqual(choices.map(\.title), ["Only tasks with @claude", "All tasks but @private"])
        let renamed = ClaudeIntegration.modeChoices(for: ClaudeAccessRule(hiddenLabel: "home", sharedLabel: "@ai"))
        XCTAssertEqual(renamed.map(\.title), ["Only tasks with @ai", "All tasks but @home"], "the editable label names")
    }

    func testOnlyTasksWithClaudeIsTheDefaultAndAStoredChoiceStays() {
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        XCTAssertFalse(settings.isAllowed, "the integration itself stays off by default")
        XCTAssertEqual(settings.rule.mode, .onlyShared, "nothing stored: Only tasks with @claude")
        defaults.set("allExcept", forKey: settings.modeKey)   // chosen in an earlier build
        XCTAssertEqual(settings.rule.mode, .allExceptHidden, "a stored choice stays as it is")
        defaults.set("onlyShared", forKey: settings.modeKey)
        XCTAssertEqual(settings.rule.mode, .onlyShared)
        defaults.set("junk", forKey: settings.modeKey)
        XCTAssertEqual(settings.rule.mode, .onlyShared, "anything unreadable is the default")
    }

    // MARK: Off means off

    func testTheHelperSaysTheIntegrationIsOff() {
        XCTAssertTrue(ClaudeWire.accessOffMessage.hasPrefix("Claude integration is off in HITList"),
                      ClaudeWire.accessOffMessage)
        XCTAssertFalse(ClaudeWire.accessOffMessage.contains("Allow Claude"), "0.6.0's name for the switch is gone")
    }

    #if os(macOS)
    func testNoPortWhileOffAndNoneAfterTurningOff() throws {
        let suffix = "gate\(UInt32.random(in: 0 ... .max))"
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: suffix)
        let connector = ClaudeConnector(settings: settings)
        connector.attach(container: ModelContainerFactory.preview())
        defer { settings.isAllowed = false; connector.refresh() }

        connector.refresh()
        XCTAssertEqual(connector.status, .off, "off by default: no port")
        XCTAssertEqual(ClaudePortClient.send(Data(), to: connector.portName, replyTimeout: 1), .failure(.notFound))

        settings.isAllowed = true
        connector.refresh()
        XCTAssertEqual(connector.status, .listening(port: connector.portName))

        settings.isAllowed = false
        connector.refresh()
        XCTAssertEqual(connector.status, .off)
        XCTAssertEqual(ClaudePortClient.send(Data(), to: connector.portName, replyTimeout: 1), .failure(.notFound))
        let token = try XCTUnwrap(connector.tokenURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: token.path), "the key goes with the port")
    }
    #endif

    // MARK: Claude's completions get the Undo toast (item 2)

    func testAClaudeCompletionShowsTheUndoToast() {
        let center = NotificationCenter()
        let popouts = PopoutController(draftDefaults: defaults, center: center)
        let record = CompletedTask(id: UUID(), title: "Call the dentist", revert: .uncomplete)
        center.post(name: .claudeDidCompleteTask, object: nil, userInfo: [ClaudeConnector.completedTaskKey: record])
        XCTAssertEqual(popouts.toast.completed, [record])
        XCTAssertEqual(popouts.toast.message, "Completed ‘Call the dentist’")
    }

    func testAClaudeCompletionIsOneTapFromUndone() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let task = TaskItem(title: "From Claude")
        context.insert(task)
        TaskActions.toggleCompletion(task, in: context)
        XCTAssertTrue(task.isCompleted)

        let center = NotificationCenter()
        let popouts = PopoutController(draftDefaults: defaults, center: center)
        center.post(name: .claudeDidCompleteTask, object: nil,
                    userInfo: [ClaudeConnector.completedTaskKey: CompletedTask(id: task.id, title: task.title, revert: .uncomplete)])
        popouts.undoCompletions(in: context)
        XCTAssertFalse(task.isCompleted)
        XCTAssertFalse(popouts.toast.isVisible)
    }

    func testANotificationWithoutARecordIsIgnored() {
        let center = NotificationCenter()
        let popouts = PopoutController(draftDefaults: defaults, center: center)
        center.post(name: .claudeDidCompleteTask, object: nil, userInfo: ["completedTask": "junk"])
        XCTAssertFalse(popouts.toast.isVisible)
    }

    // MARK: Renders

    func testSectionRendersOffAndOn() {
        let container = ModelContainerFactory.preview()
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        for on in [false, true] {
            settings.isAllowed = on
            let view = ClaudeSettingsSection(settings: settings)
                .modelContainer(container).frame(width: 600).preferredColorScheme(.dark)
            XCTAssertNotNil(ImageRenderer(content: view).cgImage, "renders \(on ? "on" : "off")")
        }
    }

    /// On demand (`HITLIST_SHOTS_DIR`), as the other pages' pictures are: the Claude page with either choice, on the Mac at the
    /// page's full width and a narrow one, on the iPhone at a phone's. (`ImageRenderer` draws a yellow box where the
    /// label's text field is.)
    func testPictures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] != nil, "pictures on demand")
        #if os(macOS)
        let widths = [MacSettingsPage.contentMaxWidth, 480]
        #else
        let widths: [CGFloat] = [393]
        #endif
        let container = ModelContainerFactory.preview(), settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        settings.isAllowed = true
        for mode in ClaudeAccessRule.Mode.allCases {
            settings.rule = ClaudeAccessRule(mode: mode)
            for width in widths {
                // As tall as it likes, as it is in the page's scroll view: the renderer alone would squeeze it.
                let page = ClaudeSettingsSection(settings: settings)
                    .padding(HITSpacing.l).frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .background(Theme.background).foregroundStyle(HITColor.text).environment(\.colorScheme, .dark).modelContainer(container)
                let renderer = ImageRenderer(content: page)
                renderer.scale = 2
                #if os(macOS)
                let rep = renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
                let png = try XCTUnwrap(rep?.representation(using: .png, properties: [:]))
                #else
                let png = try XCTUnwrap(renderer.uiImage?.pngData())
                #endif
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = "claude \(mode.rawValue) \(Int(width))"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}
