import Foundation
import HITListCore

/// What the sync log keeps of a try of a fetch or a send that failed (round 45, brief 240), so that it tells the cause the
/// next time: what CloudKit called it and what lay under it, how long iCloud asked to wait, how long the request took,
/// which try it was, over what kind of path, and whether the app was in front. (On 2026-12-30 the log said "networkFailure
/// (4)" fifteen times and none of this; the sixty seconds had to be read from the times between the lines.)
///
/// Kinds, numbers and CloudKit's own names only: no item, no address, no person.
enum SyncTryWords {
    /// "Fetch failed, try 1 of 3, again in 3 s: networkFailure ← NSURLErrorDomain -1005".
    static func line(_ one: SyncTry) -> String {
        let work = one.work == .fetch ? "Fetch" : "Send"
        let took = SyncLogFormat.duration(one.took)
        let head = switch one.ending {
        case .done: "\(work) went through"
        case .failed: "\(work) failed after \(took)"
        case .silent: "\(work) given up, \(one.wasAnswered ? "nothing more" : "no answer") in \(took)"
        case .stoodStill: "\(work) from before the app stood still given up"
        case .dropped(let sign): "\(work) given up after \(took): \(words(sign))"
        }
        guard one.ending != .done else { return "\(head) on try \(one.number), in \(took)" }
        let next = one.next.map { $0 > 0 ? ", again in \(SyncLogFormat.duration($0))" : ", again now" } ?? ""
        let cause = one.ending == .failed ? (one.trouble.map { ": \($0.detail.isEmpty ? $0.words : $0.detail)" } ?? "") : ""
        return "\(head), try \(one.number) of \(one.of)\(next)\(cause)"
    }

    /// A try that another follows at once is worth a line and no alarm.
    static func level(_ one: SyncTry) -> SyncLogEntry.Level {
        one.ending == .done ? .info : one.next == nil ? .error : .notice
    }

    static func fields(_ one: SyncTry, hasTunnel: Bool) -> [String: String] {
        var fields = ["try": "\(one.number) of \(one.of)", "took": SyncLogFormat.duration(one.took),
                      "path": path(one, hasTunnel: hasTunnel), "app": app(one)]
        guard one.ending != .done else { return fields }
        if let trouble = one.trouble, one.ending == .failed {
            fields["kind"] = trouble.kind.rawValue
            if !trouble.detail.isEmpty { fields["error"] = trouble.detail }
            if let after = trouble.retryAfter { fields["retryAfter"] = SyncLogFormat.duration(after) }
        }
        fields["answered"] = one.wasAnswered ? "in part" : "nothing"
        if one.unanswered > 0 { fields["unanswered"] = SyncLogFormat.duration(one.unanswered) }
        return fields
    }

    private static func path(_ one: SyncTry, hasTunnel: Bool) -> String {
        let now = one.after.isReachable ? one.after.path : "none"
        let was = one.before.isReachable ? one.before.path : "none"
        return (was == now ? now : "\(was) → \(now)") + (hasTunnel ? " (tunnel)" : "")
    }

    private static func app(_ one: SyncTry) -> String {
        switch (one.before.isInFront, one.after.isInFront) {
        case (true, true): "in front"
        case (false, false): "behind"
        case (true, false): "left meanwhile"
        case (false, true): "came forward meanwhile"
        }
    }

    static func words(_ sign: SyncSign) -> String {
        switch sign {
        case .push: "a push came"
        case .answer: "another request was answered"
        case .path: "the network path changed"
        case .unlocked: "the device was unlocked"
        case .front: "the app is in front again"
        case .person: "asked again by hand"
        }
    }
}
