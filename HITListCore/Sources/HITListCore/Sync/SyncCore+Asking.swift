import Foundation

// A sync asked for (round 45, brief 240; `dev/SYNC-ENGINE.md` section 6a): never two at once, never before the brain has
// started, and what waits here goes even when nothing could be fetched.

extension SyncCore {
    /// A fetch, then a send. One at a time: whoever asks while one is under way gets the one after it, together with
    /// everyone else who asks meanwhile (the one under way may have heard iCloud before what they know of happened).
    /// Asked while the brain is starting, it waits for the start. Throws `SyncCoreError.held` while held (a full iCloud, or
    /// one not ready for this build, is tried again first), `notStarted` when the brain does not run, and what the
    /// transport throws. Never call it from inside `handle`.
    public func syncNow() async throws {
        await untilStarted()
        if isSyncing {
            return try await withCheckedContinuation { askers.append($0) }.get()
        }
        isSyncing = true
        let answer = await sync()
        // Whoever asked meanwhile is served by a task of its own: this one has its answer.
        if askers.isEmpty { isSyncing = false } else { Task { await serveAskers() } }
        return try answer.get()
    }

    private func serveAskers() async {
        while !askers.isEmpty {
            let waiting = askers
            askers = []
            let answer = await sync()
            for asker in waiting { asker.resume(returning: answer) }
        }
        isSyncing = false
    }

    private func sync() async -> Result<Void, any Error> {
        do {
            try await readyForSyncNow()
            do {
                try await transport.fetch()
            } catch {
                // What waits here does not wait for a fetch that got nowhere (George's iPhone, 2026-12-30: it did). Its own
                // trouble, if it has any, is told by its end.
                if goesWithoutAFetch(after: error) { try? await transport.send() }
                throw error
            }
            try await transport.send()
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    /// Whether what waits here is offered to iCloud although the fetch before it failed for good. A send needs no fetch: a
    /// record another device changed meanwhile comes back as a conflict and is settled (T6), exactly as when the transport
    /// sends by itself (T14). Not before the first whole fetch, nor while held (sections 7 and 10: nothing is sent then),
    /// and not where iCloud asked to be left alone, the account is away or the transport was stopped.
    func goesWithoutAFetch(after error: any Error) -> Bool {
        guard firstFetchDone, hold == nil, !waiting.isEmpty, let trouble = (error as? any SyncTroubled)?.trouble else { return false }
        switch trouble.kind {
        case .network, .other: return true
        case .busy: return trouble.retryAfter == nil
        case .limited, .account, .ended: return false
        }
    }

    /// The fetch of `syncNow` alone, for what must not go on before iCloud was heard (Undo last import): whether a whole fetch
    /// ended after this was asked. A fetch that stopped early is told (`didFetch(error:)`), not thrown, and counts for nothing.
    /// It waits for no send: one of thousands of changes takes minutes.
    public func fetchNow() async throws -> Bool {
        await untilStarted()
        let before = lastFetchEnded
        try await readyForSyncNow()
        try await transport.fetch()
        return lastFetchEnded != before
    }

    private func readyForSyncNow() async throws {
        try await serially {
            guard loaded, transportStarted else {
                // A start that failed says why.
                if let hold { throw SyncCoreError.held(hold) }
                throw SyncCoreError.notStarted
            }
            if hold?.triedOnReturn == true {
                await lift(resetTransport: false)
                await compare(nil)
            }
            publish()
            if let hold { throw SyncCoreError.held(hold) }
        }
    }

    /// Returns at once unless the brain is in the middle of its start; then when that is over, however it went.
    func untilStarted() async {
        guard phase == .starting else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func startEnded() {
        let waiting = startWaiters
        startWaiters = []
        for waiter in waiting { waiter.resume() }
    }
}
