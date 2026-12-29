import Foundation
import CloudKit
import SwiftData
import Observation
import OSLog
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Shared Tasks for the whole app (brief 51): the switch, the store and the sync, made only once the switch is on.
///
/// Off (the default), `shared` is a few properties and nothing else: no CKContainer, no engine, no file. On, it opens
/// the store (`SharedTasksPreference.fileURL`), starts the two engines (`SharedTasksSync`), learns who this account
/// is in the shared container, and copies the HITList profile into the member records (`refreshProfile`, again
/// whenever the app becomes active). The screens call the actions here; share acceptance arrives from the scene
/// delegate (iOS) and the app delegate (Mac) through `userAccepted`; pushes for the shared container through
/// `handlePush`.
@MainActor
@Observable
final class SharedTasksCenter {
    static let shared = SharedTasksCenter()

    enum Phase: Equatable {
        case off
        case connecting
        case ready
        case noAccount
    }

    /// An invitation opened while the preview was off (or before it was ready), waiting for the person to join.
    struct Invitation: Identifiable {
        let id = UUID()
        /// Nil only for the Debug sample's picture (`SharedTasksDebug`), which can't be joined.
        let metadata: CKShare.Metadata?
        let title: String
        let ownerName: String?
        /// The person opening it is already in the list, or owns it (`asksBeforeJoining`).
        let isAlreadyIn: Bool

        init(metadata: CKShare.Metadata) {
            self.metadata = metadata
            title = (metadata.share[CKShare.SystemFieldKey.title] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "a shared list"
            ownerName = metadata.ownerIdentity.nameComponents.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
                .flatMap { $0.isEmpty ? nil : $0 }
            isAlreadyIn = !SharedTasksCenter.asksBeforeJoining(status: metadata.participantStatus, role: metadata.participantRole)
        }

        #if DEBUG
        init(sampleTitle: String, ownerName: String?, isAlreadyIn: Bool = false) {
            metadata = nil
            title = sampleTitle
            self.ownerName = ownerName
            self.isAlreadyIn = isAlreadyIn
        }
        #endif
    }

    /// Whether opening an invitation asks first ("Sam invited you to …", Join / Not now): for anyone not in the list
    /// yet. Someone who already accepted (opening the link again from Messages is a common way back) and the owner go
    /// straight to the list, as before 0.9.22, so the owner never reads their own name as the inviter (review round 1).
    nonisolated static func asksBeforeJoining(status: CKShare.ParticipantAcceptanceStatus, role: CKShare.ParticipantRole) -> Bool {
        !(role == .owner || status == .accepted)
    }

    /// What Sharing… appearing, Try Again and coming back to the app do.
    enum RefreshStep: Equatable { case connect, fetch, nothing }

    /// `running`: the store and its engines are up (not the Debug sample, not off). Not ready yet (opened offline the
    /// first time, or signed out since): connect again, so "Looking for your shared tasks…" doesn't stay until the app
    /// is relaunched (review round 1); ready: fetch. No timer: these three moments only.
    nonisolated static func refreshStep(phase: Phase, running: Bool) -> RefreshStep {
        guard running else { return .nothing }
        return phase == .ready ? .fetch : .connect
    }

    /// How many joins have started (tests read it: an invitation that asks starts none before Join).
    @ObservationIgnored private(set) var joinsStarted = 0
    /// An invitation for a list this person is already in is being opened without asking (`receive`).
    @ObservationIgnored private var joiningAtOnce = false

    private(set) var isOn: Bool
    private(set) var phase: Phase = .off
    private(set) var store: SharedTasksStore?
    private(set) var isSyncing = false
    /// A line for Sharing…: the last failure, or why the shared lists' file was reset.
    private(set) var problem: String?
    /// What the account's status means here (brief 199): Sharing…'s line while Shared Tasks can't sync.
    private(set) var account: SharedTasksAccount?
    var pendingInvitation: Invitation?

    /// Whether this device has fetched its shared lists once (brief 199): until then it offers no Invite, since a second
    /// device would make a list beside the one that exists.
    var hasFetchedOnce: Bool { phase == .ready && (store?.hasFetchedOnce ?? false) }

    @ObservationIgnored private var sync: SharedTasksSync?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storeName: String
    @ObservationIgnored private let isTesting: Bool
    @ObservationIgnored private static let log = Logger(subsystem: "com.trammells.hitlist", category: "sharing")

    init(defaults: UserDefaults = AppGroup.defaults, storeName: String = ModelContainerFactory.storeName,
         isTesting: Bool = SyncAppDelegateSupport.isTesting) {
        self.defaults = defaults
        self.storeName = storeName
        self.isTesting = isTesting
        isOn = SharedTasksPreference.isOn(in: defaults, storeName: storeName)
        #if DEBUG
        if !isTesting, SharedTasksDebug.forcesOn { isOn = true } // this run only; the switch isn't written
        #endif
    }

    nonisolated static var container: CKContainer { CKContainer(identifier: SharedTasksSchema.containerID) }

    // MARK: - Switch

    /// Starts Shared Tasks when the switch is on and it isn't running yet. Cheap to call often.
    func startIfOn() {
        #if DEBUG
        if !isTesting, pendingInvitation == nil, SharedTasksDebug.showsSampleInvitation, !SharedTasksDebug.didShowSampleInvitation {
            // A picture of the invitation (brief 199): it can't be joined.
            SharedTasksDebug.didShowSampleInvitation = true
            pendingInvitation = Invitation(sampleTitle: "Shared Tasks", ownerName: "Sam Rivera")
            Task { try? await Task.sleep(for: .seconds(1)); presentPendingInvitation() }
        }
        #endif
        guard isOn, store == nil, !isTesting else { return }
        #if DEBUG
        if SharedTasksDebug.seedsSample {
            let sample = SharedTasksDebug.sampleStore()
            store = sample
            phase = .ready
            if SharedTasksDebug.sampleSignedOut {
                account = .signedOut
                phase = .noAccount
                sample.accountMissing = true
            }
        } else {
            start()
        }
        SharedTasksDebug.runLaunchHooks(self)
        #else
        start()
        #endif
    }

    #if DEBUG
    /// The schema push drives the engines directly.
    var syncForDebug: SharedTasksSync? { sync }

    /// A test's own store behind `shared`, which quick add's card writes to; nil takes it away again.
    func useInTests(_ store: SharedTasksStore?) {
        guard isTesting else { return }
        self.store = store
    }
    #endif

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        if !isTesting { SharedTasksPreference.set(on, in: defaults, storeName: storeName) }
        if on {
            startIfOn()
        } else {
            stop()
        }
    }

    private func start() {
        let store = SharedTasksStore(persistence: .file(SharedTasksPreference.folder.appending(path: SharedTasksPreference.fileName(storeName: storeName))))
        let container = Self.container
        let sync = SharedTasksSync(container: container, store: store)
        sync.onActivity = { [weak self] in self?.isSyncing = $0 }
        sync.onProblem = { [weak self] in self?.problem = $0 }
        store.onSave = { [weak self] in self?.refreshCounts() }
        self.store = store
        self.sync = sync
        problem = store.loadProblem
        phase = .connecting
        Self.log.notice("Shared Tasks: started (\(self.storeName, privacy: .public))")
        observeActivation()
        Task { await connect(container, store: store) }
    }

    /// The app badge and the morning summary count shared tasks (brief 64): two seconds after the shared lists last
    /// changed (a sync often saves several times in a row), and when Shared Tasks is switched off.
    @ObservationIgnored private var countsRefresh: Task<Void, Never>?

    private func refreshCounts() {
        guard !isTesting else { return }
        countsRefresh?.cancel()
        countsRefresh = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let context = try? IntentStore.context() else { return }
            await NotificationScheduler.reschedule(context: context, reason: "shared tasks")
        }
    }

    private func stop() {
        Self.log.notice("Shared Tasks: switched off")
        defer { refreshCounts() }
        let sync = self.sync
        self.sync = nil
        store = nil
        phase = .off
        isSyncing = false
        problem = nil
        account = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        Task { await sync?.shutDown() }
    }

    /// Who this account is in the shared container, then the profile into the member records, what was never sent, then
    /// a fetch. Brief 199: signed out (or restricted) says so, and adding says "sign in"; an account that is there but
    /// not ready keeps everything and waits for `CKAccountChanged`.
    private func connect(_ container: CKContainer, store: SharedTasksStore) async {
        do {
            let status = SharedTasksAccount(try await container.accountStatus())
            guard self.store === store else { return }
            account = status
            store.accountMissing = status.isMissing
            guard status == .available else {
                phase = status.isMissing ? .noAccount : .connecting
                return
            }
            let me = try await container.userRecordID()
            guard self.store === store else { return }
            store.setMe(me.recordName)
            phase = .ready
            refreshProfile()
            // A deletion fetched first wins over a change sent again (brief 199).
            await sync?.fetchNow()
            store.resendUnsent()
        } catch {
            guard self.store === store else { return }
            // Offline at launch: what is on disk still shows and edits queue up; the engines catch up later.
            phase = store.me == nil ? .connecting : .ready
            problem = SharedTasksSync.describe(error)
            Self.log.error("Shared Tasks: couldn't reach iCloud: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func observeActivation() {
        #if os(macOS)
        let name = NSApplication.didBecomeActiveNotification
        #else
        let name = UIApplication.didBecomeActiveNotification
        #endif
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let store = self.store else { return }
                Task { await self.connect(Self.container, store: store) }
            }
        })
    }

    private func becameActive() {
        guard let store else { return }
        switch Self.refreshStep(phase: phase, running: sync != nil) {
        case .connect:
            Task { await connect(Self.container, store: store) }
        case .fetch:
            // What the others changed while this app was away: shared tasks are rows of Today and the Inbox now
            // (brief 62), and a push can go missing, so coming back to the app fetches too (cheap: the engine asks
            // only for what changed since its last fetch). What iCloud refused before is offered again (brief 199).
            Task {
                await sync?.fetchNow()
                store.resendUnsent()
            }
        case .nothing:
            break
        }
        refreshProfile()
        presentPendingInvitation()
    }

    // MARK: - Profile

    /// Copies this account's HITList profile (name, small picture) into its member records when it changed. Reads
    /// the task store's main context (`IntentStore`, registered at launch); writes nothing there.
    func refreshProfile() {
        guard let store, let context = try? IntentStore.context() else { return }
        let profiles = (try? context.fetch(FetchDescriptor<Profile>())) ?? []
        guard let profile = ProfileStore.shown(profiles) else { return }
        let avatarAt = SharedClock.stamp(profile.avatarUpdatedAt ?? profile.createdAt)
        let avatar: Data?
        if let kept = store.profile, SharedClock.millis(kept.avatarChangedAt) == SharedClock.millis(avatarAt) {
            avatar = kept.avatar
        } else {
            // Never a picture the others would refuse (brief 199): it would come back refused and be sent again.
            avatar = profile.avatarData.map(SharedTasksRecords.smallAvatar).flatMap(SharedTasksRecords.acceptableAvatar)
        }
        store.setProfile(SharedProfile(name: profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                                       nameChangedAt: profile.nameUpdatedAt ?? profile.createdAt,
                                       avatar: avatar, avatarChangedAt: avatarAt))
    }

    // MARK: - Actions

    /// Fetch now (Sharing… appearing), then offer iCloud what it refused before (brief 199).
    func refresh() async {
        startIfOn()
        refreshProfile()
        guard let store else { return }
        switch Self.refreshStep(phase: phase, running: sync != nil) {
        case .connect:
            await connect(Self.container, store: store)
        case .fetch:
            await sync?.fetchNow()
            store.resendUnsent()
        case .nothing:
            break
        }
    }

    /// Sharing…'s Try Again on a line about changes iCloud refused (brief 199): they go again now; not connected yet,
    /// it connects (which sends them too).
    func retryUnsent() async {
        guard let store else { return }
        switch Self.refreshStep(phase: phase, running: sync != nil) {
        case .connect:
            await connect(Self.container, store: store)
        case .fetch:
            store.resendUnsent()
            await sync?.sendNow()
        case .nothing:
            break
        }
    }

    @discardableResult
    func createList(title: String) throws -> SharedList {
        guard let store else { throw SharedTasksStore.StoreError.notReady }
        return try store.createList(title: title)
    }

    /// The list's share for the share sheet: made (zone first, then the CKShare) on first use.
    func prepareShare(for listID: UUID) async throws -> CKShare {
        guard let store, let sync, let list = store.list(listID) else { throw SharedTasksStore.StoreError.noSuchList }
        guard SharedTasksPermissions.allows(.invite, in: list) else { throw SharedTasksStore.StoreError.notAllowed }
        let zoneID = SharedTasksRecords.zoneID(of: list)
        // The zone and the list's records reach the server first: a share of a zone that isn't there fails. A record
        // that conflicts on the way is merged by the engine's events; only a missing zone stops the share (below).
        do {
            try await sync.engine(.owned).sendChanges()
        } catch let error as CKError where SharedTasksSync.isHandledPerRecord(error) {
            Self.log.notice("Shared Tasks: sending before sharing had per-record results; sharing anyway")
        }
        let database = sync.container.privateCloudDatabase
        let shareID = SharedTasksRecords.shareRecordID(listID: listID, ownerName: list.ownerName)
        if let existing = try? await database.record(for: shareID) as? CKShare {
            store.applyShare(SharedTasksRecords.shareInfo(from: existing, me: store.me), listID: listID, scope: .owned, ownerName: list.ownerName)
            return existing
        }
        let share = CKShare(recordZoneID: zoneID)
        share[CKShare.SystemFieldKey.title] = list.title as CKRecordValue
        share.publicPermission = .none
        let results = try await database.modifyRecords(saving: [share], deleting: [])
        let saved = try results.saveResults[share.recordID]?.get() as? CKShare ?? share
        store.applyShare(SharedTasksRecords.shareInfo(from: saved, me: store.me), listID: listID, scope: .owned, ownerName: list.ownerName)
        Self.log.notice("Shared Tasks: a list was shared")
        return saved
    }

    /// The list's share as last fetched, for inviting more people (`ShareLink` with an existing share).
    func existingShare(for listID: UUID) -> CKShare? {
        SharedTasksRecords.unarchiveShare(store?.list(listID)?.share?.archive)
    }

    /// Whether my list's share lets anyone with its link join (brief 199): a share made before 0.9.22 could, when its
    /// owner picked "Anyone with the link". Invitations now are for the people named only; such a share stays as it is
    /// (CloudKit "removes all public participants when you save the share" with no public permission, which would put
    /// out a friend who joined by the link), and Sharing… says how to close it.
    func isOpenToAnyoneWithLink(_ listID: UUID) -> Bool {
        guard let list = store?.list(listID), list.isOwned, let share = existingShare(for: listID) else { return false }
        return share.publicPermission != .none
    }

    /// A participant leaves (brief 199: my name and picture go with me). Nothing more of mine is sent into the list;
    /// my member record is deleted and confirmed first, then the share goes from my shared database, then the list from
    /// this device. Offline, nothing changes and the error says so.
    func leave(_ listID: UUID) async throws {
        guard let store, let sync, let list = store.list(listID) else { throw SharedTasksStore.StoreError.noSuchList }
        guard SharedTasksPermissions.allows(.leave, in: list) else { throw SharedTasksStore.StoreError.notAllowed }
        let database = sync.container.sharedCloudDatabase
        let zoneID = SharedTasksRecords.zoneID(of: list)
        try await Self.leave(list, me: store.me,
                             send: {
                                 // What I did just before leaving reaches the others (review round 1); then nothing
                                 // more of mine goes into the list.
                                 try await sync.send(.joined)
                                 sync.forgetPendingChanges(in: zoneID, scope: .joined)
                             },
                             delete: { try await Self.delete($0, in: database) },
                             deleteZone: { _ = try await database.modifyRecordZones(saving: [], deleting: [$0]) })
        try store.leave(listID)
        Self.log.notice("Shared Tasks: left a list")
    }

    /// Leaving, in order: what is waiting to be sent (`send`: a completion made just before Leave), my member record
    /// (`member-<me>`, my HITList name and picture in everyone's copy), then the share. `delete` treats a record that
    /// was never there as deleted; any other failure of the first two steps stops here, as an offline leave does, so
    /// I'm never out of a list that still shows my face or misses my last change. A share I may not delete is left by
    /// removing its zone from my shared database instead.
    static func leave(_ list: SharedList, me: SharedMemberID?,
                      send: () async throws -> Void,
                      delete: (CKRecord.ID) async throws -> Void,
                      deleteZone: (CKRecordZone.ID) async throws -> Void) async throws {
        try await send()
        if let me {
            try await delete(CKRecord.ID(recordName: SharedTasksSchema.memberRecordName(for: me), zoneID: SharedTasksRecords.zoneID(of: list)))
        }
        let shareID = SharedTasksRecords.shareRecordID(listID: list.id, ownerName: list.ownerName)
        do {
            try await delete(shareID)
        } catch let error as CKError where error.code == .permissionFailure {
            try await deleteZone(shareID.zoneID)
        }
    }

    /// The owner stops sharing: the CKShare is deleted (everyone else loses the list); the owner keeps it.
    func stopSharing(_ listID: UUID) async throws {
        guard let store, let sync, let list = store.list(listID) else { throw SharedTasksStore.StoreError.noSuchList }
        guard SharedTasksPermissions.allows(.stopSharing, in: list) else { throw SharedTasksStore.StoreError.notAllowed }
        try await Self.delete(SharedTasksRecords.shareRecordID(listID: listID, ownerName: list.ownerName), in: sync.container.privateCloudDatabase)
        try store.stopSharing(listID)
        Self.log.notice("Shared Tasks: stopped sharing a list")
    }

    /// The owner takes someone off the list (or withdraws an invitation nobody accepted).
    func remove(_ person: SharedPerson, from listID: UUID) async throws {
        guard let store, let sync, let list = store.list(listID) else { throw SharedTasksStore.StoreError.noSuchList }
        guard SharedTasksPermissions.allows(.removeMember, in: list), !person.isOwner, !person.isMe else {
            throw SharedTasksStore.StoreError.notAllowed
        }
        let database = sync.container.privateCloudDatabase
        let shareID = SharedTasksRecords.shareRecordID(listID: listID, ownerName: list.ownerName)
        guard let share = try await database.record(for: shareID) as? CKShare else { return }
        let participant = share.participants.first { p in
            if let id = person.memberID, p.userIdentity.userRecordID?.recordName == id { return true }
            let contact = p.userIdentity.lookupInfo?.emailAddress ?? p.userIdentity.lookupInfo?.phoneNumber
            return person.memberID == nil && contact != nil && contact == person.contact
        }
        if let participant {
            share.removeParticipant(participant)
            let results = try await database.modifyRecords(saving: [share], deleting: [])
            if let saved = try results.saveResults[shareID]?.get() as? CKShare {
                store.applyShare(SharedTasksRecords.shareInfo(from: saved, me: store.me), listID: listID, scope: .owned, ownerName: list.ownerName)
            }
        }
        if let memberID = person.memberID { try store.removeMember(memberID, from: listID) }
    }

    func deleteList(_ listID: UUID) throws {
        guard let store else { throw SharedTasksStore.StoreError.noSuchList }
        try store.deleteList(listID)
    }

    private static func delete(_ id: CKRecord.ID, in database: CKDatabase) async throws {
        let results = try await database.modifyRecords(saving: [], deleting: [id])
        if case .failure(let error)? = results.deleteResults[id] {
            if let ck = error as? CKError, ck.code == .unknownItem { return }
            throw error
        }
    }

    // MARK: - Invitations

    /// Someone opened an invitation link and the system handed it to the app (`receive`).
    func userAccepted(_ metadata: CKShare.Metadata) {
        guard !isTesting else { return }
        guard metadata.containerIdentifier == SharedTasksSchema.containerID else {
            Self.log.error("Shared Tasks: ignored an invitation for \(metadata.containerIdentifier, privacy: .public)")
            return
        }
        Self.log.notice("Shared Tasks: an invitation was opened (preview \(self.isOn ? "on" : "off", privacy: .public))")
        receive(Invitation(metadata: metadata))
    }

    /// An invitation always asks before it joins, on or off (brief 199, from the round-39 security review's item 10):
    /// joining copies this person's HITList name and picture into someone else's list, so it waits for their Join on
    /// the invitation ("Sam invited you to “Shared Tasks”."), which off also switches Shared Tasks on. Before 0.9.22
    /// an invitation opened while on was joined at once. Someone already in the list, or its owner, isn't asked.
    func receive(_ invitation: Invitation) {
        pendingInvitation = invitation
        guard invitation.isAlreadyIn else {
            presentPendingInvitation()
            return
        }
        // Already in it, or its owner (`asksBeforeJoining`): nothing new is shared, so the link opens the list.
        joiningAtOnce = true
        Task {
            do {
                let listID = try await joinPendingInvitation()
                joiningAtOnce = false
                if listID != nil, !isTesting { SharedTasksPresenter.presentSharing() }
            } catch {
                joiningAtOnce = false
                problem = SharedTasksSync.describe(error)
                presentPendingInvitation()
            }
        }
    }

    /// Shows the waiting invitation, once there is a window to show it in (not while one already in is opening).
    func presentPendingInvitation() {
        guard pendingInvitation != nil, !joiningAtOnce, !isTesting else { return }
        SharedTasksPresenter.presentInvitation()
    }

    /// Joins the waiting invitation (switching the preview on if needed). Returns the list's id.
    @discardableResult
    func joinPendingInvitation() async throws -> UUID? {
        joinsStarted += 1
        guard let invitation = pendingInvitation else { return nil }
        guard let metadata = invitation.metadata else { pendingInvitation = nil; return nil }
        setOn(true)
        guard let store, let sync else { throw SharedTasksStore.StoreError.notReady }
        let zoneID = metadata.share.recordID.zoneID
        guard let listID = SharedTasksSchema.listID(fromZoneName: zoneID.zoneName) else { pendingInvitation = nil; return nil }
        if metadata.participantRole != .owner {
            _ = try await CKContainer(identifier: metadata.containerIdentifier).accept(metadata)
            store.ensureList(listID, scope: .joined, ownerName: zoneID.ownerName, title: invitation.title)
            if store.me == nil { store.setMe(try await sync.container.userRecordID().recordName) }
            store.applyShare(SharedTasksRecords.shareInfo(from: metadata.share, me: store.me), listID: listID, scope: .joined, ownerName: zoneID.ownerName)
            // Brief 199: the list just joined is where new shared tasks go, so the person who invited me sees them.
            store.useList(listID)
            refreshProfile()
            if let profile = store.profile { store.setProfile(profile) }
        }
        pendingInvitation = nil
        Self.log.notice("Shared Tasks: joined a list")
        Task { await sync.fetchNow() }
        return listID
    }

    // MARK: - Pushes

    /// A push for the shared container (routed here by `SyncAppDelegate`, never to `CloudSyncMonitor`): fetch.
    /// Returns whether anything ran.
    func handlePush() async -> Bool {
        startIfOn()
        guard let sync else { return false }
        await sync.fetchNow()
        return true
    }
}

/// Which pushes are Shared Tasks' (the shared container's), so `SyncAppDelegate` keeps them away from the task
/// store's sync monitor, whose watchdog expects a task-store import after every CloudKit push.
enum SharedTasksPush {
    static func isForSharedTasks(_ userInfo: [AnyHashable: Any]) -> Bool {
        let push = SyncPush(userInfo: userInfo)
        return push.isCloudKit && push.container == SharedTasksSchema.containerID
    }
}
