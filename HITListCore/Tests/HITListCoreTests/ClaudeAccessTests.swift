import XCTest
@testable import HITListCore

/// The Claude connector's privacy rule (brief 43): mode × labels → the visible tasks.
final class ClaudeAccessTests: XCTestCase {
    final class Node {
        let name: String
        let labels: [String]
        let parent: Node?
        init(_ name: String, _ labels: [String] = [], parent: Node? = nil) {
            self.name = name; self.labels = labels; self.parent = parent
        }
    }

    private func visibleNames(_ rule: ClaudeAccessRule, _ nodes: [Node]) -> [String] {
        rule.visible(nodes, labelNames: \.labels, parent: \.parent).map(\.name)
    }

    private let plain = Node("plain")
    private lazy var secret = Node("secret", ["Private"])
    private lazy var shared = Node("shared", ["claude", "home"])
    private lazy var both = Node("both", ["claude", "private"])
    private lazy var secretChild = Node("secret child", parent: secret)
    private lazy var sharedChild = Node("shared child", ["private"], parent: shared)
    private lazy var all = [plain, secret, shared, both, secretChild, sharedChild]

    /// "All tasks but @private": every task except those labelled @private.
    private let allBut = ClaudeAccessRule(mode: .allExceptHidden)

    func testTheDefaultIsOnlyTasksWithClaude() {
        // George, 2026-11-05: "make 'Only tasks with @claude' the default/leftmost option".
        let rule = ClaudeAccessRule()
        XCTAssertEqual(rule.mode, .onlyShared)
        XCTAssertEqual(rule.ruleLabel, "claude")
        XCTAssertEqual(visibleNames(rule, all), ["shared"], "@private hides here too, beside @claude and under it")
    }

    func testAllButPrivateHidesOnlyPrivateTasks() {
        let rule = allBut
        XCTAssertEqual(rule.ruleLabel, "private")
        XCTAssertEqual(visibleNames(rule, all), ["plain", "shared"],
                       "@private hides case-insensitively; a subtask hides with its parent, and by its own @private too")
    }

    /// Round 32 (brief 157, the privacy review's finding 2): "All tasks but @private" never shows a task the person
    /// marked private, wherever it sits: a sub-task labelled @private under a visible task stays hidden. The other way
    /// round is unchanged: a sub-task's own labels never make it visible when its parent is hidden. Since brief 216 the
    /// same holds in "Only tasks with @claude".
    func testAPrivateSubtaskStaysHiddenUnderAVisibleParent() {
        let visibleParent = Node("errands")
        let privateChild = Node("pharmacy", ["Private"], parent: visibleParent)
        let plainChild = Node("bank", ["home"], parent: visibleParent)
        XCTAssertEqual(visibleNames(allBut, [visibleParent, privateChild, plainChild]), ["errands", "bank"])
        let claudeChild = Node("ask", ["claude"], parent: visibleParent)
        let shared = ClaudeAccessRule(mode: .onlyShared)
        XCTAssertEqual(visibleNames(shared, [visibleParent, claudeChild]), [], "in @claude mode a sub-task follows its parent")
        let sharedParent = Node("party", ["claude"])
        XCTAssertEqual(visibleNames(shared, [sharedParent, Node("ring", ["PRIVATE"], parent: sharedParent), Node("cake", parent: sharedParent)]),
                       ["party", "cake"])
    }

    func testOnlySharedShowsOnlyClaudeTasks() {
        let rule = ClaudeAccessRule(mode: .onlyShared)
        XCTAssertEqual(rule.ruleLabel, "claude")
        XCTAssertEqual(visibleNames(rule, all), ["shared"], "never one that is @private, whatever other label it has")
    }

    /// Two devices can nest sub-tasks deeper than one, or in a ring, until the next tidying. @private hides whatever sits
    /// below it at any depth, in both modes; and what has no top to go by is hidden.
    func testPrivateHidesEverythingBelowItAtAnyDepth() {
        for (mode, label) in [(ClaudeAccessRule.Mode.allExceptHidden, "home"), (.onlyShared, "claude")] {
            let rule = ClaudeAccessRule(mode: mode)
            let top = Node("top", [label]), secret = Node("secret", ["private", "claude"], parent: top)
            let below = Node("below", ["claude"], parent: secret), deepest = Node("deepest", ["claude"], parent: below)
            let open = Node("open", parent: Node("between", parent: top))
            XCTAssertEqual(visibleNames(rule, [top, secret, below, deepest, open]), ["top", "open"], mode.rawValue)
        }
        final class Ring { var above: Ring? }
        let one = Ring(), two = Ring()
        one.above = two
        two.above = one
        XCTAssertEqual(ClaudeAccessRule(mode: .allExceptHidden).visible([one, two], labelNames: { _ in [] }, parent: \.above).count, 0)
        one.above = nil
    }

    /// Settings keeps a label's name without its spaces; the label card and Todoist's import keep them. However it is typed,
    /// it is one label, for hiding and for sharing (brief 216, third round: one of several words hid nothing).
    func testALabelIsOneHoweverItIsTyped() {
        for name in ["Not for Claude", "not for claude", "NotforClaude", " NOT  FOR\u{00A0}CLAUDE ", "Nót för Claude", "@Not for Claude", "Not for\u{200B} Claude"] {
            for typed in ["Not for Claude", "@notforclaude"] {
                XCTAssertFalse(ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: typed).allows(labelNames: ["home", name]), "\(typed), \(name)")
                XCTAssertFalse(ClaudeAccessRule(mode: .onlyShared, hiddenLabel: typed).allows(labelNames: [name, "claude"]), "\(typed), \(name)")
                XCTAssertTrue(ClaudeAccessRule(mode: .onlyShared, sharedLabel: typed).allows(labelNames: [name]), "\(typed), \(name)")
            }
        }
        for name in ["Not for Claudia", "for Claude", "Not-for-Claude", ""] {
            XCTAssertTrue(ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "Not for Claude").allows(labelNames: [name]), name)
        }
        XCTAssertEqual(ClaudeAccessRule(mode: .onlyShared, sharedLabel: "For Claude").labelsKeepingAccess(["For claude"]), ["For claude"], "there already")
    }

    /// One name for both labels: the mode on the page says what it does.
    func testOneNameForBothLabels() {
        let node = Node("note", ["mine"])
        XCTAssertEqual(visibleNames(ClaudeAccessRule(mode: .onlyShared, hiddenLabel: "Mine", sharedLabel: "mine"), [plain, node]), ["note"])
        XCTAssertEqual(visibleNames(ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "Mine", sharedLabel: "mine"), [plain, node]), ["plain"])
    }

    func testLabelNamesAreEditableAndNormalised() {
        let rule = ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "  @Home ", sharedLabel: "@@ai helper")
        XCTAssertEqual(rule.hiddenLabel, "Home")
        XCTAssertEqual(rule.sharedLabel, "aihelper")
        XCTAssertEqual(visibleNames(rule, all), ["plain", "secret", "both", "secret child"])
        XCTAssertEqual(ClaudeAccessRule(hiddenLabel: " @ ", sharedLabel: "").hiddenLabel, "private", "blank falls back")
        XCTAssertEqual(ClaudeAccessRule(hiddenLabel: " @ ", sharedLabel: "").sharedLabel, "claude")
    }

    func testHiddenTasksAreUnreachableById() {
        // The app resolves an id only among the visible tasks; a hidden id looks exactly like a missing one.
        let rule = allBut
        let byName = Dictionary(uniqueKeysWithValues: rule.visible(all, labelNames: \.labels, parent: \.parent).map { ($0.name, $0) })
        XCTAssertNil(byName["secret"])
        XCTAssertNil(byName["secret child"])
        XCTAssertNil(byName["shared child"], "a sub-task labelled @private, under a visible parent (brief 157)")
        XCTAssertNotNil(byName["shared"])
    }

    func testContainersAreNamedOnlyWithAVisibleTaskOrNone() {
        let rule = allBut
        XCTAssertTrue(rule.showsContainer(holding: [Node]() , labelNames: \.labels, parent: \.parent), "an empty Group hides nothing")
        XCTAssertFalse(rule.showsContainer(holding: [secret, secretChild], labelNames: \.labels, parent: \.parent),
                       "a Group of hidden tasks must not leak its name")
        XCTAssertTrue(rule.showsContainer(holding: [secret, plain], labelNames: \.labels, parent: \.parent))
    }

    func testOnlySharedModeKeepsTheSharedLabelOnClaudesWrites() {
        let shared = ClaudeAccessRule(mode: .onlyShared)
        XCTAssertEqual(shared.labelsKeepingAccess(["home"]), ["home", "claude"])
        XCTAssertEqual(shared.labelsKeepingAccess(["Claude"]), ["Claude"], "already there, any case")
        XCTAssertEqual(allBut.labelsKeepingAccess(["home"]), ["home"], "nothing to keep in the other mode")
        XCTAssertEqual(shared.labelsKeepingAccess(["Private", "home"]), ["Private", "home"], "hidden on purpose, never shared")
    }

    func testModeRawValuesAreStable() {
        XCTAssertEqual(ClaudeAccessRule.Mode.allCases.map(\.rawValue), ["allExcept", "onlyShared"], "stored in settings")
    }
}
