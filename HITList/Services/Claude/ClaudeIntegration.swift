import Foundation
import HITListCore

/// What Settings → Claude shows, and what turning the integration on says first (brief 49, George on
/// 2026-11-05: "disabled entirely by default; only offer the privacy option when the user intentionally
/// enables the Claude integration"). Plain values, so tests pin the gating.
///
/// Off (the default), the section is one switch and one sentence: no privacy choice, no setup snippets, no
/// Test connection, no Copy for Claude, and on the Mac no message port (`ClaudeConnector`), so the helper
/// answers `ClaudeWire.accessOffMessage`. The switch is the setting 0.6.0 called "Allow Claude"
/// (`ClaudeSettings.isAllowed`, the key the helper reads), so whoever turned that on keeps it on.
enum ClaudeIntegration {
    /// The pieces of Settings → Claude, in the order they appear.
    enum Part: Equatable, CaseIterable {
        /// The one switch, "Claude integration", with its sentence.
        case master
        /// Which tasks Claude sees: Only tasks with @claude / All tasks but @private, the label, Visible now.
        case privacy
        /// Whether Claude may delete and organize (round 42): where something of Claude's can ask at all.
        case permission
        /// The connector of the Claude account (round 42): on a device that has a relay (Settings → Stream Ring).
        case account
        /// Copy for Claude and Share….
        case export
        /// Mac: the Claude Desktop and Claude Code snippets.
        case setup
        /// Mac: Test connection, of those two.
        case test
        /// Mac: the steps for Claude Duet by way of a shortcut (brief 216), where Duet can't have the account's connector.
        case duet
    }

    static func parts(enabled: Bool, mac: Bool, relay: Bool = false) -> [Part] {
        guard enabled else { return [.master] }
        var parts: [Part] = [.master, .privacy]
        if mac || relay { parts.append(.permission) }
        if relay { parts.append(.account) }
        parts.append(.export)
        if mac { parts += [.setup, .test] }
        if mac, !relay { parts.append(.duet) }
        return parts
    }

    /// Whether anything outside Settings may offer Copy for Claude (a menu, a share sheet, Browse). Nothing
    /// does today; anything that ever does asks this first.
    static func offersExport(_ settings: ClaudeSettings = ClaudeSettings()) -> Bool { settings.isAllowed }

    static let switchTitle = "Claude integration"

    /// The "Claude sees" choice, left to right (George, 2026-11-05): "Only tasks with @claude" first, the default,
    /// then "All tasks but @private", each with the label as named in Settings.
    static func modeChoices(for rule: ClaudeAccessRule) -> [(mode: ClaudeAccessRule.Mode, title: String)] {
        [(.onlyShared, "Only tasks with @\(rule.sharedLabel)"), (.allExceptHidden, "All tasks but @\(rule.hiddenLabel)")]
    }

    /// The sentence under the switch: what the integration does, on this device.
    static func summary(mac: Bool, relay: Bool = false) -> String {
        relay
            ? "Lets Claude read and update the tasks you choose: Claude Duet, claude.ai and its phone apps once you connect your account\(mac ? ", and Claude Desktop and Claude Code on this Mac" : "")."
            : mac
            ? "Lets Claude Desktop, Claude Code and Claude Duet on this Mac read and update the tasks you choose."
            : "Lets you copy the tasks you choose for Claude or any other assistant, and lets the Ask HITList action in Shortcuts read and update them."
    }

    /// Under What Claude Sees: what the label does, and who goes by it on this device.
    static func accessFooter(rule: ClaudeAccessRule, mac: Bool, relay: Bool = false) -> String {
        let label = switch rule.mode {
        case .allExceptHidden: "Label a task @\(rule.hiddenLabel) to keep it from Claude."
        // Since brief 216's second round @private hides here too; with one name for both labels it can't.
        case .onlyShared: "Label a task @\(rule.sharedLabel) to share it with Claude; tasks Claude adds get the label too."
            + (rule.allows(labelNames: [rule.sharedLabel, rule.hiddenLabel]) ? "" : " One that is @\(rule.hiddenLabel) as well stays hidden.")
        }
        // Round 42: with the account's connector any of the devices may answer, each by its own choice.
        if relay {
            return "\(label) A hidden task's subtasks are hidden with it. Every Claude app follows this choice, and none reaches HITList while Claude integration is off. Each of your devices has its own choice: make it the same on all."
        }
        return mac
            ? "\(label) A hidden task's subtasks are hidden with it. With Claude integration off, Claude Desktop, Claude Code and Ask HITList get nothing."
            : "\(label) Copy for Claude and the Ask HITList action in Shortcuts follow this. Claude Duet reaches HITList through your Mac, even when you ask it on your iPhone; set it up in HITList there. Claude's own iPhone app can't connect to HITList."
    }

    // MARK: Claude Duet (brief 216)

    /// Duet takes no local helper: it runs shortcuts the person made and chose. The shortcut is named for its one action,
    /// because its name is all Duet knows of it.
    static let shortcutName = "Ask HITList"

    static let duetSteps: [(title: String, detail: String)] = [
        ("Make a shortcut", "In Shortcuts, make a shortcut with one action, HITList's \(shortcutName). Set its Request to Shortcut Input, and name the shortcut \(shortcutName)."),
        ("Choose it in Duet", "In Duet: Settings → This Mac → Shortcuts. Click Set Up…, then Install. Then click Choose…, pick \(shortcutName), and click Try to check it."),
    ]

    static let shortcutsURL = URL(string: "shortcuts://")!

    /// What the choice above covers, and the two things it can't.
    static func duetFooter(rule: ClaudeAccessRule) -> String {
        let hidden = switch rule.mode {
        case .allExceptHidden: "@\(rule.hiddenLabel) tasks too"
        case .onlyShared: "tasks without @\(rule.sharedLabel) too"
        }
        return "Duet asks you before each run, and the answer holds only what Claude sees above. HITList's other Shortcuts actions don't follow that choice, so give Duet only this one. When Duet is allowed to see or control HITList's window, it sees what is on the screen, \(hidden)."
    }

    /// The question before the switch goes on (HIG, generative AI: say what is used and how, ask first).
    struct Confirmation: Equatable {
        let title: String
        let message: String
        let confirm: String
    }

    /// `account`: "Connect your Claude account" is on from before, so that one asks again as soon as this is on, and gets its copy.
    static func confirmation(rule: ClaudeAccessRule, mac: Bool, account: Bool = false) -> Confirmation {
        let sees = switch rule.mode {
        case .allExceptHidden: "all tasks but those with @\(rule.hiddenLabel)"
        case .onlyShared: "only tasks with @\(rule.sharedLabel)"
        }
        let again = "Your Claude account is still connected here through your relay, and can do so at once."
        let message = mac
            ? "Claude Desktop, Claude Code and Claude Duet on this Mac will be able to read your tasks, add tasks, complete them and change them, each once you connect it. \(account ? again + " " : "")Claude deletes nothing unless you allow that too. It sees \(sees); you can change that next. What Claude reads goes to Anthropic under your Claude account's terms. Turn this off at any time."
            : "Copy for Claude will copy \(sees) as text, for you to paste into a chat with Claude or any other assistant, and the Ask HITList action in Shortcuts will be able to read, add, complete and change the same tasks; you can change which tasks next. \(account ? again : "HITList sends nothing on its own.") Turn this off at any time."
        return Confirmation(title: "Turn On Claude Integration?", message: message, confirm: "Turn On")
    }

    /// The switch with its question: turning it on asks first (`isAsking`) and goes on only on `confirm()`;
    /// turning it off needs no question.
    struct Switch: Equatable {
        private(set) var isOn: Bool
        private(set) var isAsking = false

        init(isOn: Bool) { self.isOn = isOn }

        /// The switch was moved to `on`.
        mutating func request(_ on: Bool) {
            if on {
                if !isOn { isAsking = true }
            } else {
                isOn = false
                isAsking = false
            }
        }

        mutating func confirm() {
            guard isAsking else { return }
            isAsking = false
            isOn = true
        }

        mutating func cancel() { isAsking = false }
    }
}
