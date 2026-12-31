import Foundation
import HITListCore
import Observation
import OSLog

/// The shared lists on this device (brief 51): one `SharedTasksState` kept in memory and, outside tests, in one
/// JSON file per task store (`SharedTasksPreference.fileURL`). Never SwiftData: a `ModelContext` save anywhere in
/// the process reaches `CloudSyncMonitor` and its watchdog, which belong to the task store alone.
///
/// Local edits check `SharedTasksPermissions`, stamp each changed field (`SharedClock`), save the file and tell the
/// sync layer what to send (`onChanges`). Server copies come back through the `apply…` calls, which merge them with
/// what is here (`SharedTasksMerge`) and ask for a save again when the merged copy holds something newer.
@MainActor
@Observable
final class SharedTasksStore {
    enum Persistence: Equatable {
        case memory
        case file(URL)
    }

    enum StoreError: Error, Equatable, LocalizedError {
        case notAllowed
        case noSuchList
        case noSuchTask
        case emptyTitle
        /// This account's identity in the shared container isn't known yet (never fetched; offline at first use).
        case notReady
        /// No iCloud account on this device (brief 199): nothing can be added until someone signs in.
        case noAccount
        /// This device hasn't fetched its shared lists once yet (brief 199), so it can't know whether one exists: a new
        /// one isn't made, or a second device would make a list nobody else sees.
        case notFetched

        var errorDescription: String? {
            switch self {
            case .notAllowed: "Only the list's owner can do that."
            case .noSuchList: "That list isn't here any more."
            case .noSuchTask: "That task isn't here any more."
            case .emptyTitle: "Give it a name first."
            case .notReady: "Shared Tasks is still connecting to iCloud. Try again in a moment."
            case .noAccount: "Sign in to iCloud to use Shared Tasks."
            case .notFetched: "Shared Tasks is still looking for your shared tasks in iCloud. Try again in a moment."
            }
        }
    }

    /// A record in a list's zone.
    struct RecordRef: Hashable, Sendable {
        var listID: UUID
        var scope: SharedListScope
        var ownerName: String
        var recordName: String
    }

    /// What the sync layer has to send after a local edit.
    enum Change: Hashable, Sendable {
        /// A new list of mine: its zone.
        case saveZone(UUID)
        /// My list deleted, for everyone.
        case deleteZone(UUID)
        case saveRecord(RecordRef)
        case deleteRecord(RecordRef)
        /// My list stops being shared: its CKShare is deleted.
        case stopSharing(UUID)
        /// I leave a list I joined: the CKShare is deleted from my shared database.
        case leave(UUID, ownerName: String)
        /// The owner takes someone off the list's CKShare.
        case removeParticipant(UUID, SharedMemberID)
    }

    nonisolated static let defaultColor = "#5E81F4"
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "sharing")

    private(set) var state: SharedTasksState
    /// Why the file couldn't be read at launch (it was moved aside and the lists come back from iCloud).
    private(set) var loadProblem: String?
    /// No iCloud account on this device, as `SharedTasksCenter` last learned it (brief 199): adding says "sign in", not
    /// "still connecting". Not kept on disk: every launch asks again.
    var accountMissing = false
    /// The version of each unsent change last handed to the engine (`valueToSend`), so a save confirmed for an older
    /// version doesn't clear a newer one.
    @ObservationIgnored private var sentVersions: [String: Int] = [:]
    @ObservationIgnored let persistence: Persistence
    @ObservationIgnored var clock: () -> Date
    /// Told about every local change, in order; the sync layer queues them for CloudKit.
    @ObservationIgnored var onChanges: (([Change]) -> Void)?
    /// Told whenever the state was saved, local changes and fetched ones alike: the badge and the morning summary
    /// count shared tasks (brief 64).
    @ObservationIgnored var onSave: (() -> Void)?
    @ObservationIgnored private var batchDepth = 0
    @ObservationIgnored private var batchedChanges: [Change] = []
    @ObservationIgnored private var batchDirty = false

    init(persistence: Persistence, clock: @escaping () -> Date = Date.init) {
        self.persistence = persistence
        self.clock = clock
        switch persistence {
        case .memory:
            state = SharedTasksState()
        case .file(let url):
            let loaded = Self.load(from: url)
            state = loaded.state
            loadProblem = loaded.problem
        }
    }

    var lists: [SharedList] { state.lists }
    var me: SharedMemberID? { state.me }
    /// The set of people a task was last added to here (brief 64).
    var lastUsedListID: UUID? { state.lastUsedListID }
    var profile: SharedProfile? { state.profile }

    func list(_ id: UUID) -> SharedList? { state.lists.first { $0.id == id } }

    /// Lists by name, mine and joined together.
    var sortedLists: [SharedList] {
        state.lists.sorted {
            let order = $0.title.localizedCaseInsensitiveCompare($1.title)
            return order != .orderedSame ? order == .orderedAscending : $0.id.uuidString < $1.id.uuidString
        }
    }

    // MARK: - Lists

    @discardableResult
    func createList(title: String, colorHex: String = SharedTasksStore.defaultColor) throws -> SharedList {
        guard !accountMissing else { throw StoreError.noAccount }
        guard let me = state.me else { throw StoreError.notReady }
        let title = Self.clean(title)
        guard !title.isEmpty else { throw StoreError.emptyTitle }
        let t = now()
        var list = SharedList(id: UUID(), scope: .owned, ownerName: SharedTasksSchema.currentUserOwnerName,
                              fields: SharedListFields(title: Stamped(title, at: t), colorHex: Stamped(colorHex, at: t), createdAt: t))
        list.members = [newMember(me, joinedAt: t)]
        state.lists.append(list)
        commit([.saveZone(list.id), .saveRecord(ref(list, SharedTasksSchema.listRecordName)),
                .saveRecord(ref(list, SharedTasksSchema.memberRecordName(for: me)))])
        return list
    }

    func renameList(_ id: UUID, to title: String) throws {
        let i = try index(of: id)
        try require(.renameList, state.lists[i])
        let title = Self.clean(title)
        guard !title.isEmpty else { throw StoreError.emptyTitle }
        guard title != state.lists[i].title else { return }
        state.lists[i].fields.title = Stamped(title, at: now())
        commit([.saveRecord(ref(state.lists[i], SharedTasksSchema.listRecordName))])
    }

    /// The owner deletes the list for everyone (its zone).
    func deleteList(_ id: UUID) throws {
        let i = try index(of: id)
        try require(.deleteList, state.lists[i])
        state.lists.remove(at: i)
        commit([.deleteZone(id)])
    }

    /// A participant leaves; the list goes from this device at once.
    func leave(_ id: UUID) throws {
        let i = try index(of: id)
        try require(.leave, state.lists[i])
        let list = state.lists.remove(at: i)
        commit([.leave(id, ownerName: list.ownerName)])
    }

    /// The owner stops sharing: everyone else loses the list, the owner keeps it, unshared. Their member records
    /// go too.
    func stopSharing(_ id: UUID) throws {
        let i = try index(of: id)
        try require(.stopSharing, state.lists[i])
        var changes: [Change] = [.stopSharing(id)]
        let me = state.me
        let others = state.lists[i].members.filter { $0.id != me }
        for member in others { changes.append(.deleteRecord(ref(state.lists[i], SharedTasksSchema.memberRecordName(for: member.id)))) }
        state.lists[i].members.removeAll { $0.id != me }
        state.lists[i].share = nil
        commit(changes)
    }

    /// The owner takes someone off the list.
    func removeMember(_ memberID: SharedMemberID, from listID: UUID) throws {
        let i = try index(of: listID)
        try require(.removeMember, state.lists[i])
        guard memberID != state.me else { throw StoreError.notAllowed }
        state.lists[i].members.removeAll { $0.id == memberID }
        if var share = state.lists[i].share {
            share.participants.removeAll { $0.userID == memberID }
            state.lists[i].share = share
        }
        commit([.removeParticipant(listID, memberID),
                .deleteRecord(ref(state.lists[i], SharedTasksSchema.memberRecordName(for: memberID)))])
    }

    // MARK: - Tasks

    @discardableResult
    func addTask(to listID: UUID, title: String, notes: String = "", priority: Int = 4, due: SharedDue? = nil) throws -> SharedTask {
        guard !accountMissing else { throw StoreError.noAccount }
        let i = try index(of: listID)
        try require(.addTask, state.lists[i])
        guard let me = state.me else { throw StoreError.notReady }
        let title = Self.clean(title)
        guard !title.isEmpty else { throw StoreError.emptyTitle }
        let t = now()
        let task = SharedTask(id: UUID(), title: Stamped(title, at: t), notes: Stamped(notes, at: t),
                              priority: Stamped(Self.clampPriority(priority), at: t), due: Stamped(due.map(Self.normalized), at: t),
                              completion: Stamped(nil, at: t), createdAt: t, createdBy: me, createdByName: myName)
        state.lists[i].tasks.append(task)
        state.lastUsedListID = listID
        commit([.saveRecord(ref(state.lists[i], SharedTasksSchema.taskRecordName(for: task.id)))])
        return task
    }

    func setTitle(_ title: String, task taskID: UUID, in listID: UUID) throws {
        let title = Self.clean(title)
        guard !title.isEmpty else { throw StoreError.emptyTitle }
        try editTask(taskID, in: listID, action: .editTask) { task, t in
            guard task.title.value != title else { return false }
            task.title = Stamped(title, at: t)
            return true
        }
    }

    func setNotes(_ notes: String, task taskID: UUID, in listID: UUID) throws {
        try editTask(taskID, in: listID, action: .editTask) { task, t in
            guard task.notes.value != notes else { return false }
            task.notes = Stamped(notes, at: t)
            return true
        }
    }

    func setPriority(_ priority: Int, task taskID: UUID, in listID: UUID) throws {
        let priority = Self.clampPriority(priority)
        try editTask(taskID, in: listID, action: .editTask) { task, t in
            guard task.priority.value != priority else { return false }
            task.priority = Stamped(priority, at: t)
            return true
        }
    }

    func setDue(_ due: SharedDue?, task taskID: UUID, in listID: UUID) throws {
        let due = due.map(Self.normalized)
        try editTask(taskID, in: listID, action: .editTask) { task, t in
            guard task.due.value != due else { return false }
            task.due = Stamped(due, at: t)
            return true
        }
    }

    /// Completes (who: me, when: now) or reopens a task. Who and when move with the state, never apart.
    func setCompleted(_ completed: Bool, task taskID: UUID, in listID: UUID) throws {
        guard let me = state.me else { throw accountMissing ? StoreError.noAccount : StoreError.notReady }
        let name = myName
        try editTask(taskID, in: listID, action: .completeTask) { task, t in
            guard task.isCompleted != completed else { return false }
            task.completion = Stamped(completed ? SharedCompletion(at: t, by: me, byName: name) : nil, at: t)
            return true
        }
    }

    func deleteTask(_ taskID: UUID, in listID: UUID) throws {
        let i = try index(of: listID)
        try require(.deleteTask, state.lists[i])
        guard let at = state.lists[i].tasks.firstIndex(where: { $0.id == taskID }) else { throw StoreError.noSuchTask }
        state.lists[i].tasks.remove(at: at)
        state.lists[i].deletedTaskIDs.insert(taskID)
        commit([.deleteRecord(ref(state.lists[i], SharedTasksSchema.taskRecordName(for: taskID)))])
    }

    // MARK: - Me

    /// This account's user record name in the shared container (`accountChanged`).
    func setMe(_ id: SharedMemberID) { accountChanged(to: id) }

    /// The account in the shared container is now `id`; nil when it signed out. Another account than before: what this
    /// device kept belonged to the previous one and goes from view. Brief 199: the previous account's lists that hold
    /// changes iCloud never confirmed (a task just moved from your own list, whose original is gone) are kept aside,
    /// never shown to anyone else, and come back with those changes if that account signs in here again
    /// (`resendUnsent` then sends them). Lists with nothing unsent go: iCloud has all of them.
    func accountChanged(to id: SharedMemberID?) {
        guard state.me != id else { return }
        if let previous = state.me {
            Self.log.notice("Shared Tasks: the iCloud account changed or signed out; the previous account's shared lists leave this device's view")
            var aside = (state.aside ?? []).filter { $0.me != previous }
            if let kept = keptAside(for: previous) {
                Self.log.notice("Shared Tasks: \(kept.unsent.count, privacy: .public) unsent changes kept aside for that account")
                aside.append(kept)
            }
            state = SharedTasksState()
            state.aside = aside.isEmpty ? nil : aside
            sentVersions = [:]
        }
        state.me = id
        if let id { restoreAside(for: id) }
        save()
    }

    /// The lists of this state that hold unsent changes, with those changes, for `previous`; nil when nothing is unsent.
    private func keptAside(for previous: SharedMemberID) -> SharedAside? {
        let tombstoned = Set(state.lists.filter { !$0.deletedTaskIDs.isEmpty }.map(\.id))
        let pending = unsent.filter { list($0.listID) != nil }
        let ids = Set(pending.map(\.listID)).union(tombstoned)
        guard !ids.isEmpty else { return nil }
        return SharedAside(me: previous, lists: state.lists.filter { ids.contains($0.id) }, unsent: pending,
                           lastUsedListID: state.lastUsedListID.flatMap { ids.contains($0) ? $0 : nil })
    }

    /// Puts back what was kept aside for `id`, beside anything already here (a list already here keeps its copy).
    private func restoreAside(for id: SharedMemberID) {
        guard let i = state.aside?.firstIndex(where: { $0.me == id }), let kept = state.aside?.remove(at: i) else { return }
        if state.aside?.isEmpty == true { state.aside = nil }
        let here = Set(state.lists.map(\.id))
        let back = kept.lists.filter { !here.contains($0.id) }
        state.lists += back
        let backIDs = Set(back.map(\.id))
        unsent += kept.unsent.filter { backIDs.contains($0.listID) }
        if state.lastUsedListID == nil { state.lastUsedListID = kept.lastUsedListID }
        Self.log.notice("Shared Tasks: \(back.count, privacy: .public) lists with unsent changes put back for this account")
    }

    /// The profile this person shows others. When it changed, their member record in every list is written again;
    /// an unchanged profile writes nothing.
    func setProfile(_ profile: SharedProfile) {
        let profile = SharedProfile(name: profile.name, nameChangedAt: SharedClock.stamp(profile.nameChangedAt),
                                    avatar: profile.avatar, avatarChangedAt: SharedClock.stamp(profile.avatarChangedAt))
        guard let me = state.me else {
            if state.profile != profile { state.profile = profile; save() }
            return
        }
        state.profile = profile
        var changes: [Change] = []
        for i in state.lists.indices {
            let current = state.lists[i].member(me)
            var updated = current ?? newMember(me, joinedAt: now())
            updated.name = SharedTasksMerge.pick(updated.name, Stamped(profile.name, at: profile.nameChangedAt))
            updated.avatar = SharedTasksMerge.pick(updated.avatar, Stamped(profile.avatar, at: profile.avatarChangedAt))
            guard current.map({ SharedTasksMerge.differs(updated, from: $0) }) ?? true else { continue }
            if let at = state.lists[i].members.firstIndex(where: { $0.id == me }) {
                state.lists[i].members[at] = updated
            } else {
                state.lists[i].members.append(updated)
            }
            changes.append(.saveRecord(ref(state.lists[i], SharedTasksSchema.memberRecordName(for: me))))
        }
        commit(changes)
    }

    /// The account signed out: nothing shows; unsent changes are kept aside for it (`accountChanged`).
    func forgetAll() { accountChanged(to: nil) }

    /// Makes `id` the set of people new shared tasks go to (brief 199: a list just joined).
    func useList(_ id: UUID) {
        guard list(id) != nil, state.lastUsedListID != id else { return }
        state.lastUsedListID = id
        save()
    }

    // MARK: - First fetch (brief 199)

    /// Whether both databases have been fetched once for this account on this device: until then it can't know which
    /// lists exist, so nothing makes a new one for a task and Sharing… offers no Invite.
    var hasFetchedOnce: Bool {
        guard state.me != nil else { return false }
        return Set(state.fetchedScopes ?? []).isSuperset(of: SharedListScope.allCases)
    }

    func markFetched(_ scope: SharedListScope) {
        guard state.me != nil, !(state.fetchedScopes ?? []).contains(scope) else { return }
        state.fetchedScopes = (state.fetchedScopes ?? []) + [scope]
        save()
    }

    // MARK: - Unsent changes (brief 199)

    /// Changes made here that iCloud hasn't confirmed, oldest first.
    var unsent: [SharedUnsentChange] {
        get { state.unsent ?? [] }
        set { state.unsent = newValue.isEmpty ? nil : newValue }
    }

    /// The changes to `listID` iCloud refused, for Sharing…'s line on that set of people.
    func refusedChanges(in listID: UUID) -> [SharedUnsentChange] {
        unsent.filter { $0.listID == listID && $0.problem != nil }
    }

    /// Why each task's last change isn't in iCloud, for tasks whose change iCloud refused (their rows say so).
    var taskProblems: [UUID: SharedSendProblem] {
        var problems: [UUID: SharedSendProblem] = [:]
        for change in unsent {
            guard let problem = change.problem, let id = SharedTasksSchema.taskID(fromRecordName: change.recordName) else { continue }
            problems[id] = problem
        }
        return problems
    }

    /// iCloud refused a change for a reason the engine doesn't retry by itself (`SharedTasksSync`): it stays unsent, and
    /// says why, until a later send of it succeeds. Apple: "If the record change failed, try to resolve the issue
    /// causing the error and save the record again if necessary."
    func noteSendFailed(listID: UUID, recordName: String, kind: SharedUnsentChange.Kind, problem: SharedSendProblem) {
        var all = unsent
        if let i = all.firstIndex(where: { $0.listID == listID && $0.recordName == recordName }) {
            all[i].problem = problem
        } else if list(listID) != nil {
            all.append(SharedUnsentChange(listID: listID, recordName: recordName, kind: kind, problem: problem))
        } else {
            return
        }
        unsent = all
        save()
    }

    /// Hands every change iCloud hasn't confirmed to the sync layer again: when the app starts or comes back, when
    /// Sharing… opens, on Try Again, and after an account comes back. Never right after a refusal, so a full iCloud is
    /// asked again at those moments only. The engine keeps one pending change per record, so a change it still has is
    /// not sent twice. A task deleted here and not confirmed gone is deleted again; a list of mine that never reached
    /// iCloud gets its zone first.
    func resendUnsent() {
        guard state.me != nil else { return }
        var changes: [Change] = []
        var zones = Set<UUID>()
        var deletes = Set<String>()
        var kept: [SharedUnsentChange] = []
        for change in unsent {
            guard let list = list(change.listID) else { continue }
            kept.append(change)
            if list.isOwned, list.systemFields == nil, zones.insert(list.id).inserted { changes.append(.saveZone(list.id)) }
            let ref = ref(list, change.recordName)
            switch change.kind {
            case .save: changes.append(.saveRecord(ref))
            case .delete:
                deletes.insert(Self.key(list.id, change.recordName))
                changes.append(.deleteRecord(ref))
            }
        }
        for list in state.lists {
            for taskID in list.deletedTaskIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                let name = SharedTasksSchema.taskRecordName(for: taskID)
                if deletes.insert(Self.key(list.id, name)).inserted { changes.append(.deleteRecord(ref(list, name))) }
            }
        }
        if kept.count != unsent.count { unsent = kept; save() }
        guard !changes.isEmpty else { return }
        Self.log.notice("Shared Tasks: \(changes.count, privacy: .public) unsent changes handed to the engines again")
        emit(changes)
    }

    /// What the engine sends for `ref`, noting which version of its unsent change went (`applySaved`).
    func valueToSend(for ref: RecordRef) -> RecordValue? {
        let value = value(for: ref)
        if let i = unsent.firstIndex(where: { $0.listID == ref.listID && $0.recordName == ref.recordName }) {
            if value != nil {
                sentVersions[Self.key(ref.listID, ref.recordName)] = unsent[i].version
            } else if unsent[i].kind == .save {
                // Nothing to send any more (the task or list went): nothing is unsent.
                unsent.remove(at: i)
                save()
            }
        }
        return value
    }

    nonisolated static func key(_ listID: UUID, _ recordName: String) -> String { "\(listID.uuidString)/\(recordName)" }

    /// Every local change is noted before it is sent: a save or delete per record (its version bumped), and a list
    /// deleted or left takes its unsent changes with it.
    private func track(_ changes: [Change]) {
        for change in changes {
            switch change {
            case .saveRecord(let ref): note(.save, ref)
            case .deleteRecord(let ref): note(.delete, ref)
            case .deleteZone(let listID), .leave(let listID, _): clearUnsent(listID: listID)
            case .saveZone, .stopSharing, .removeParticipant: break
            }
        }
    }

    private func note(_ kind: SharedUnsentChange.Kind, _ ref: RecordRef) {
        var all = unsent
        if let i = all.firstIndex(where: { $0.listID == ref.listID && $0.recordName == ref.recordName }) {
            all[i].kind = kind
            all[i].version += 1
        } else {
            all.append(SharedUnsentChange(listID: ref.listID, recordName: ref.recordName, kind: kind))
        }
        unsent = all
    }

    private func clearUnsent(listID: UUID, recordName: String? = nil, kind: SharedUnsentChange.Kind? = nil) {
        guard let all = state.unsent else { return }
        let left = all.filter { !($0.listID == listID && (recordName == nil || $0.recordName == recordName) && (kind == nil || $0.kind == kind)) }
        if left.count != all.count { unsent = left }
    }

    /// A save of `recordName` reached iCloud: its unsent change is settled, unless a newer version of it was made since
    /// that save left, which is sent again.
    private func settleSaved(listID: UUID, recordName: String) {
        let sent = sentVersions.removeValue(forKey: Self.key(listID, recordName))
        guard let change = unsent.first(where: { $0.listID == listID && $0.recordName == recordName }), change.kind == .save else { return }
        if sent == nil || sent == change.version {
            clearUnsent(listID: listID, recordName: recordName, kind: .save)
        } else if let list = list(listID) {
            emit([.saveRecord(ref(list, recordName))])
        }
    }

    // MARK: - CloudKit state

    func engineState(for scope: SharedListScope) -> Data? { state.engineStates[scope.rawValue] }

    func setEngineState(_ data: Data?, for scope: SharedListScope) {
        guard state.engineStates[scope.rawValue] != data else { return }
        state.engineStates[scope.rawValue] = data
        save()
    }

    // MARK: - Server copies

    /// Applies a run of server changes with one file write and one change notice at the end.
    func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        if batchDepth == 0 { flushBatch() }
    }

    /// A list known from its zone (fetched, or a share just accepted) before its record arrives. Returns whether it
    /// was new here.
    @discardableResult
    func ensureList(_ id: UUID, scope: SharedListScope, ownerName: String, title: String? = nil) -> Bool {
        guard list(id) == nil else { return false }
        let fields = SharedListFields(title: .unset(title ?? ""), colorHex: .unset(Self.defaultColor), createdAt: now())
        state.lists.append(SharedList(id: id, scope: scope, ownerName: ownerName, fields: fields))
        save()
        return true
    }

    /// The list record as the server has it. Returns whether the merged copy has to be saved again.
    @discardableResult
    func applyServerList(_ server: SharedListFields, systemFields: Data?, listID: UUID, scope: SharedListScope, ownerName: String) -> Bool {
        ensureList(listID, scope: scope, ownerName: ownerName)
        guard let i = state.lists.firstIndex(where: { $0.id == listID }) else { return false }
        let merged = SharedTasksMerge.list(local: state.lists[i].fields, server: server)
        state.lists[i].fields = merged
        state.lists[i].systemFields = systemFields
        let resave = SharedTasksMerge.differs(merged, from: server)
        if resave {
            queue(.saveRecord(ref(state.lists[i], SharedTasksSchema.listRecordName)))
        } else {
            // iCloud's copy holds everything this one does: nothing of it is unsent.
            clearUnsent(listID: listID, recordName: SharedTasksSchema.listRecordName, kind: .save)
            save()
        }
        return resave
    }

    /// A task as the server has it, fetched or returned by a failed save. A task deleted here and not yet confirmed
    /// gone stays deleted. Returns whether the merged copy has to be saved again.
    @discardableResult
    func applyServerTask(_ server: SharedTask, listID: UUID, scope: SharedListScope, ownerName: String) -> Bool {
        ensureList(listID, scope: scope, ownerName: ownerName)
        guard let i = state.lists.firstIndex(where: { $0.id == listID }),
              !state.lists[i].deletedTaskIDs.contains(server.id) else { return false }
        if let at = state.lists[i].tasks.firstIndex(where: { $0.id == server.id }) {
            var merged = SharedTasksMerge.task(local: state.lists[i].tasks[at], server: server)
            merged.systemFields = server.systemFields
            state.lists[i].tasks[at] = merged
            if SharedTasksMerge.differs(merged, from: server) {
                queue(.saveRecord(ref(state.lists[i], SharedTasksSchema.taskRecordName(for: server.id))))
                return true
            }
            clearUnsent(listID: listID, recordName: SharedTasksSchema.taskRecordName(for: server.id), kind: .save)
        } else {
            state.lists[i].tasks.append(server)
        }
        save()
        return false
    }

    /// A member record as the server has it. Returns whether the merged copy has to be saved again (only ever
    /// my own record: someone else's is theirs to write).
    @discardableResult
    func applyServerMember(_ server: SharedMember, listID: UUID, scope: SharedListScope, ownerName: String) -> Bool {
        ensureList(listID, scope: scope, ownerName: ownerName)
        guard let i = state.lists.firstIndex(where: { $0.id == listID }) else { return false }
        if let at = state.lists[i].members.firstIndex(where: { $0.id == server.id }) {
            var merged = server.id == state.me ? SharedTasksMerge.member(local: state.lists[i].members[at], server: server) : server
            merged.systemFields = server.systemFields
            state.lists[i].members[at] = merged
            if server.id == state.me, SharedTasksMerge.differs(merged, from: server) {
                queue(.saveRecord(ref(state.lists[i], SharedTasksSchema.memberRecordName(for: server.id))))
                return true
            }
            if server.id == state.me {
                clearUnsent(listID: listID, recordName: SharedTasksSchema.memberRecordName(for: server.id), kind: .save)
            }
        } else {
            state.lists[i].members.append(server)
        }
        save()
        return false
    }

    /// The list's CKShare as fetched or saved; nil when the owner stopped sharing.
    func applyShare(_ info: SharedShareInfo?, listID: UUID, scope: SharedListScope, ownerName: String) {
        ensureList(listID, scope: scope, ownerName: ownerName)
        guard let i = state.lists.firstIndex(where: { $0.id == listID }), state.lists[i].share != info else { return }
        state.lists[i].share = info
        save()
    }

    /// A record deleted on the server (fetched): a task or member goes; a deleted share means my list is no longer
    /// shared. A task I was editing goes too: a delete wins.
    func applyDeletedRecord(named recordName: String, listID: UUID) {
        guard let i = state.lists.firstIndex(where: { $0.id == listID }) else { return }
        clearUnsent(listID: listID, recordName: recordName)
        if let taskID = SharedTasksSchema.taskID(fromRecordName: recordName) {
            state.lists[i].tasks.removeAll { $0.id == taskID }
            state.lists[i].deletedTaskIDs.remove(taskID)
        } else if let memberID = SharedTasksSchema.memberID(fromRecordName: recordName) {
            state.lists[i].members.removeAll { $0.id == memberID }
        } else if recordName == SharedTasksSchema.zoneWideShareRecordName {
            state.lists[i].share = nil
        }
        save()
    }

    /// The list's zone is gone from this account's database: deleted by its owner, or I was removed or left.
    /// Brief 199: whatever was unsent in it goes too, since a deletion wins (a list deleted on another device doesn't
    /// come back from this one).
    func applyDeletedZone(_ listID: UUID) {
        clearUnsent(listID: listID)
        guard state.lists.contains(where: { $0.id == listID }) else { return }
        state.lists.removeAll { $0.id == listID }
        if state.lastUsedListID == listID { state.lastUsedListID = nil }
        save()
    }

    /// A record saved: keep the server's system fields for the next save; its unsent change is settled.
    func applySaved(recordName: String, listID: UUID, systemFields: Data) {
        settleSaved(listID: listID, recordName: recordName)
        guard let i = state.lists.firstIndex(where: { $0.id == listID }) else { return }
        if recordName == SharedTasksSchema.listRecordName {
            state.lists[i].systemFields = systemFields
        } else if let taskID = SharedTasksSchema.taskID(fromRecordName: recordName),
                  let at = state.lists[i].tasks.firstIndex(where: { $0.id == taskID }) {
            state.lists[i].tasks[at].systemFields = systemFields
        } else if let memberID = SharedTasksSchema.memberID(fromRecordName: recordName),
                  let at = state.lists[i].members.firstIndex(where: { $0.id == memberID }) {
            state.lists[i].members[at].systemFields = systemFields
        }
        save()
    }

    /// A deletion reached iCloud (or the record was gone already): its unsent change and a task's tombstone end.
    func applyDeletionConfirmed(recordName: String, listID: UUID) {
        let before = state.unsent
        clearUnsent(listID: listID, recordName: recordName, kind: .delete)
        if let taskID = SharedTasksSchema.taskID(fromRecordName: recordName),
           let i = state.lists.firstIndex(where: { $0.id == listID }), state.lists[i].deletedTaskIDs.contains(taskID) {
            state.lists[i].deletedTaskIDs.remove(taskID)
        } else if before == state.unsent {
            return
        }
        save()
    }

    /// A save failed because the record no longer exists on the server. A task was deleted by someone else, so it
    /// goes here too (a delete wins). The list record or my member record is written again from scratch.
    func applyMissingOnServer(recordName: String, listID: UUID) {
        guard let i = state.lists.firstIndex(where: { $0.id == listID }) else { return }
        if let taskID = SharedTasksSchema.taskID(fromRecordName: recordName) {
            state.lists[i].tasks.removeAll { $0.id == taskID }
            clearUnsent(listID: listID, recordName: recordName)
            save()
        } else if recordName == SharedTasksSchema.listRecordName, state.lists[i].isOwned {
            state.lists[i].systemFields = nil
            queue(.saveRecord(ref(state.lists[i], recordName)))
        } else if let memberID = SharedTasksSchema.memberID(fromRecordName: recordName), memberID == state.me,
                  let at = state.lists[i].members.firstIndex(where: { $0.id == memberID }) {
            state.lists[i].members[at].systemFields = nil
            queue(.saveRecord(ref(state.lists[i], recordName)))
        } else {
            save()
        }
    }

    /// What a pending save sends: the current local copy behind `ref`, or nil when it is gone.
    enum RecordValue: Equatable {
        case list(SharedList)
        case task(SharedTask, in: SharedList)
        case member(SharedMember, in: SharedList)
    }

    func value(for ref: RecordRef) -> RecordValue? {
        guard let list = list(ref.listID) else { return nil }
        if ref.recordName == SharedTasksSchema.listRecordName { return list.isOwned ? .list(list) : nil }
        if let taskID = SharedTasksSchema.taskID(fromRecordName: ref.recordName) {
            return list.task(taskID).map { .task($0, in: list) }
        }
        if let memberID = SharedTasksSchema.memberID(fromRecordName: ref.recordName) {
            // Only my own member record is ever sent from here.
            return memberID == state.me ? list.member(memberID).map { .member($0, in: list) } : nil
        }
        return nil
    }

    func ref(_ list: SharedList, _ recordName: String) -> RecordRef {
        RecordRef(listID: list.id, scope: list.scope, ownerName: list.ownerName, recordName: recordName)
    }

    // MARK: - Helpers

    private var myName: String { state.profile?.name ?? "" }

    private func now() -> Date { SharedClock.stamp(clock()) }

    private func newMember(_ id: SharedMemberID, joinedAt: Date) -> SharedMember {
        let profile = state.profile
        return SharedMember(id: id, name: profile.map { Stamped($0.name, at: $0.nameChangedAt) } ?? .unset(""),
                            avatar: profile.map { Stamped($0.avatar, at: $0.avatarChangedAt) } ?? .unset(nil), joinedAt: joinedAt)
    }

    private func index(of listID: UUID) throws -> Int {
        guard let i = state.lists.firstIndex(where: { $0.id == listID }) else { throw StoreError.noSuchList }
        return i
    }

    private func require(_ action: SharedTasksPermissions.Action, _ list: SharedList) throws {
        guard SharedTasksPermissions.allows(action, in: list) else { throw StoreError.notAllowed }
    }

    private func editTask(_ taskID: UUID, in listID: UUID, action: SharedTasksPermissions.Action,
                          _ change: (inout SharedTask, Date) -> Bool) throws {
        let i = try index(of: listID)
        try require(action, state.lists[i])
        guard let at = state.lists[i].tasks.firstIndex(where: { $0.id == taskID }) else { throw StoreError.noSuchTask }
        guard change(&state.lists[i].tasks[at], now()) else { return }
        commit([.saveRecord(ref(state.lists[i], SharedTasksSchema.taskRecordName(for: taskID)))])
    }

    nonisolated static func clean(_ title: String) -> String {
        String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
    }

    nonisolated static func clampPriority(_ p: Int) -> Int { min(4, max(1, p)) }

    /// A due date as the store keeps it: a moment to the millisecond, as CloudKit keeps it; a day as its anchor
    /// (brief 82, `DayAnchor`: 10:00 UTC on it), so a friend in Tokyo and you in Chicago see the same day. Every way a
    /// day comes in goes through here: an edit, a fetched record (`SharedTasksRecords.task(from:)`) and the saved file
    /// (`load`), so a merge never takes the two forms of one day for a change and writes to someone else's record.
    /// Brief 92: only a midnight in this device's own zone is anchored (`DayAnchor.verdict`); a friend's day from another
    /// zone keeps the form it came in, and shows here as it did before 0.9.3, until their device (in their zone) anchors it.
    nonisolated static func normalized(_ due: SharedDue) -> SharedDue { normalized(due, calendar: .current) }

    nonisolated static func normalized(_ due: SharedDue, calendar: Calendar) -> SharedDue {
        guard !due.hasTime, let anchor = DayAnchor.rewrite(due.date, calendar: calendar) else {
            return SharedDue(date: SharedClock.stamp(due.date), hasTime: due.hasTime)
        }
        return SharedDue(date: anchor, hasTime: false)
    }

    /// `state` with every task's day anchored (`normalized`), its stamps unchanged: the file a build before 0.9.3 saved.
    nonisolated static func anchoringDays(_ state: SharedTasksState, calendar: Calendar = .current) -> SharedTasksState {
        var state = state
        for i in state.lists.indices {
            for t in state.lists[i].tasks.indices {
                guard let due = state.lists[i].tasks[t].due.value else { continue }
                state.lists[i].tasks[t].due.value = normalized(due, calendar: calendar)
            }
        }
        return state
    }

    private func queue(_ change: Change) { commit([change]) }

    /// A local change: noted as unsent (brief 199), saved to the file, handed to the sync layer.
    private func commit(_ changes: [Change]) {
        track(changes)
        if batchDepth > 0 {
            batchedChanges += changes
            batchDirty = true
            return
        }
        save()
        if !changes.isEmpty { onChanges?(changes) }
    }

    /// Changes already noted (sent again), handed to the sync layer without counting as new versions.
    private func emit(_ changes: [Change]) {
        if batchDepth > 0 {
            batchedChanges += changes
            return
        }
        if !changes.isEmpty { onChanges?(changes) }
    }

    private func flushBatch() {
        let changes = batchedChanges
        batchedChanges = []
        if batchDirty { batchDirty = false; save() }
        if !changes.isEmpty { onChanges?(changes) }
    }

    // MARK: - File

    private func save() {
        if batchDepth > 0 { batchDirty = true; return }
        onSave?()
        guard case .file(let url) = persistence else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: url, options: [.atomic])
        } catch {
            Self.log.error("Shared Tasks: couldn't save \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The saved state, or an empty one: a file that can't be read is moved aside (kept for a look) and the lists
    /// come back from iCloud, since the engines start again from no state.
    static func load(from url: URL) -> (state: SharedTasksState, problem: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (SharedTasksState(), nil) }
        do {
            return (anchoringDays(try JSONDecoder().decode(SharedTasksState.self, from: Data(contentsOf: url))), nil)
        } catch {
            let base = url.deletingPathExtension().lastPathComponent
            let aside = url.deletingLastPathComponent().appending(path: "\(base)-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            log.error("Shared Tasks: \(url.lastPathComponent, privacy: .public) couldn't be read (\(error.localizedDescription, privacy: .public)); moved aside, starting empty")
            return (SharedTasksState(), "The shared lists on this device couldn't be read, so they're being downloaded again.")
        }
    }
}
