import Foundation

// What can stand in the way of a sync, and what is known round it while it runs (round 45, brief 240;
// `dev/SYNC-ENGINE.md`, sections 6 and 6a). Told by the road to iCloud, read by everything above it: whether a try is
// followed by another (`PatientTransport`), when the next sync is asked for (`SyncPump`), what the bolt shows, and what
// the sync log keeps for the next time.

/// What a sync does: it hears what other devices sent, then sends what waits here.
public enum SyncWork: String, Hashable, Sendable, CaseIterable {
    case fetch, send
}

/// Why a fetch or a send stopped early.
public struct SyncTrouble: Error, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        /// iCloud was not reached, or did not answer: the connection, whatever is wrong with it. Nothing is wrong with what
        /// waits, and there is nothing for a person to do.
        case network
        /// iCloud answered that it is busy.
        case busy
        /// iCloud limits what this device asks: nothing is asked before `retryAfter` has passed, whoever wants it.
        case limited
        /// The iCloud account can't be used right now.
        case account
        /// Ended on this device (a reset, a try given up), not by iCloud.
        case ended
        /// Anything else.
        case other
    }

    public var kind: Kind
    /// For a person: plain, no code and no domain.
    public var words: String
    /// For the sync log: the code's name and what lies under it ("networkFailure ← NSURLErrorDomain -1001"). Names no item,
    /// no address and no person.
    public var detail: String
    /// How long iCloud asked to be left alone, in seconds.
    public var retryAfter: TimeInterval?

    public init(_ kind: Kind, _ words: String, detail: String = "", retryAfter: TimeInterval? = nil) {
        self.kind = kind
        self.words = words
        self.detail = detail
        self.retryAfter = retryAfter
    }

    /// iCloud itself named a time to wait: a sign that the network lives, or a person's Try Now, does not shorten it.
    public var isBinding: Bool { retryAfter != nil && (kind == .limited || kind == .busy) }

    public static let unreachableWords = "Can't reach iCloud"

    /// No answer at all for `seconds`: a try given up.
    static func silence(for seconds: TimeInterval) -> SyncTrouble {
        SyncTrouble(.network, unreachableWords, detail: "no answer in \(Int(seconds.rounded())) s, given up")
    }
}

extension SyncTrouble: CustomStringConvertible, LocalizedError {
    public var description: String { detail.isEmpty ? words : "\(words) (\(detail))" }
    public var errorDescription: String? { words }
}

/// Tests, and roads that have no more to say than a sentence.
extension SyncTrouble: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self.init(.other, value) }
}

/// An error of a road to iCloud that knows what kind of trouble it is. One that does not say (`trouble` nil: the transport
/// was never started, the process is going) is no trouble with iCloud, and is not tried again.
public protocol SyncTroubled: Error {
    var trouble: SyncTrouble? { get }
}

extension SyncTrouble: SyncTroubled {
    public var trouble: SyncTrouble? { self }
}

/// What stands round a sync, as the app sees it.
public struct SyncSurroundings: Equatable, Sendable {
    /// The system has a path to the network. It may still carry nothing (a tunnel that is up and dead).
    public var isReachable: Bool
    /// What the path runs over ("wifi", "wifi+other"), for the sync log.
    public var path: String
    /// Somebody can see the app.
    public var isInFront: Bool

    public init(isReachable: Bool = true, path: String = "", isInFront: Bool = true) {
        self.isReachable = isReachable
        self.path = path
        self.isInFront = isInFront
    }
}

/// Something that says the network may live again: a reason to ask iCloud afresh now, and to give up a request that hangs.
public enum SyncSign: String, Hashable, Sendable, CaseIterable {
    /// A push arrived.
    case push
    /// Another request of the app's was answered.
    case answer
    /// The path to the network is another one (Wi-Fi to cellular, a VPN on or off).
    case path
    /// The device was unlocked.
    case unlocked
    /// The app is in front again, or the Mac is awake again.
    case front
    /// A person asked (Try Now, Sync now).
    case person

    /// What went before says nothing about now: another network, another time, or a person who asks. How long iCloud has been
    /// silent is counted afresh.
    var isNewStart: Bool { self == .front || self == .person || self == .path }

    /// Somebody is there now: what hung until now is worth nothing, however often one was given up. (The others may come every
    /// few seconds, a push, the relay's answers, a path that comes and goes, and would keep a slow line from ever answering.)
    var isPlain: Bool { self == .front || self == .person }
}

/// One try of a fetch or a send, for the sync log: what became of it and what stood round it.
public struct SyncTry: Equatable, Sendable {
    public enum Ending: Equatable, Sendable {
        /// iCloud answered to the end. Told only after a try that had not.
        case done
        /// It failed by itself.
        case failed
        /// Nothing was heard for as long as patience allows: given up.
        case silent
        /// The process stood still in the middle of it (the app was suspended, the device slept): worth nothing.
        case stoodStill
        /// Given up for a sign that the network lives again.
        case dropped(SyncSign)
    }

    public var work: SyncWork
    public var ending: Ending
    public var trouble: SyncTrouble?
    /// Which try it was, and how many this sync may make.
    public var number: Int
    public var of: Int
    /// How long it took, in seconds.
    public var took: TimeInterval
    /// iCloud had answered something before it ended.
    public var wasAnswered: Bool
    /// What stood round it as it began, and as it ended.
    public var before: SyncSurroundings
    public var after: SyncSurroundings
    /// Another try of the same sync follows, this many seconds later; nil: none does, and the brain hears of the trouble.
    public var next: TimeInterval?
    /// How long HITList has waited, in all its tries since iCloud last answered anything, for an answer that did not come; 0
    /// when it has answered. Time in which the app was suspended is no waiting.
    public var unanswered: TimeInterval

    public init(work: SyncWork, ending: Ending, trouble: SyncTrouble?, number: Int, of: Int, took: TimeInterval, wasAnswered: Bool,
                before: SyncSurroundings, after: SyncSurroundings, next: TimeInterval?, unanswered: TimeInterval) {
        self.work = work
        self.ending = ending
        self.trouble = trouble
        self.number = number
        self.of = of
        self.took = took
        self.wasAnswered = wasAnswered
        self.before = before
        self.after = after
        self.next = next
        self.unanswered = unanswered
    }
}
