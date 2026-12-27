import XCTest
@testable import HITListCore

/// The review of brief 216, the half that needs no app. Both tests failed on the builder's branch (af042b4f).
final class Review216Tests: XCTestCase {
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
