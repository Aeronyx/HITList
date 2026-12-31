import XCTest
import SwiftUI
import SwiftData
import TipKit
import HITListCore
@testable import HITList
#if os(macOS)
import AppKit
#endif

/// Every hover goes through `hitHover`, and every sheet has grounds of its own: read from the sources, wherever a test host may read
/// them (the iPhone's; the Mac's is sandboxed).
final class HoverSourcesTests: XCTestCase {
    private func sources() throws -> [String: String] {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files: [String: String] = [:]
        for folder in ["HITList", "HITListWidgets", "HITListShare"] {
            guard let walker = FileManager.default.enumerator(at: checkout.appendingPathComponent(folder), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                files[url.lastPathComponent] = try? String(contentsOf: url, encoding: .utf8)
            }
        }
        guard files.count > 50 else { throw XCTSkip("this test host can't read the sources (\(files.count) files)") }
        return files
    }

    /// A bare `onHover` goes on under quick add's card, a calendar or a toast (`HITHover.swift`).
    func testNothingHoversPastHitHover() throws {
        let bare = try sources().filter { _, text in
            text.contains(".onHover") && Self.code(text).contains(".onHover") || text.contains(".onContinuousHover")
        }
        // The reminder list's own says where the mouse is in a list nothing is ever drawn over (`RestingMouse`).
        XCTAssertEqual(bare.keys.sorted(), ["HITHover.swift", "ReminderList.swift"])
    }

    /// A sheet of the Mac without `hoverWindow` stands on the ground it covers, and nothing in it is ever hovered. `slateSheet` and
    /// `EditorSheet` have it.
    func testEveryMacSheetHasItsOwnGround() throws {
        let files = try sources().filter { $0.value.contains("heet(") || $0.value.contains("hoverWindow()") }.mapValues(Self.code)
        let grounds = ["slateSheet()", "EditorSheet()", "hoverWindow()"]
        func hasGround(_ text: String) -> Bool { grounds.contains { text.contains($0) } }
        var count = 0
        for (name, text) in files {
            for sheet in text.ranges(of: /\bsheet\((isPresented|item):/) {
                guard let content = Self.closure(in: text[sheet.lowerBound...]) else { continue }
                count += 1
                if hasGround(content) { continue }
                // Said where the view it shows is written.
                let shown = content.matches(of: /[A-Za-z]+/).map { String($0.output) }
                let isSaid = shown.contains { word in
                    files.values.contains { ($0.contains("struct \(word): View") || $0.contains("var \(word): some View")) && hasGround($0) }
                }
                XCTAssertTrue(isSaid, "\(name): the sheet { \(content.prefix(120)) } has no hoverWindow (use slateSheet)")
            }
        }
        XCTAssertGreaterThan(count, 10, "the sheets are found")
    }

    /// The braces after a call's round brackets.
    private static func closure(in text: Substring) -> String? {
        var round = 0, curly = 0, start: String.Index?
        for index in text.indices {
            switch text[index] {
            case "(" where start == nil: round += 1
            case ")" where start == nil: round -= 1
            case "{" where round == 0:
                if curly == 0 { start = text.index(after: index) }
                curly += 1
            case "}" where round == 0 && start != nil:
                curly -= 1
                if curly == 0, let start { return String(text[start..<index]) }
            default: break
            }
        }
        return nil
    }

    /// Without the comments and what only the iPhone and iPad compile.
    private static func code(_ text: String) -> String {
        var isLeftOut: [Bool] = [], kept: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let word = line.trimmingCharacters(in: .whitespaces)
            if word.hasPrefix("#if") { isLeftOut.append(word.contains("os(iOS)") && !word.contains("!os(iOS)") || word.contains("!os(macOS)")) }
            else if word.hasPrefix("#else") { isLeftOut[isLeftOut.count - 1] = false }
            else if word.hasPrefix("#endif") { _ = isLeftOut.popLast() }
            else if !word.hasPrefix("//"), !isLeftOut.contains(true) { kept.append(line) }
        }
        return kept.joined(separator: "\n")
    }
}

#if os(macOS)
/// What is covered is not hovered (round 44, brief 229; `HITHover.swift`). George's picture: the mouse lay on Flipboard in the sidebar,
/// quick add's card stood open over the dimmed window, and the row was still lit.
@MainActor
final class HoverCoverTests: XCTestCase {
    private var window: NSWindow!
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        try XCTSkipUnless(MadeUpMouse.isFelt, "this macOS gives SwiftUI no hover for a made-up event")
        ClearSheets.isOn = true
    }

    override func tearDown() async throws {
        MadeUpMouse.leave()
        if let sheet = window?.attachedSheet { window.endSheet(sheet) }
        window?.contentViewController = nil
        window?.close()
        window = nil
        ClearSheets.isOn = false
    }

    /// No other test's window shows a tip.
    override class func tearDown() {
        MainActor.assumeIsolated { Tips.hideAllTipsForTesting() }
        super.tearDown()
    }

    private func spin(_ seconds: TimeInterval = 0.2) { EventLoop.wait(seconds) }

    /// Waits for what must come, a second and a half at the most; the test says what it is.
    private func wait(until isThere: () -> Bool) {
        for _ in 0..<30 where !isThere() { spin(0.05) }
    }

    /// A window on the screen, since macOS 27 gives the views of any other no tracking areas, that nobody sees: all but clear and behind
    /// the others.
    private func open(_ view: some View, size: NSSize) {
        let host = NSHostingController(rootView: view.preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body))
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = []
        // Before the window takes it over, or the picker layer is made in a window of no size.
        host.view.setFrameSize(size)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.004
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        window.contentViewController = host
        window.setContentSize(size)
        window.orderBack(nil)
        spin(0.6)
    }

    private var frameView: NSView { window.contentView!.superview! }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    private func bitmap(of view: NSView) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private func keep(_ rep: NSBitmapImageRep, as name: String) throws {
        let attachment = XCTAttachment(data: try XCTUnwrap(rep.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Goes to `point` until `isThere` (SwiftUI misses a made-up move once in a hundred, `PickerTests`).
    private func go(to point: NSPoint, until isThere: () -> Bool) {
        for nudge in 0..<6 where nudge == 0 || !isThere() {
            MadeUpMouse.move(in: window, to: NSPoint(x: point.x + CGFloat(nudge), y: point.y))
            spin(0.12)
        }
    }

    /// Moves about `point`, for what must not follow.
    private func move(about point: NSPoint) {
        for step in 0..<2 {
            MadeUpMouse.move(in: window, to: NSPoint(x: point.x + CGFloat(step), y: point.y))
            spin(0.12)
        }
    }

    // MARK: George's case

    /// The whole app: the mouse lies on Flipboard and quick add opens; the row's gray goes, does not come back as the mouse moves, and is
    /// there again when the card closes, without a move. On the card the Date chip lights, and goes quiet under its own calendar.
    func testInTheAppARowAndAChipGoQuietUnderWhatLiesOverThem() throws {
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        open(ContentView().modelContainer(container), size: NSSize(width: 1000, height: 640))
        let list = try XCTUnwrap(views(NSScrollView.self, in: frameView).first { scroll in
            scroll.convert(scroll.bounds, to: nil).maxX < 300 && scroll.documentView != nil
        }?.documentView, "the sidebar's rows")
        let row = MacSidebarMetrics.rowHeight
        /// How lit the rows are, in the order they stand: at their right end, where nothing but the fill is drawn.
        func fills(_ name: String? = nil) throws -> [CGFloat] {
            let rep = try bitmap(of: list), scale = CGFloat(rep.pixelsHigh) / list.bounds.height
            if let name { try keep(rep, as: "229 sidebar, " + name) }
            return (0..<5).map { rep.colorAt(x: Int(190 * scale), y: Int((CGFloat($0) + 0.5) * row * scale))?.alphaComponent ?? 0 }
        }
        let flipboard = list.convert(NSPoint(x: 120, y: 3.5 * row), to: nil), completed = list.convert(NSPoint(x: 120, y: 4.5 * row), to: nil)
        go(to: flipboard) { (try? fills()[3]) ?? 0 > 0.1 }
        XCTAssertGreaterThan(try fills("the mouse on Flipboard")[3], 0.1, "lit while nothing covers it")

        // This window's quick add: the test's own app may have a window too.
        var title: HighlightNSTextView?
        let popouts = try XCTUnwrap(PopoutController.live.reversed().first { popouts in
            popouts.openQuickAdd(.inbox)
            wait { title = self.views(HighlightNSTextView.self, in: self.frameView).first; return title != nil }
            if title == nil { popouts.closeAll() }
            return title != nil
        }, "quick add")
        defer { popouts.closeAll() }
        spin(0.4)
        XCTAssertEqual(try fills("quick add open, the mouse at rest")[3], 0, "at rest under the card")
        move(about: flipboard)
        XCTAssertEqual(try fills("quick add open, the mouse moves")[3], 0, "as it moves under the card")
        move(about: completed)
        XCTAssertEqual(try fills("quick add open, on Completed")[4], 0, "come upon under the card")

        let words = title!.convert(title!.bounds, to: nil), date = NSPoint(x: words.minX + 68, y: words.minY - 28)
        /// The brightest there is on the Date chip: its word, which goes from gray to white under the mouse.
        func chip(_ name: String? = nil) throws -> CGFloat {
            let content = window.contentView!, rep = try bitmap(of: content), scale = CGFloat(rep.pixelsHigh) / content.bounds.height
            if let name { try keep(rep, as: "229 card, " + name) }
            var brightest: CGFloat = 0
            for x in stride(from: date.x - 20, to: date.x + 24, by: 0.5) {
                for y in stride(from: date.y - 6, to: date.y + 6, by: 0.5) {
                    let color = rep.colorAt(x: Int(x * scale), y: Int((content.bounds.height - y) * scale))
                    brightest = max(brightest, color?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0)
                }
            }
            return brightest
        }
        let dark = try chip("the mouse elsewhere")
        go(to: date) { (try? chip()) ?? 0 > dark + 0.1 }
        XCTAssertGreaterThan(try chip("the mouse on Date"), dark + 0.1)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: date, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            spin(0.05)
        }
        spin(0.6)
        XCTAssertEqual(PickerLayerHost.host(in: window)?.model.kind, .date)
        XCTAssertNotNil(PickerLayerHost.host(in: window)?.model.card, "its calendar is open")
        XCTAssertEqual(try chip("its calendar open"), dark, accuracy: 0.02, "at rest beside its calendar")

        move(about: flipboard)
        popouts.closeQuickAdd()
        spin(0.6)
        XCTAssertGreaterThan(try fills("quick add closed")[3], 0.1, "the mouse has lain on it all the while")
    }

    /// The title sets its pointer on every move over it, and hears the moves under a card too: the pointer is the card's then.
    func testTheTitleLeavesThePointerToWhatLiesOverIt() throws {
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        open(QuickAddPopout(context: .inbox, onClose: {}).frame(width: 600, height: 300).pickerOverlay().hoverWindow().modelContainer(container),
             size: NSSize(width: 640, height: 480))
        let title = try XCTUnwrap(views(HighlightNSTextView.self, in: frameView).first)
        let place = title.convert(NSPoint(x: 30, y: title.bounds.midY), to: nil)
        func pointer(after hear: (HighlightNSTextView) -> (NSEvent) -> Void) throws -> NSCursor {
            NSCursor.arrow.set()
            hear(title)(try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)))
            return .current
        }
        XCTAssertEqual(try pointer { $0.mouseMoved }, .iBeam, "nothing lies over it")
        XCTAssertEqual(try pointer { $0.cursorUpdate }, .iBeam)
        let layer = try XCTUnwrap(PickerLayerHost.host(in: window)), owner = PickerPortalView()
        let chip = layer.convert(title.convert(title.bounds, to: nil), from: nil)
        for _ in 0..<2 {
            layer.show(owner: owner, kind: .priority, anchor: CGRect(x: chip.minX, y: chip.minY - 60, width: 80, height: 20),
                       card: AnyView(Color.gray.frame(height: 160)), dismiss: {})
            spin()
        }
        XCTAssertTrue(layer.convert(layer.model.cardFrame, to: nil).contains(place), "the card lies over the title: \(layer.model.cardFrame), \(chip)")
        XCTAssertEqual(try pointer { $0.mouseMoved }, .arrow, "a move under the card")
        XCTAssertEqual(try pointer { $0.cursorUpdate }, .arrow)
        layer.hide(ownerID: ObjectIdentifier(owner))
        spin()
        XCTAssertEqual(try pointer { $0.mouseMoved }, .iBeam, "the card has gone")
    }

    // MARK: Each layer

    /// A small window built as the app's is: a sidebar, a list, a toolbar, and what goes over them.
    @MainActor @Observable final class Stage {
        enum Layer { case panel, toast, sheet, question, alert, card }
        var up: Set<Layer> = []
        @ObservationIgnored var hovered: Set<String> = []
        @ObservationIgnored var ground: HoverGround?

        func isUp(_ layer: Layer) -> Binding<Bool> {
            Binding { self.up.contains(layer) } set: { if $0 { self.up.insert(layer) } else { self.up.remove(layer) } }
        }
    }

    private struct Site: View {
        let name: String
        let stage: Stage
        var place = HoverPlace.content
        var body: some View {
            Color.gray.contentShape(Rectangle())
                .hitHover(in: place) { isOn in if isOn { stage.hovered.insert(name) } else { stage.hovered.remove(name) } }
        }
    }

    private struct GroundReader: View {
        @Environment(\.hoverCovers) private var covers
        let read: (HoverGround?) -> Void
        var body: some View { Color.clear.frame(width: 0, height: 0).onAppear { read(covers.grounds.first) } }
    }

    private struct StageView: View {
        let stage: Stage
        var body: some View {
            NavigationSplitView {
                ScrollView { Site(name: "row", stage: stage).frame(height: 300) }
                    .navigationSplitViewColumnWidth(200)
            } detail: {
                List {
                    Site(name: "cell", stage: stage).frame(height: 340)
                        .pickerAnchor(.priority, isPresented: stage.isUp(.card)) { Site(name: "picker", stage: stage).frame(height: 150) }
                }
                .toolbar { ToolbarItem { Site(name: "button", stage: stage, place: .toolbar).frame(width: 60, height: 24) } }
                .sheet(isPresented: stage.isUp(.sheet)) {
                    Site(name: "sheet", stage: stage).frame(width: 260, height: 160).slateSheet()
                }
                .confirmationDialog("Delete?", isPresented: stage.isUp(.question)) { Button("Delete", role: .destructive) {} }
                .alert("Saved", isPresented: stage.isUp(.alert)) { Button("OK") {} }
            }
            .pickerOverlay()
            .hoverCovered(by: stage.up.contains(.panel))
            .overlay(alignment: .bottomTrailing) {
                if stage.up.contains(.toast) { CompletionToast(message: "Completed", onUndo: {}).padding(HITSpacing.l) }
            }
            .overlay {
                if stage.up.contains(.panel) {
                    PanelBackdrop(onDismiss: {}) { Site(name: "card", stage: stage).frame(height: 160) }
                }
            }
            .background(GroundReader { stage.ground = $0 })
            .hoverWindow()
        }
    }

    /// In the window's coordinates: the sidebar's row, the list's cell under the card's place, a place beside it, the toast's.
    private static let row = NSPoint(x: 40, y: 250), cell = NSPoint(x: 450, y: 260), toastPlace = NSPoint(x: 620, y: 40)

    private func openStage() throws -> Stage {
        let stage = Stage()
        open(StageView(stage: stage), size: NSSize(width: 720, height: 420))
        return stage
    }

    /// The middle of the toolbar's button.
    private func button(_ stage: Stage, isLit: Bool = true) throws -> NSPoint {
        if !isLit { return NSPoint(x: 680, y: 420 - 26) }
        for x in stride(from: CGFloat(700), to: 220, by: -20) {
            let point = NSPoint(x: x, y: 420 - 26)
            MadeUpMouse.move(in: window, to: point)
            spin(0.08)
            if stage.hovered.contains("button") { return point }
        }
        return try XCTUnwrap(nil, "the toolbar's button")
    }

    func testAPanelEndsTheHoverUnderItAndGivesItBack() throws {
        let stage = try openStage()
        for (name, place) in [("row", Self.row), ("cell", Self.cell)] {
            go(to: place) { stage.hovered == [name] }
            XCTAssertEqual(stage.hovered, [name], "nothing covers it")
            stage.up = [.panel]
            spin()
            XCTAssertFalse(stage.hovered.contains(name), "at rest under the panel")
            move(about: place)
            XCTAssertFalse(stage.hovered.contains(name), "moving under it")
            MadeUpMouse.move(in: window, to: NSPoint(x: 5, y: 5))
            spin()
            move(about: place)
            XCTAssertFalse(stage.hovered.contains(name), "come upon under it")
            // The panel's own controls hover.
            go(to: Self.cell) { stage.hovered == ["card"] }
            XCTAssertEqual(stage.hovered, ["card"])
            move(about: place)
            stage.up = []
            wait { stage.hovered == [name] }
            XCTAssertEqual(stage.hovered, [name], "back without a move once the panel is gone")
        }
    }

    /// The question of a delete and an alert are sheets to AppKit, and so are the system's panels.
    func testASheetAQuestionAndAnAlertCoverTheirWindow() throws {
        let stage = try openStage()
        for layer in [Stage.Layer.sheet, .question, .alert] {
            go(to: Self.row) { stage.hovered == ["row"] }
            XCTAssertEqual(stage.hovered, ["row"], "before the \(layer)")
            stage.up = [layer]
            wait { window.attachedSheet != nil && stage.hovered == [] }
            XCTAssertNotNil(window.attachedSheet, "the \(layer) is up")
            XCTAssertEqual(stage.hovered, [], "at rest under the \(layer)")
            move(about: Self.cell)
            move(about: try button(stage, isLit: false))
            XCTAssertEqual(stage.hovered, [], "moving under the \(layer)")
            if layer == .sheet, let sheet = window.attachedSheet {
                // The sheet is a window of its own, and what is in it hovers.
                let parent = window
                window = sheet
                go(to: NSPoint(x: 130, y: 80)) { stage.hovered == ["sheet"] }
                XCTAssertEqual(stage.hovered, ["sheet"], "the sheet's own controls hover")
                MadeUpMouse.move(in: sheet, to: NSPoint(x: -50, y: -50))
                window = parent
            }
            move(about: Self.row)
            stage.up = []
            if layer != .sheet, let sheet = window.attachedSheet { window.endSheet(sheet) }
            wait { window.attachedSheet == nil && stage.hovered == ["row"] }
            XCTAssertNil(window.attachedSheet, "the \(layer) has gone")
            XCTAssertEqual(stage.ground?.covers, [], "nothing is left over the window")
            XCTAssertEqual(stage.hovered, ["row"], "back without a move")
        }
    }

    func testAPickersCardCoversTheWholeWindow() throws {
        let stage = try openStage()
        for (name, place) in [("row", Self.row), ("button", try button(stage))] {
            go(to: place) { stage.hovered == [name] }
            XCTAssertEqual(stage.hovered, [name])
            stage.up = [.card]
            wait { stage.hovered == [] }
            XCTAssertEqual(stage.hovered, [], "at rest beside the card")
            move(about: place)
            XCTAssertEqual(stage.hovered, [], "moving beside it")
            let layer = try XCTUnwrap(PickerLayerHost.host(in: window)), card = layer.convert(layer.model.cardFrame, to: nil)
            go(to: NSPoint(x: card.midX, y: card.midY)) { stage.hovered == ["picker"] }
            XCTAssertEqual(stage.hovered, ["picker"], "its own rows hover")
            move(about: place)
            stage.up = []
            wait { stage.hovered == [name] }
            XCTAssertEqual(stage.ground?.covers, [])
            XCTAssertEqual(stage.hovered, [name], "back without a move")
        }
    }

    /// The list on "!" has no backdrop: the title and the chips beside it stay in use while it is up (brief 175).
    func testTheReminderListCoversOnlyWhatItLiesOn() throws {
        let stage = try openStage()
        let layer = try XCTUnwrap(PickerLayerHost.host(in: window)), owner = PickerPortalView()
        func show() {
            for _ in 0..<2 {
                layer.show(owner: owner, kind: .reminder, anchor: CGRect(x: 380, y: 80, width: 100, height: 20),
                           card: AnyView(Site(name: "list", stage: stage).frame(height: 140)), dismiss: {},
                           list: PickerListMode(width: 200, onKey: { _ in false }), ground: stage.ground)
                spin()
            }
        }
        go(to: Self.row) { stage.hovered == ["row"] }
        show()
        XCTAssertEqual(stage.hovered, ["row"], "beside the list nothing changes")
        let list = layer.convert(layer.model.cardFrame, to: nil), onList = NSPoint(x: list.midX, y: list.midY)
        XCTAssertTrue(NSRect(x: 220, y: 100, width: 480, height: 280).contains(onList), "the list lies over the cell: \(list)")
        go(to: onList) { stage.hovered == ["list"] }
        XCTAssertEqual(stage.hovered, ["list"], "on the list, the cell under it is not hovered")
        go(to: NSPoint(x: list.minX - 20, y: list.midY)) { stage.hovered == ["cell"] }
        XCTAssertEqual(stage.hovered, ["cell"], "off it, the cell beside it is")
        move(about: onList)
        layer.hide(ownerID: ObjectIdentifier(owner))
        wait { stage.hovered == ["cell"] }
        XCTAssertEqual(stage.ground?.covers, [], "gone from under the mouse")
        XCTAssertEqual(stage.hovered, ["cell"])
    }

    func testAToastCoversWhatItLiesOnAndNothingOnceItIsGone() throws {
        let stage = try openStage()
        go(to: Self.toastPlace) { stage.hovered == ["cell"] }
        XCTAssertEqual(stage.hovered, ["cell"], "the list reaches under the toast's place")
        stage.up = [.toast]
        wait { stage.hovered == [] }
        XCTAssertEqual(stage.hovered, [], "it came up under a mouse at rest")
        move(about: Self.toastPlace)
        XCTAssertEqual(stage.hovered, [])
        go(to: Self.cell) { stage.hovered == ["cell"] }
        XCTAssertEqual(stage.hovered, ["cell"], "beside it the list hovers")
        move(about: Self.toastPlace)
        XCTAssertEqual(stage.ground?.covers.count, 1)
        // Its time is up, or it was clicked: it goes from under the mouse.
        stage.up = []
        wait { stage.hovered == ["cell"] }
        XCTAssertEqual(stage.ground?.covers, [], "no toast is left over the window")
        XCTAssertEqual(stage.hovered, ["cell"])
        // Under a panel it covers nothing.
        stage.up = [.toast]
        wait { stage.ground?.covers.count == 1 }
        XCTAssertEqual(stage.ground?.covers.count, 1)
        stage.up = [.toast, .panel]
        wait { stage.ground?.covers == [] }
        XCTAssertEqual(stage.ground?.covers, [], "the panel lies over the toast")
    }

    /// The panels leave the toolbar undimmed and working, so its buttons light; under a picker's card or a sheet they are out of reach.
    func testTheToolbarKeepsItsHoverUnderAPanel() throws {
        let stage = try openStage()
        let place = try button(stage)
        stage.up = [.panel]
        spin()
        XCTAssertEqual(stage.hovered, ["button"], "at rest over the panel")
        MadeUpMouse.move(in: window, to: Self.row)
        spin()
        XCTAssertEqual(stage.hovered, [])
        go(to: place) { stage.hovered == ["button"] }
        XCTAssertEqual(stage.hovered, ["button"], "and come upon")
    }

    /// A control that goes from under the mouse says that it is no longer hovered, as SwiftUI's own `onHover` does: a deleted sub-task's
    /// bin, a theme's name in Settings and the Flipboard's dial go by it.
    func testWhatGoesFromUnderTheMouseIsNoLongerHovered() throws {
        struct Going: View {
            let stage: Stage
            var body: some View { if stage.up.contains(.card) { Site(name: "going", stage: stage) } else { Color.clear } }
        }
        let stage = Stage()
        stage.up = [.card]
        open(Going(stage: stage), size: NSSize(width: 300, height: 200))
        go(to: NSPoint(x: 100, y: 80)) { stage.hovered == ["going"] }
        XCTAssertEqual(stage.hovered, ["going"])
        stage.up = []
        spin()
        XCTAssertEqual(stage.hovered, [])
    }

    /// What a layer costs as it comes up: the row the mouse is on is drawn again, and of fifty no other (round 43: a tap's answer comes
    /// before what it opens).
    func testALayerDrawsOnlyWhatIsHovered() throws {
        final class CountingGround: HoverGround {
            var asked = 0
            override func isCovered(except id: AnyHashable?) -> Bool { asked += 1; return super.isCovered(except: id) }
        }
        final class Drawn { var count = 0 }
        struct Row: View {
            let drawn: Drawn
            @Environment(\.hoverCovers) private var covers
            @State private var isHovered = false
            var body: some View {
                let _ = drawn.count += 1
                Rectangle().fill(isHovered ? Color.white : .gray).frame(height: 8).hitHover { isHovered = $0 }
            }
        }
        struct Rows: View {
            let stage: Stage, drawn: Drawn
            var body: some View {
                VStack(spacing: 0) { ForEach(0..<50) { _ in Row(drawn: drawn) } }.hoverCovered(by: stage.up.contains(.panel))
            }
        }
        let stage = Stage(), window = CountingGround(), drawn = Drawn()
        open(Rows(stage: stage, drawn: drawn).environment(\.hoverCovers, HoverCovers(grounds: [window])), size: NSSize(width: 300, height: 440))
        XCTAssertEqual(window.asked, 0, "no row without the mouse asks")
        go(to: NSPoint(x: 150, y: 200)) { window.asked > 0 }
        XCTAssertGreaterThan(window.asked, 0)
        for layers in [[Stage.Layer.panel], []] {
            (window.asked, drawn.count) = (0, 0)
            stage.up = Set(layers)
            wait { drawn.count > 0 }
            spin()
            XCTAssertTrue((1...2).contains(window.asked), "one row asks: \(window.asked)")
            XCTAssertTrue((1...2).contains(drawn.count), "and loses its light, or has it back: \(drawn.count)")
        }
    }
}

/// The sheets, questions and alerts of a test are as good as clear and take no click: they stand on the screen of whoever is at this Mac.
@MainActor private enum ClearSheets {
    static var isOn = false {
        didSet {
            guard isOn != oldValue,
                  let real = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.beginSheet(_:completionHandler:))),
                  let clear = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.beginClearSheet(_:completionHandler:))) else { return }
            method_exchangeImplementations(real, clear)
        }
    }
}

private extension NSWindow {
    @objc dynamic func beginClearSheet(_ sheet: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)?) {
        sheet.alphaValue = 0
        sheet.ignoresMouseEvents = true
        beginClearSheet(sheet, completionHandler: completionHandler)
        sheet.alphaValue = 0
    }
}
#endif

#if os(macOS)
// MARK: The review of brief 229

extension HoverCoverTests {
    /// The app was busy (a page or a card being built) while the mouse slipped off a control and back: both words wait in the queue and
    /// come in one turn. `onHover` ends with the mouse on it, and so must `hitHover`.
    func testOffAndOnAgainWithinOneTurnIsStillHovered() throws {
        let stage = Stage()
        open(VStack(spacing: 0) {
            Site(name: "hit", stage: stage).frame(height: 100)
                .onHover { if $0 { stage.hovered.insert("plain") } else { stage.hovered.remove("plain") } }
            Color.black
        }, size: NSSize(width: 300, height: 200))
        let on = NSPoint(x: 100, y: 150)
        go(to: on) { stage.hovered == ["hit", "plain"] }
        XCTAssertEqual(stage.hovered, ["hit", "plain"])
        MadeUpMouse.move(in: window, to: NSPoint(x: 100, y: 40))
        MadeUpMouse.move(in: window, to: on)
        spin(0.4)
        XCTAssertEqual(stage.hovered, ["hit", "plain"], "off and on again")
        move(about: on)
        XCTAssertEqual(stage.hovered, ["hit", "plain"], "and it goes on moving there")
    }

    /// A tip that hangs in a popover (`hitTip`: the Flipboard's first switch, the board's Add task) is closed by a click on it, so with the
    /// mouse on it. The popover is a window of its own and says nothing as it goes: no `onHover(false)`, no `onDisappear`.
    func testATipClosedByAClickLeavesNoCoverOverTheWindow() throws {
        struct Tipped: View {
            let stage: Stage, tip: HITTip
            var body: some View {
                VStack(spacing: 0) {
                    Site(name: "row", stage: stage).frame(height: 100)
                    Color.black.frame(height: 40).hitTip(tip)
                }
                .background(GroundReader { stage.ground = $0 })
                .hoverWindow()
            }
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "tips-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Tips.configure([.displayFrequency(.immediate), .datastoreLocation(.url(folder))])
        // No other test's window shows one.
        defer { Tips.hideAllTipsForTesting() }
        // One without a rule to wait for; the popover and its style are every tip's.
        let stage = Stage(), tip = HITTip(.quickAddSyntax, generation: 229)
        let others = Set(NSApp.windows.map(ObjectIdentifier.init))
        open(Tipped(stage: stage, tip: tip), size: NSSize(width: 400, height: 140))
        func find() -> NSWindow? { NSApp.windows.first { !others.contains(ObjectIdentifier($0)) && $0 !== window && $0.isVisible } }
        for _ in 0..<200 where find() == nil { spin(0.02) }
        let popover = try XCTUnwrap(find(), "the tip's popover")
        popover.alphaValue = 0
        spin(0.5)
        popover.alphaValue = 0
        // Through the window's own event handling, so AppKit knows that the mouse is in there.
        let content = try XCTUnwrap(popover.contentView?.superview)
        for nudge in 0..<8 where stage.ground?.covers.isEmpty != false {
            for view in views(NSView.self, in: content) where view.trackingAreas.contains(where: { $0.owner === view }) {
                MadeUpMouse.move(over: view, to: NSPoint(x: view.bounds.midX + CGFloat(nudge), y: view.bounds.midY))
            }
            EventLoop.turn(0.12)
        }
        // The click.
        MadeUpMouse.leave()
        tip.invalidate(reason: .tipClosed)
        for _ in 0..<40 where popover.isVisible { EventLoop.turn(0.05) }
        XCTAssertFalse(popover.isVisible, "the tip has gone")
        EventLoop.turn(1)
        XCTAssertEqual(stage.ground?.covers, [], "nothing lies over the window any more")
        go(to: NSPoint(x: 100, y: 100)) { stage.hovered == ["row"] }
        XCTAssertEqual(stage.hovered, ["row"], "and its rows hover")
    }

    /// The tips that float in the window itself, Today's about the calendar and quick add's two: on one, the row under it is not hovered,
    /// and a click on it leaves nothing over the window. Quick add's second comes in the place of its first once a highlight has been seen, and
    /// lies over the list in its turn.
    ///
    /// What was done with the tips counts for the whole process, so all of them are new here, as after Settings' "Show tips again". (Until round 45
    /// this test closed the first alone. After any other test's quick add with a highlight the second took its place, and after one that had added
    /// a task with a phrase the first was used up and the second stood there from the start: either was taken for a cover left behind. The test's
    /// name puts it before `testATipClosed…`, which hides every tip of this process as it ends, and that can't be taken back.)
    func testAFloatingTipCoversWhatItLiesOnUntilItIsClosed() throws {
        struct Tipped: View {
            let stage: Stage, kind: HITTipKind
            var body: some View {
                let list = List { Site(name: "cell", stage: stage).frame(height: 340) }
                SwiftUI.Group {
                    if kind == .calendarInToday {
                        list.calendarInTodayTip(isToday: true)
                    } else {
                        list.overlay(alignment: .bottom) {
                            Color.black.frame(width: 340, height: 40).quickAddTips(hasHighlight: true).floatingQuickAddTip().padding(.bottom, 200)
                        }
                    }
                }
                .background(GroundReader { stage.ground = $0 })
                .hoverWindow()
            }
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "tips-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Tips.configure([.displayFrequency(.immediate), .datastoreLocation(.url(folder))])
        XCTAssertFalse(CalendarEvents.shared.isOn, "the calendar's tip is for whom calendar events are off")
        let generation = HITTips.generationKey(storeName: ModelContainerFactory.storeName), before = AppGroup.defaults.object(forKey: generation)
        HITTips.showAgain()
        defer { AppGroup.defaults.set(before, forKey: generation) }
        Task { await HITTip.settled.donate() }
        for (tips, onTip) in [([HITTipKind.calendarInToday], NSPoint(x: 240, y: 330)), ([.quickAddSyntax, .keepAsText], NSPoint(x: 240, y: 280))] {
            let stage = Stage()
            open(Tipped(stage: stage, kind: tips[0]), size: NSSize(width: 480, height: 400))
            go(to: NSPoint(x: 240, y: 60)) { stage.hovered == ["cell"] }
            XCTAssertEqual(stage.hovered, ["cell"], "beside the tip the list hovers")
            for tip in tips {
                // On a busy Mac a made-up move can go unheard, as in `PickerTests`: it moves again.
                for _ in 0..<5 where stage.ground?.covers.count != 1 { go(to: onTip) { stage.ground?.covers.count == 1 && stage.hovered == [] } }
                try keep(bitmap(of: XCTUnwrap(window.contentView)), as: "229 tip, \(tip)")
                let cover = stage.ground?.covers ?? []
                XCTAssertEqual(cover.count, 1, "the mouse is on \(tip)")
                XCTAssertEqual(stage.hovered, [], "and not on the row under it")
                // What the click calls: the tip goes from under a mouse at rest.
                HITTip(tip).invalidate(reason: .tipClosed)
                wait { stage.ground?.covers.isDisjoint(with: cover) == true }
                XCTAssertEqual(stage.ground?.covers.intersection(cover), [], "\(tip) is not left over the window; TipKit calls it \(HITTip(tip).status)")
            }
            XCTAssertEqual(stage.ground?.covers, [], "and nothing after the last")
            // At rest or, on a Mac with too much to do, at its next move.
            wait { stage.hovered == ["cell"] }
            go(to: NSPoint(x: onTip.x, y: onTip.y - 1)) { stage.hovered == ["cell"] }
            XCTAssertEqual(stage.hovered, ["cell"], "the row under it hovers again")
            MadeUpMouse.leave()
            window.close()
        }
    }
}
#endif
