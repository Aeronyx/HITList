import Foundation

// The Shared Tasks model (brief 51): plain Codable values, kept by `SharedTasksStore` in a JSON file of its own
// and mapped to CloudKit records by `SharedTasksRecords`. Nothing here touches SwiftData or the task store.

/// Who someone is in Shared Tasks: their user record name in the shared container (`CKContainer.userRecordID`).
/// It is the Apple account, as this app's container sees it; there is no login.
typealias SharedMemberID = String

/// A value and when it was last set on some device: the unit of last-writer-wins (`SharedTasksMerge`).
/// Times are whole milliseconds (`SharedClock.stamp`), which is what CloudKit keeps of a date, so a value read
/// back from the server compares equal to the one that was sent.
struct Stamped<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value
    var changedAt: Date

    init(_ value: Value, at changedAt: Date) {
        self.value = value
        self.changedAt = changedAt
    }

    /// A value nobody has set yet (a list known only by its zone): any real value wins over it.
    static func unset(_ value: Value) -> Stamped { Stamped(value, at: SharedClock.unset) }
}

/// Times for Shared Tasks: whole milliseconds since 1970, the precision CloudKit stores a date with.
enum SharedClock {
    /// The time of a value nobody has set: 1970, which CloudKit stores as it stores any date.
    static let unset = Date(timeIntervalSince1970: 0)

    static func stamp(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    /// Milliseconds, for comparing two stamps without floating-point noise.
    static func millis(_ date: Date) -> Int64 {
        let ms = (date.timeIntervalSince1970 * 1000).rounded()
        guard ms.isFinite else { return ms < 0 ? .min : .max }
        return Int64(max(min(ms, Double(Int64.max / 2)), Double(Int64.min / 2)))
    }
}

/// A due date: the day, or the day and time.
struct SharedDue: Codable, Equatable, Hashable, Sendable {
    var date: Date
    var hasTime: Bool
}

/// A completed task's who and when. They always move together (`SharedTasksMerge.completion`).
struct SharedCompletion: Codable, Equatable, Sendable {
    var at: Date
    /// The member who completed it.
    var by: SharedMemberID
    /// Their name at the time, for a member whose record is gone or not fetched yet.
    var byName: String
}

struct SharedTask: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: Stamped<String>
    var notes: Stamped<String>
    /// 1 = most urgent ... 4 = none, as `TaskItem.priority`.
    var priority: Stamped<Int>
    var due: Stamped<SharedDue?>
    /// Nil while open.
    var completion: Stamped<SharedCompletion?>
    var createdAt: Date
    var createdBy: SharedMemberID?
    var createdByName: String?
    /// The CKRecord's system fields (change tag) as last saved or fetched; nil before the first save.
    var systemFields: Data?

    var isCompleted: Bool { completion.value != nil }
}

/// A person's HITList profile, copied by them into each list they are in (record type `SharedMember`).
struct SharedMember: Codable, Equatable, Identifiable, Sendable {
    var id: SharedMemberID
    var name: Stamped<String>
    /// A small JPEG (`SharedTasksRecords.avatarPixels` on its long side).
    var avatar: Stamped<Data?>
    var joinedAt: Date
    var systemFields: Data?
}

/// One person on a list's CKShare, as last fetched (`SharedTasksRecords.shareInfo`).
struct SharedParticipant: Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable { case owner, participant }
    enum Status: String, Codable, Sendable { case pending, accepted, removed, unknown }

    /// Their user record name; nil for an invitation nobody has accepted yet.
    var userID: SharedMemberID?
    /// The name iCloud gives for them, when it gives one.
    var name: String?
    /// The email address or phone number an invitation went to (only the owner sees these).
    var contact: String?
    var role: Role
    var status: Status
    var canWrite: Bool
    var isCurrentUser: Bool
}

/// A list's CKShare, as last fetched or saved.
struct SharedShareInfo: Codable, Equatable, Sendable {
    var participants: [SharedParticipant]
    var url: URL?
    /// The CKShare itself (keyed archive), for the share sheet and for removing someone.
    var archive: Data?

    var currentUser: SharedParticipant? { participants.first(where: \.isCurrentUser) }
    /// People other than the owner who accepted.
    var acceptedGuests: [SharedParticipant] { participants.filter { $0.role != .owner && $0.status == .accepted } }
    var pendingGuests: [SharedParticipant] { participants.filter { $0.role != .owner && $0.status == .pending } }
}

/// Where a list lives for this account: lists I made sit in my private database, lists I joined in my shared one.
enum SharedListScope: String, Codable, Sendable, CaseIterable {
    case owned, joined
}

/// The list record's own fields (record type `SharedList`).
struct SharedListFields: Codable, Equatable, Sendable {
    var title: Stamped<String>
    var colorHex: Stamped<String>
    var createdAt: Date
}

struct SharedList: Codable, Equatable, Identifiable, Sendable {
    /// Also the zone's name (`SharedTasksSchema.zoneName(for:)`).
    var id: UUID
    var scope: SharedListScope
    /// The zone's owner as this device names it: `CKCurrentUserDefaultName` for my lists, the owner's user record
    /// name for lists I joined.
    var ownerName: String
    var fields: SharedListFields
    var systemFields: Data?
    var tasks: [SharedTask] = []
    var members: [SharedMember] = []
    /// Nil until the list is shared (mine) or its share is fetched (joined).
    var share: SharedShareInfo?
    /// Tasks deleted here whose deletion CloudKit hasn't confirmed: a fetched edit of one is ignored, so a delete
    /// wins over an edit made at the same time.
    var deletedTaskIDs: Set<UUID> = []

    var title: String { fields.title.value }
    var colorHex: String { fields.colorHex.value }
    var isOwned: Bool { scope == .owned }
    var isShared: Bool { share != nil || scope == .joined }

    func task(_ id: UUID) -> SharedTask? { tasks.first { $0.id == id } }
    func member(_ id: SharedMemberID?) -> SharedMember? { id.flatMap { id in members.first { $0.id == id } } }
}

/// What this person shows others: their HITList profile name and picture, with the times they last changed
/// (`Profile.nameUpdatedAt` / `avatarUpdatedAt`).
struct SharedProfile: Codable, Equatable, Sendable {
    var name: String
    var nameChangedAt: Date
    var avatar: Data?
    var avatarChangedAt: Date
}

/// Why iCloud refused a change, when it refused for a reason the sync engine doesn't retry by itself (brief 199).
/// Kept with the change until a later send of it succeeds, so the line saying so stays where the person looks.
enum SharedSendProblem: Codable, Equatable, Hashable, Sendable {
    /// `CKError.quotaExceeded`: the owner's iCloud storage is full (a participant's changes count against the owner's).
    case storageFull
    /// `CKError.permissionFailure`: removed from the list, or allowed to look only.
    case notAllowed
    /// Anything else the engine won't send again by itself (a schema missing in Production, a refused request):
    /// CloudKit's code, for the log.
    case refused(code: Int)
}

/// A change made here that iCloud hasn't confirmed yet (brief 199): a ledger beside the engines' own pending lists,
/// which an engine empties when the account changes and from which it drops a change that failed for a reason it
/// doesn't retry (Apple: "The engine removes changes from the list as it sends them, but retains any that fail due
/// to a recoverable error"). The store sends these again when retrying can succeed (`SharedTasksStore.resendUnsent`).
struct SharedUnsentChange: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case save, delete }
    var listID: UUID
    var recordName: String
    var kind: Kind
    /// Bumped by every local change to the record, so a save confirmed for an older version doesn't clear a newer one.
    var version: Int = 0
    /// Why iCloud refused it last; nil while it only waits its turn.
    var problem: SharedSendProblem?
}

/// The lists of an account that signed out or was replaced on this device while they held changes iCloud hadn't
/// confirmed (brief 199): kept aside, never shown to another account, and put back if that account signs in again.
struct SharedAside: Codable, Equatable, Sendable {
    var me: SharedMemberID
    var lists: [SharedList]
    var unsent: [SharedUnsentChange]
    var lastUsedListID: UUID?
}

/// Everything `SharedTasksStore` keeps on disk.
struct SharedTasksState: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = SharedTasksState.currentVersion
    /// This account's user record name in the shared container, once known.
    var me: SharedMemberID?
    var lists: [SharedList] = []
    /// `CKSyncEngine.State.Serialization` per database, JSON-encoded, opaque here.
    var engineStates: [String: Data] = [:]
    /// The profile last copied into my member records.
    var profile: SharedProfile?
    /// The set of people this device last added a task to (brief 64): where a task added to Shared Tasks goes when
    /// there are several. Optional, so a file written before it reads as none.
    var lastUsedListID: UUID?
    /// Changes made here that iCloud hasn't confirmed (brief 199). Optional, as every field added since: a file written
    /// before it reads as none.
    var unsent: [SharedUnsentChange]?
    /// The databases fetched at least once for this account on this device (brief 199): until both have been, this
    /// device can't know which lists exist, so it makes none for a new task and offers no Invite.
    var fetchedScopes: [SharedListScope]?
    /// Earlier accounts' lists that held unsent changes (brief 199), by account.
    var aside: [SharedAside]?
}
