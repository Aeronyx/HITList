import Foundation
import HITListCore

/// The words of Settings → Claude → Claude Account (round 42, brief 223), and the few HITList says to Claude about itself there.
/// Plain values, so the tests read them. None names how HITList syncs.
enum ClaudeAccountWords {
    static let title = "Claude Account"
    static let switchTitle = "Connect your Claude account"
    static let switchSubtitle = "For Claude Duet, claude.ai and Claude on your phone"

    /// "Mac", "iPhone" or "iPad", as the relay names a platform.
    static func deviceName(_ platform: String?) -> String {
        switch platform {
        case "macOS": "Mac"
        case "iOS": "iPhone"
        case "iPadOS": "iPad"
        default: "other device"
        }
    }

    /// Under the group: who does the work, and what passes where.
    static func footer(device: String) -> String {
        "Claude asks through your own relay, the one your Stream ring uses, and HITList on this \(device) does the work. Tasks hidden from Claude never leave it. What Claude reads becomes part of your chat."
    }

    // MARK: The status

    /// The line and what stands under it. `trouble`: drawn as one.
    struct Line: Equatable {
        var title: String
        var detail: String?
        var trouble = false
    }

    /// `problem`: the relay didn't say how it stands just now. With its socket open, and its word from before, that is no more than a
    /// moment's silence.
    static func line(_ state: ClaudeAccountConnector.State, status: ConnectorStatus?, problem: StreamInboxProblem? = nil, now: Date) -> Line {
        if let problem, state != .ready || status == nil { return Line(title: "Not connected", detail: words(problem), trouble: true) }
        return switch state {
        case .off: Line(title: "Off")
        case .noRelay: Line(title: "Not connected", detail: words(.notALink), trouble: true)
        case .connecting, .asleep: Line(title: "Connecting…")
        case .trouble(let problem): Line(title: "Not connected", detail: words(problem), trouble: true)
        case .ready:
            if let apps = status?.apps, !apps.isEmpty {
                Line(title: "Connected to Claude", detail: used(apps.compactMap(\.lastUsedAt).max(), now: now))
            } else {
                Line(title: "Ready", detail: "Now add HITList to Claude, with the three steps below.")
            }
        }
    }

    static func used(_ date: Date?, now: Date) -> String {
        date.map { "Last used \(StreamRingWords.ago($0, now: now))" } ?? "Not used yet"
    }

    /// One app that signed in.
    static func appDetail(_ app: ConnectorStatus.App, now: Date) -> String {
        let since = app.since.map { "Since \($0.formatted(.dateTime.month(.abbreviated).day()))" }
        return [since, used(app.lastUsedAt, now: now)].compactMap(\.self).joined(separator: " · ")
    }

    /// Changes that wait on the relay for a device: this one, if it is there (`isReady`).
    static func waiting(_ count: Int, isReady: Bool) -> String {
        let when = isReady ? "and will be made in a moment" : "until HITList is connected"
        return count == 1 ? "1 change waits \(when)" : "\(count) changes wait \(when)"
    }

    /// What this device lets Claude see, as the choice above the group is worded.
    static func sees(_ rule: ClaudeAccessRule) -> String {
        ClaudeIntegration.modeChoices(for: rule).first { $0.mode == rule.mode }?.title ?? ""
    }

    /// Another device that answers Claude too and goes by another choice.
    static func differs(_ device: ConnectorStatus.Device) -> Line {
        Line(title: "Your \(deviceName(device.platform)) lets Claude see something else",
             detail: "There it is “\(device.sees ?? "")”. Claude is answered by whichever device is awake, so choose the same on both.", trouble: true)
    }

    // MARK: The steps

    static let stepsTitle = "Add HITList to Claude"
    static let stepsFooter = "Once added, it works in every Claude app you are signed in to, Duet too. Claude asks before it changes something unless you allow it always."
    static let connectorsPage = URL(string: "https://claude.ai/customize/connectors")!
    static let steps: [(title: String, detail: String)] = [
        ("Copy the address", "The address of your own relay."),
        ("Add a custom connector", "In Duet, open Connections and choose Add Custom Connector, or do it on claude.ai. Paste the address, name it HITList, then connect."),
        ("Type the code", "The page Claude opens asks for it. A code works once, for ten minutes."),
    ]
    static let copyAddress = "Copy"
    static let openConnectors = "Open claude.ai"
    static let showCode = "Show Code"
    static let newCode = "New Code"

    /// Where the code is typed is named, so that a page of somebody else's that asks for it is known for one.
    static func codeLeft(_ code: ConnectorCode, relay: String?, now: Date) -> String {
        let minutes = Int((code.expiresAt.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0 else { return "This code has run out. Make a new one." }
        return "Type this only on the page at \(relay ?? "your relay's address"). \(minutes == 1 ? "1 minute" : "\(minutes) minutes") left."
    }

    // MARK: The rest

    static let copyTitle = "Answer while my devices sleep"
    static let copySubtitle = "Keeps a copy of your open tasks on your relay"
    static func copyFooter(rule: ClaudeAccessRule) -> String {
        let hidden = rule.mode == .allExceptHidden ? "@\(rule.hiddenLabel) tasks" : "Tasks without @\(rule.sharedLabel)"
        return "Off, Claude has to wait until HITList on one of your devices answers; changes it asks for wait too, and are made then. On, it can read the copy meanwhile. \(hidden) are never in it. Turning this off deletes the copy."
    }
    static let addAnother = "Connect another app"
    static let disconnect = "Disconnect Claude"
    static let disconnectSubtitle = "Signs every Claude app out of HITList"
    static let disconnectQuestion = "Disconnect Claude?"
    static let disconnectMessage = "Every Claude app loses HITList at once, on all your devices, and the copy on your relay is deleted. Your tasks stay as they are. To use it again, connect it again in Claude with a new code."

    static let organizeTitle = "Let Claude delete and organize"
    static let organizeSubtitle = "Delete tasks; make, change and delete Groups, labels, filters and Switchboards"
    static let organizeGroup = "What Claude Can Do"
    static let organizeFooter = "Claude can always read, add, change, complete and reopen the tasks it sees. This lets it do the rest. A task it deletes can be brought back for 30 days: ask Claude to restore it."

    /// What went wrong, for the page.
    static func words(_ problem: StreamInboxProblem) -> String {
        switch problem {
        case .unreachable, .timedOut, .relayTrouble: reason(problem) + " HITList keeps trying."
        default: reason(problem)
        }
    }

    /// The same where nothing tries it again but the person: a code, Disconnect.
    static func line(_ failure: ClaudeAccountConnector.Failure) -> Line {
        let title = switch failure.asked {
        case .code: "Couldn't get a code"
        case .disconnect: "Claude is still connected"
        }
        return Line(title: title, detail: reason(failure.problem) + " Try again.", trouble: true)
    }

    private static func reason(_ problem: StreamInboxProblem) -> String {
        switch problem {
        case .offline: "This device is offline."
        case .unreachable: "Couldn't reach your relay."
        case .timedOut: "Your relay didn't answer in time."
        case .keyRefused: "Your relay didn't accept this device's key. Connect again in Settings → Stream Ring."
        case .notARelay, .relayTooOld: "Your relay is from before this. Run its setup.sh again to update it."
        case .relayTrouble(let code): "Your relay had a problem (error \(code))."
        case .unreadable: "Your relay's answer couldn't be read. Run its setup.sh again to update it."
        case .keychain, .keyUnavailable: "This device's Keychain can't be read until it is unlocked."
        case .notALink: "This device isn't connected to a relay. Settings → Stream Ring connects it."
        case .storeUnavailable, .notSaved: "HITList couldn't open your tasks."
        case .openTwice: "HITList is open twice on this device, and the other one answers Claude."
        }
    }

    // MARK: To Claude

    static let noStore = "HITList couldn't open the user's tasks on this device, so nothing was read or changed."
    static let tooLong = "The answer is too long to send. Ask for fewer tasks at a time."
    static let doneTooLong = "HITList did this, but the answer that says so is too long to send. Don't ask for it again: look at the tasks to see how it went."
}
