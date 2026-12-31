import Foundation
import HITListCore

// A sync asked for (round 45, brief 240; `dev/SYNC-ENGINE.md` section 6a): by a push, the background refresh, an intent,
// the app in front again, another path, a person, or the engine itself (the pump). Whoever asks while the engine still
// starts waits for the start; whoever asks within a limit is told which it was, out of time or stopped, and why.

extension SyncEngine {
    /// What became of a sync somebody asked for.
    enum Answer: Equatable, Sendable {
        /// iCloud was heard to the end, and what waited was sent.
        case done
        /// The time was up before that: what the engine was still at. It goes on as far as the system lets it.
        case outOfTime(String)
        /// It ended before that: why.
        case stopped(String)

        var isDone: Bool { self == .done }

        /// For the sync log. ("not finished within 25.0 seconds, or it stopped" said neither, 14 times in three days, when it
        /// had stopped after one: the engine was still starting.)
        var words: String {
            switch self {
            case .done: "done"
            case .outOfTime(let at): "out of time, \(at)"
            case .stopped(let why): "stopped: \(why)"
            }
        }
    }

    // MARK: - The start

    /// Begins the start, there and then: from here on whoever asks for a sync waits for it. The app calls it as soon as the
    /// engine exists; a push may be the reason the process runs at all, and be handed over in the next breath.
    @discardableResult
    func begin() -> Task<Answer, Never> {
        if let launch { return launch }
        isStarted = true
        let task = Task {
            holdAwake() // on an iPhone asked for in earnest once the launch has ended (`SyncAwake.launched`)
            await startUp()
            isReady = true
            let waiting = readyWaiters
            readyWaiters = []
            for waiter in waiting { waiter.resume() }
            let answer = await syncNow(reason: "launch")
            holdAwake()
            return answer
        }
        launch = task
        return task
    }

    /// The same, and waits for the sync that ends it.
    func start() async { _ = await begin().value }

    /// Returns once the brain has started (or could not), at once when it has.
    func untilReady() async {
        guard isStarted, !isReady else { return }
        await withCheckedContinuation { readyWaiters.append($0) }
    }

    // MARK: - Within the time the system gives

    /// A fetch and a send now, for a push, the background refresh or an intent, bounded by `limit`. While the engine still
    /// starts (a push launched the app), the answer is that of the sync which ends the start: until round 45 it was "not
    /// finished" the moment the start was heard of, the system was told so, and suspended the app before anything was fetched.
    @discardableResult
    func syncWithin(_ limit: TimeInterval, reason: String) async -> Answer {
        guard isStarted else {
            say("Sync for \(reason): stopped: the engine does not run")
            return .stopped("the engine does not run")
        }
        let began = time.now
        let wasReady = isReady
        let answer = await within(limit) { engine in
            // The launch's own sync has not begun yet: it hears everything this one would.
            if !wasReady, let launch = engine.launch { return await launch.value }
            return await engine.ask()
        } ?? .outOfTime(whatItIsAt())
        let after = SyncLogFormat.duration(time.now - began)
        say("Sync for \(reason): \(answer.words) (after \(after)\(wasReady ? "" : ", the engine was still starting"))")
        return answer
    }

    /// Whether iCloud was heard to its end within `limit`: before something here is taken away for good (Undo last import), what
    /// the other devices have sent has to be here. What this device sends may still be on its way up (the second review of brief
    /// 218: thousands of deletions take minutes, and were taken for an iCloud that could not be checked).
    func hearsWithin(_ limit: TimeInterval, reason: String) async -> Bool {
        guard isStarted else { return false }
        let answer = await within(limit) { engine -> Answer in
            await engine.untilReady()
            await engine.road.sign(.person) // somebody waits for it: not behind a request that hangs
            do {
                return try await engine.core.fetchNow() ? .done : .stopped(await engine.core.status.trouble?.description ?? "iCloud was not heard to the end")
            } catch {
                return .stopped(Self.why(error))
            }
        } ?? .outOfTime(whatItIsAt())
        say("Fetch for \(reason): \(answer.words)")
        return answer.isDone
    }

    /// `work`'s answer, nil when it takes longer than `limit`. Two tasks and the first answer, not a task group: a group waits
    /// for every child, and the sync does not stop when it is canceled, so a group would not keep to the limit. It goes on
    /// after the limit if it must.
    private func within(_ limit: TimeInterval, _ work: @escaping @MainActor (SyncEngine) async -> Answer) async -> Answer? {
        await withCheckedContinuation { (over: CheckedContinuation<Answer?, Never>) in
            let first = FirstAnswer(over)
            let clock = Task { [time] in
                try? await time.sleep(for: limit)
                first.give(nil)
            }
            Task {
                first.give(await work(self))
                clock.cancel()
            }
        }
    }

    /// Resumes a continuation once, with whichever answer comes first.
    private final class FirstAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Answer?, Never>?
        init(_ continuation: CheckedContinuation<Answer?, Never>) { self.continuation = continuation }
        func give(_ value: Answer?) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: value)
        }
    }

    private func whatItIsAt() -> String {
        guard isReady else { return "still starting" }
        let status = board.status ?? SyncStatus()
        switch status.state {
        case .off, .starting: return "still starting"
        case .idle: return "nothing under way"
        case .fetching: return "still waiting for what iCloud has"
        case .sending: return "still sending, \(status.waiting) left"
        case .held(let hold): return hold.words
        }
    }

    /// Why a sync ended early, for the log: names the kind of trouble, what CloudKit called it and what lay under it.
    static func why(_ error: any Error) -> String {
        switch error {
        case SyncCoreError.held(let hold): hold.words
        case SyncCoreError.notStarted: "the engine had not started"
        case let error as any SyncTroubled: error.trouble?.description ?? "\(error)"
        default: "\(error)"
        }
    }

    // MARK: - Asking

    /// The brain's next sync, and what became of it.
    func ask() async -> Answer {
        syncsAsked += 1
        holdAwake()
        defer {
            syncsAsked -= 1
            holdAwake()
        }
        do {
            try await core.syncNow()
            return .done
        } catch {
            return .stopped(Self.why(error))
        }
    }

    @discardableResult
    func syncNow(reason: String) async -> Answer {
        let answer = await ask()
        if case .stopped(let why) = answer { say("Sync after \(reason) stopped: \(why)") }
        return answer
    }

    /// The app came forward: everything compared (a change whose hint was somehow missed is found here; an item
    /// found gone with no deletion taken down comes back from iCloud, it is never deleted there), then a sync. What was under
    /// way when the app was left is worth nothing by now, and is given up. While the engine still starts nothing is owed: the
    /// start compares everything and ends with a sync.
    func cameForward() {
        guard isReady else { return }
        retryStep = 0 // the person is back: trouble is tried again from the top
        asking { engine in
            await engine.road.sign(.front)
            await engine.core.localChanged(nil)
            await engine.syncNow(reason: "the app came forward")
        }
    }

    /// A sync of its own, counted as asked for from this moment on: whatever else says the same (a Mac that wakes in front
    /// comes forward and is awake again) asks for no second one.
    private func asking(_ work: @escaping @MainActor (SyncEngine) async -> Void) {
        syncsAsked += 1
        holdAwake()
        Task {
            await work(self)
            syncsAsked -= 1
            holdAwake()
        }
    }

    /// The network came back: what waited goes now. Without this it went at the pump's next try, which after a
    /// while offline is up to ten minutes away, or when the app next came forward (round 35; George, 2026-11-20:
    /// "if a user adds a task while offline/in airplane mode, will it properly wait in local storage and sync when
    /// next available?" It waited properly, and then went on waiting).
    func networkReturned() {
        guard isReady else { return }
        retryStep = 0 // what failed for want of a network is tried again from the top
        asking { engine in
            await engine.road.sign(.path)
            await engine.syncNow(reason: "the network came back")
        }
    }

    /// A sign that the network lives again, or lives elsewhere (Wi-Fi to cellular, a VPN gone, another request of the app's
    /// answered, the device unlocked): a request that hangs is given up for a fresh one, and what is owed is asked for now
    /// instead of at the end of its wait. With nothing owed, nothing is asked.
    func networkLives(_ sign: SyncSign) {
        guard isReady else { return }
        Task { [road] in await road.sign(sign) }
        guard drivesSync, syncsAsked == 0, let status = board.status, status.hold == nil,
              SyncPump.answers(sign, waiting: status.waiting, trouble: status.trouble,
                               sinceLastSign: lastSign.map { time.now - $0 }) else { return }
        lastSign = time.now
        retryStep = 0
        syncSoon(after: 0, isTrouble: status.lastError != nil)
    }

    // MARK: - The pump

    /// Asks for the next sync when something is waiting to go or the last sync ended in trouble. Apple's engine runs
    /// with its own scheduling off (`launchIfSwitchedOn` says why), so nothing is sent unless a sync is asked for:
    /// this is what asks. One sleep to a known deadline, armed by what the brain just said; how long is `SyncPump`'s: a new
    /// change is sent a second later; a try that leaves something waiting, or ends in trouble, is followed by the next after
    /// a longer wait each time, up to ten minutes, and up to half a minute only while the app can be seen and iCloud merely
    /// can't be reached. Nothing waiting and no trouble arms nothing. A hold arms nothing either: the person lifts it, or the
    /// app coming forward tries again.
    func pumpAfter(_ status: SyncStatus) {
        defer {
            lastWaiting = status.waiting
            holdAwake()
        }
        guard drivesSync, isStarted else { return }
        if status.hold != nil {
            cancelPendingSync()
            retryStep = 0
            return
        }
        guard status.state == .idle else { return } // a sync is running: its end says the status again
        guard status.waiting > 0 || status.lastError != nil else {
            // One that is due already stays: a sign asked for it (a Mac that wakes), and this is the last sync's word, heard
            // after the sign. Called off, the Mac stood where it was until the next push.
            if let pendingDeadline, pendingDeadline <= time.now { board.nextTry(nil) } else { cancelPendingSync() }
            retryStep = 0
            return
        }
        if status.waiting > lastWaiting { retryStep = 0 } // something new to send: from the top
        syncSoon(after: SyncPump.wait(step: retryStep, trouble: status.trouble, around: place.now, ladder: ladder),
                 isTrouble: status.lastError != nil)
    }

    /// The app can be seen again, or no longer: a wait that was armed for the other is measured again.
    func seenChanged() {
        guard isReady, pendingSync != nil, let status = board.status else { return }
        pumpAfter(status)
    }

    /// One attempt, `delay` from now. An attempt already waiting stays if it comes sooner.
    func syncSoon(after delay: TimeInterval, isTrouble: Bool) {
        let deadline = time.now + delay
        if let pendingDeadline, pendingSync != nil, pendingDeadline <= deadline { return }
        pendingSync?.cancel()
        pendingDeadline = deadline
        board.nextTry(isTrouble ? Date().addingTimeInterval(delay) : nil)
        pendingSync = Task { [weak self] in
            guard let time = self?.time else { return }
            try? await time.sleep(for: deadline - time.now)
            guard !Task.isCancelled, let self else { return }
            // (The board keeps the moment, which is now: the words say "Trying again now…" from here to the sync's end.)
            self.pendingSync = nil
            self.pendingDeadline = nil
            self.retryStep += 1
            self.pumpedSyncs += 1
            let mine = self.pumpedSyncs
            await self.syncNow(reason: "a change waiting")
            // Said again here: a try that changed nothing publishes no new status, and must still be followed. (Not when the
            // next has gone meanwhile: it says so itself, and one armed now would be a second pump beside it.)
            let status = await self.core.status
            if self.isStarted, self.pumpedSyncs == mine { self.pumpAfter(status) }
        }
    }

    func cancelPendingSync() {
        pendingSync?.cancel()
        pendingSync = nil
        pendingDeadline = nil
        board.nextTry(nil)
    }

    // MARK: - Awake

    /// How soon the next sync must be due for the app to be kept awake for it.
    private static let soon: TimeInterval = 6

    /// iPhone and iPad: awake while the engine starts, a sync is under way, or one is a moment away.
    func holdAwake() {
        let isDue = pendingDeadline.map { $0 - time.now <= Self.soon } ?? false
        awake.set(isStarted && (!isReady || syncsAsked > 0 || isDue))
    }
}
