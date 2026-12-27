import XCTest
@testable import HITListCore

/// The review of brief 216, the half that needs no app. Every test here failed on the builder's branch (af042b4f).
final class Review216Tests: XCTestCase {
    /// A licence key or a recovery code in groups. `reworded` sets a digit apart from the letters after it ("500ml" →
    /// "500 ml") and `groups` makes words of capitals before `numbers` asks whether the whole is a code: then no piece of
    /// it looks like one. Every character is shown, in a shape Duet's own filter no longer knows. Of two thousand made-up
    /// keys of three or four groups of four, about half came through whole.
    func testAKeyInGroupsIsMaskedNotRespelled() {
        func bare(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        for key in ["GARZ-H7GW-9JPT-A4P6", "TZUJ-2EYW-W9TE", "8LYZ-2GCF-RT8E", "Q2W5 UYQZ FUHD UV7G"] {
            let shown = ClaudeAskMask.plain("Printer licence " + key)
            XCTAssertFalse(bare(shown).contains(bare(key)), "\(key) is shown as “\(shown)”")
        }
    }

    /// Recovery codes come ten to a page, one on a line. The first is hidden for the words before it, the others are not.
    func testEveryLineOfAListOfRecoveryCodesIsMasked() {
        let codes = ["c8n4-3ujj", "5drj-8feb", "n2d7-7zwm", "q5u4-7thu"]
        let shown = ClaudeAskMask.plain("Recovery codes:\n" + codes.joined(separator: "\n"), lines: true)
        let bare = shown.filter { $0.isLetter || $0.isNumber }
        for code in codes { XCTAssertFalse(bare.contains(code.filter { $0 != "-" }), "\(code) in “\(shown)”") }
    }

    /// A line that ends in a year and the next one's own number are read as one number, over the line's end: an agenda
    /// loses its second line's start.
    func testNumberedLinesOfADescriptionStayApart() {
        let agenda = "1. Budget 2027\n2. Hiring\n3. Office"
        XCTAssertEqual(ClaudeAskMask.plain(agenda, lines: true), agenda)
    }

    /// Ordinary titles with nothing in them to keep back lose the words that make them a task: a mask takes everything
    /// after a colon, a count after "order", or two numbers that `reworded` itself has just put side by side
    /// ("500ml" → "500 ml").
    func testOrdinaryTitlesKeepWhatTheySay() {
        for (title, words) in [
            ("Keys: copy for Ana", "copy for Ana"),
            ("Login: fix the button", "fix the button"),
            ("Code: review Sam’s change", "review"),
            ("Order 100 business cards", "100"),
            ("Buy 12 500ml bottles of water", "500"),
            ("Buy the iPhone 17 256GB for Ana", "256"),
            ("Buy an SD card 128GB", "128"),
        ] {
            let shown = ClaudeAskMask.plain(title)
            XCTAssertTrue(shown.contains(words), "“\(title)” is shown as “\(shown)”")
        }
    }

    /// The rule asks a sub-task's own parent and no further. Two devices can nest one deeper for a while
    /// (`Deduplicator.repairSubtasks` puts it right after the next import).
    func testATaskBelowAHiddenSubtaskIsHidden() {
        final class Node {
            let name: String, labels: [String], parent: Node?
            init(_ name: String, _ labels: [String] = [], parent: Node? = nil) { self.name = name; self.labels = labels; self.parent = parent }
        }
        let secret = Node("secret", ["private"]), child = Node("child", parent: secret), below = Node("below", parent: child)
        let rule = ClaudeAccessRule(mode: .allExceptHidden)
        XCTAssertEqual(rule.visible([secret, child, below], labelNames: \.labels, parent: \.parent).map(\.name), [])
    }
}
