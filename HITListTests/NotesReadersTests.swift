import CryptoKit
import SwiftData
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// Round 44, brief 231: whoever only shows a description shows its words, not its Markdown. The rules are core's
/// (`TaskNotesTests`); here is that each place asks for them.
@MainActor
final class NotesReadersTests: XCTestCase {
    private let markdown = "- **Call** the bank about *the card*\n- See [the form](https://forms.example/card)\n    1. Print it\n\nThen <u>sign</u> it."

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func task(_ notes: String) -> TaskItem {
        let task = TaskItem(title: "Card", notes: notes)
        context.insert(task)
        return task
    }

    private func shared(_ notes: String) throws -> SharedRow {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "List")
        let task = try store.addTask(to: list.id, title: "Card", notes: notes)
        return SharedRow(task: task, list: try XCTUnwrap(store.list(list.id)))
    }

    // MARK: Search and filters

    func testSearchAndFiltersLookThroughTheWords() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for notes in [task(markdown).filterNotes, try shared(markdown).filterNotes] {
            XCTAssertTrue(notes.contains("Call the bank about the card"), notes)
            XCTAssertTrue(notes.contains("forms.example"), "the address behind a link can still be looked for")
            XCTAssertFalse(notes.contains("*"), notes)
        }
        let mine = task(markdown)
        XCTAssertTrue(try FilterQuery("search: call the bank").matches(mine, now: now))
        XCTAssertTrue(try FilterQuery("search: then sign it").matches(mine, now: now))
        XCTAssertTrue(TaskOrdering.matchesSearch(mine, words: ["card", "bank", "sign"]))
        XCTAssertFalse(TaskOrdering.matchesSearch(mine, words: ["card", "banker"]))
        XCTAssertEqual(task("5*3*2 of snake_case").filterNotes, "5*3*2 of snake_case")
    }

    // MARK: Spotlight

    /// The fingerprint as it was in 1.0.2. One of these changing is a description indexed again on every device.
    private func fingerprintBefore(_ task: TaskItem) -> String {
        let fields = [task.title, task.notes, "", "", "", ""]
        return SHA256.hash(data: Data(fields.joined(separator: "\u{1F}").utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    func testSpotlightShowsWordsAndIndexesPlainNotesOnce() {
        for notes in ["", "Two nights", "a\r\nb - c\n", "5*3*2", "2026. A year", "\\\\server\\x", "https://a.example/a_b"] {
            XCTAssertEqual(SpotlightRecord(task(notes)).fingerprint, fingerprintBefore(task(notes)), notes.debugDescription)
        }
        XCTAssertNotEqual(SpotlightRecord(task(markdown)).fingerprint, fingerprintBefore(task(markdown)), "what is shown is another line now")
        XCTAssertEqual(TaskEntity(spotlight: task(markdown)).spotlightDescription,
                       "• Call the bank about the card • See the form     1. Print it  Then sign it.")
    }

    // MARK: A calendar's event

    func testAnEventGetsWordsAndAddresses() throws {
        let link = try XCTUnwrap(URL(string: "hitlist://task/1"))
        for hasTime in [true, false] {
            let draft = CalendarDay.draft(title: "Card", notes: markdown, due: Date(timeIntervalSince1970: 1_800_000_000), hasTime: hasTime, link: link)
            XCTAssertEqual(draft.notes, "• Call the bank about the card\n• See the form (https://forms.example/card)\n    1. Print it\n\nThen sign it.")
        }
    }

    // MARK: Raw, as it always was

    func testWhatGoesElsewhereWholeStaysMarkdown() throws {
        let mine = task(markdown)
        try context.save()
        XCTAssertEqual(try SnapshotBuilder.build(from: context).tasks.first?.notes, markdown)
        XCTAssertTrue(try ClaudeExport.text(for: SnapshotBuilder.build(from: context)).contains("**Call** the bank"))
        XCTAssertTrue(ClaudeExport.schemaNote.contains("Markdown"))
        XCTAssertEqual(mine.notes, markdown)
    }

    // MARK: Rows

    /// The three rows a description is read out for: a task's, a shared task's, and Upcoming's week.
    func testRowsAreReadOutInWords() throws {
        let now = Date(), mine = task(markdown), theirs = try shared(markdown)
        let parts = [
            TaskRow(task: mine, now: now, onToggleCompletion: {}).speechParts,
            SharedTaskListRow(row: theirs, now: now, onToggleCompletion: {}).speechParts,
            WeekChip(entry: .own(mine), now: now, height: 28, onToggle: {}, onOpen: {}).speech,
            WeekChip(entry: .shared(theirs), now: now, height: 28, onToggle: {}, onOpen: {}).speech,
        ]
        for part in parts { XCTAssertEqual(part.notes, "Call the bank about the card") }
        XCTAssertNil(TaskRow(task: task(" \n"), now: now, onToggleCompletion: {}).speechParts.notes)
    }

    // MARK: Pictures

    /// Review Inbox's card and the rows, to look at (`hit pics`), and what can be measured of them.
    func testPictures() throws {
        let long = """
            **Renew the card** before the *15th*, or the <u>old one</u> stops.

            - Bring the ~~blue~~ form, filled in and signed on both of its sides, because they send you home without it
                - and a photo
            1. Ring `0800` first
            2. See [the list](https://forms.example/card)

            12. Then this line is a long one too, so that it goes on into a second line and has to be cut somewhere on it
            13. Never seen
            """
        #if os(macOS)
        let width: CGFloat = 420
        #else
        let width: CGFloat = 330
        #endif
        for (name, notes) in [("everything", long), ("one line", "Two nights"), ("a full page", String(repeating: "Word upon word. ", count: 80)),
                              ("many lines", (1...12).map { "- Line \($0)" }.joined(separator: "\n"))] {
            let image = try picture(NotesPreview(notes: notes).frame(width: width, alignment: .leading).padding(24), "preview, \(name)")
            // Eight lines of text at the most, and some blank ones' halves.
            XCTAssertLessThan(image.height, 48 + 9 * 24, name)
        }
        let rows = VStack(alignment: .leading, spacing: 16) {
            ForEach([markdown, "**Bold** start, then *more* of `it`", "Two nights", "# Heading", "---\nAfter a rule"], id: \.self) { notes in
                VStack(alignment: .leading, spacing: 4) {
                    Text("A task").font(HITType.taskTitle)
                    TaskRowNotes(notes: notes)
                }
            }
        }
        _ = try picture(rows.frame(width: width, alignment: .leading).padding(24), "rows")
    }

    private func picture(_ view: some View, _ name: String) throws -> CGSize {
        let renderer = ImageRenderer(content: view.background(Theme.background).environment(\.colorScheme, .dark))
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage)
        #if os(macOS)
        let picture = XCTAttachment(image: NSImage(cgImage: image, size: .zero))
        #else
        let picture = XCTAttachment(image: UIImage(cgImage: image))
        #endif
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        return CGSize(width: image.width / 3, height: image.height / 3)
    }
}
