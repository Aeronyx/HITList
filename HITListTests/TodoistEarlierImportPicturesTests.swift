import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Brief 218: the preview's card with its orange line, drawn at the width it has on the Mac's Data page and on an iPhone 16.
/// Always laid out and checked (the line wraps, whole, inside the card's insets); with `HITLIST_MEASURE=1`
/// (`TEST_RUNNER_HITLIST_MEASURE=1` through xcodebuild) the pictures are kept with the result, at the screen's scale.
@MainActor
final class TodoistEarlierImportPicturesTests: XCTestCase {
    #if os(macOS)
    /// The Data page: at most 620 pt wide, `HITSpacing.xl` at each side.
    private let width = MacSettingsPage.contentMaxWidth - 2 * HITSpacing.xl
    private let scale: CGFloat = 2
    private let device = "Mac"
    #else
    /// An iPhone 16's Settings sheet.
    private let width: CGFloat = 393 - 2 * HITSpacing.l
    private let scale: CGFloat = 3
    private let device = "iPhone 16"
    #endif

    private var lines: [(name: String, earlier: TodoistEarlierImport)] {
        var completedOnly = TodoistEarlierImport(open: 386, goneThere: 43, day: "Dec 2", undos: 2)
        completedOnly.completedOnly = true
        return [("two imports", TodoistEarlierImport(open: 386, goneThere: 43, heldBack: 25, day: "Dec 2", undos: 2)),
                ("one import", TodoistEarlierImport(open: 386, goneThere: 43, day: "Dec 2")),
                ("none gone", TodoistEarlierImport(open: 386, day: "Dec 2")),
                ("one task", TodoistEarlierImport(open: 1, goneThere: 1, day: "Dec 2")),
                ("nothing left here", TodoistEarlierImport(open: 0, heldBack: 41, day: "Dec 2")),
                ("from files", TodoistEarlierImport(open: 4, byTitleOnly: 4, day: "Nov 3")),
                ("completed only", completedOnly),
                ("after Undo", TodoistEarlierImport(kept: 3))]
    }

    func testTheLineIsWholeAndInsideTheCard() throws {
        for (name, earlier) in lines {
            let text = TodoistImportCard.endKeptWhole(try XCTUnwrap(earlier.line))
            let row = try drawn(TodoistWarningLine(text: text).frame(width: width))
            // One line of the same type, and the row's own padding: a row that cut the words would be a line high.
            let one = try drawn(TodoistWarningLine(text: "Import").frame(width: width))
            XCTAssertGreaterThan(row.height, one.height + 10, "\(name): the words wrap")
            XCTAssertEqual(row.width, width, accuracy: 0.5, name)
        }
        XCTAssertGreaterThanOrEqual(HITSpacing.l, 12, "the row's sides: the floor from text to a card's border")
    }

    /// The row's name and what follows it are never broken on the Mac, and nothing but its spaces changes.
    func testTheEndStaysOnOneLineOnTheMac() throws {
        for (name, earlier) in lines {
            let line = try XCTUnwrap(earlier.line), shown = TodoistImportCard.endKeptWhole(line)
            XCTAssertEqual(shown.replacingOccurrences(of: "\u{00A0}", with: " "), line, name)
            let end = shown[try XCTUnwrap(shown.range(of: "“", options: .backwards)).lowerBound...]
            #if os(macOS)
            XCTAssertFalse(end.contains(" "), "\(name): \(end)")
            #else
            XCTAssertTrue(end.contains(" "), "\(name): the iPhone's text sees to it, at every text size")
            #endif
        }
    }

    func testPictures() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MEASURE"] == "1", "pictures on demand")
        let now = Date(), day0 = now.addingTimeInterval(-24 * 86_400)
        let folder = FileManager.default.temporaryDirectory.appending(path: "todoist-218-pictures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        StubTodoist.reset()
        defer { StubTodoist.reset(); try? FileManager.default.removeItem(at: folder) }
        let road = TodoistLastImportTests.Road("pictures", folder: folder, now: now)
        try await road.firstImport(MadeUpTodoist.dayZero(now: now, day0: day0), on: day0)
        try await road.connect(MadeUpTodoist.later(now: now, day0: day0))
        let plan = try XCTUnwrap(road.model.plan)
        for (name, earlier) in lines {
            road.model.earlierImport = earlier
            let card = TodoistImportCard(model: road.model, plan: plan)
                .frame(width: width)
                .padding(HITSpacing.xl)
                .background(Theme.background)
                .foregroundStyle(HITColor.text)
                .environment(\.colorScheme, .dark)
                .modelContainer(road.container)
            let renderer = ImageRenderer(content: card)
            renderer.scale = scale
            #if os(macOS)
            let image = try XCTUnwrap(renderer.nsImage)
            let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            #else
            let png = try XCTUnwrap(renderer.uiImage?.pngData())
            #endif
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "218 \(device), \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func drawn(_ view: some View) throws -> CGSize {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        let image = try XCTUnwrap(renderer.cgImage)
        return CGSize(width: CGFloat(image.width) / renderer.scale, height: CGFloat(image.height) / renderer.scale)
    }
}
