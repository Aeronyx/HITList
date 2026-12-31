import Foundation

/// The road to iCloud with patience (round 45, brief 240; `dev/SYNC-ENGINE.md` section 6, T15 to T18). It stands between
/// the brain and the transport that speaks to iCloud and does three things for every fetch and every send:
///
/// - **A passing failure is tried again inside the same sync**, up to three times, before the brain or a person hears of it.
/// - **A try always ends.** One in which iCloud has answered nothing for a while is given up and another begins; so is one
///   the app was suspended in the middle of, which is worth nothing by the time it runs again.
/// - **A sign that the network lives again** (`sign`: a push, another path, the app in front again) ends a wait between two
///   tries, and gives up a try that hangs, so that a fresh one starts there and then.
///
/// George's iPhone, 2026-12-30: with a VPN up that carried nothing, every request took CloudKit's own sixty seconds to
/// fail, the next one asked for waited behind it, the failure of one from before the phone was put away was told as news
/// when it was taken out again, and nobody noticed the network coming back.
///
/// **It keeps nothing iCloud sent from the brain.** Everything a try brings passes at once, whatever becomes of the try (the
/// road moves its bookmark past what was handled, T1). Only the *end* of a try that failed is held back while another
/// follows, and an end is never made up as a good one: with no bookmark the brain takes a fetch that ended well for the
/// whole of what iCloud holds (T2).
///
/// **It never keeps a slow line from syncing.** iCloud is heard only when a whole page has arrived or a whole batch has gone, so
/// silence alone does not tell a dead line from a slow one: a send has the time its bytes need, and whatever was given up while
/// it may have been moving has twice the time when it is tried again.
///
/// One fetch at a time and one send at a time. A fetch may run beside a send, as the engine below allows: a send of
/// thousands of changes takes minutes, and what must hear iCloud first (Undo last import) does not wait for it.
public actor PatientTransport: SyncTransport, SyncTransportDelegate {
    public struct Patience: Equatable, Sendable {
        /// How many tries a fetch or a send has in one sync.
        public var tries = 3
        /// No third try begins once the first began this long ago: a silent one is dear, and the next sync is soon.
        public var inAll: TimeInterval = 30
        /// How long a try may go without a first answer from iCloud. A healthy one has it within a second or two.
        public var firstAnswer: TimeInterval = 15
        /// Every fourth try in a row without an answer may take this long instead: on a network where the first answer
        /// really is slower than `firstAnswer`, sync still gets there.
        public var longFirstAnswer: TimeInterval = 60
        public var longEvery = 4
        /// What a send may take longer for each record it carries, and how many of its bytes go in a second where the line is
        /// very slow (a picture of 200 KB has fifty seconds). One that is dead ends no later for it: CloudKit gives a request
        /// up by itself after sixty seconds without a byte.
        public var perRecord: TimeInterval = 0.1
        public var bytesPerSecond: Double = 4000
        /// How long a try may go between two answers: a page of a large fetch, a batch of a large send.
        public var nextAnswer: TimeInterval = 75
        /// How many times what was given up while it may have been moving has twice the time when it is tried again.
        public var doublings = 2
        /// The wait before another try when iCloud names none.
        public var pause: TimeInterval = 1
        /// The longest wait iCloud may ask for that is still waited out inside a sync.
        public var longestPause: TimeInterval = 10
        /// How long a try may have been without an answer before a sign of life gives it up. Doubled each time one is given
        /// up so, until iCloud answers: signs that come faster than a slow network answers never keep it from answering.
        public var young: TimeInterval = 2
        /// The same for one iCloud had answered: how long it must have been quiet. Longer where the sign says no more than
        /// that the network lives, which that answer has said already.
        public var quiet: TimeInterval = 10
        public var longQuiet: TimeInterval = 30
        /// Woken this much later than it asked, the process stood still.
        public var slack: TimeInterval = 3
        /// How many tries that count for nothing (the process stood still, a sign of life) one sync may have.
        public var free = 5

        public init() {}

        public static let standard = Patience()
        /// One try and no other, for whoever asks for each sync themselves (the tests, the pretend iCloud).
        public static let once: Patience = {
            var patience = Patience()
            patience.tries = 1
            return patience
        }()
    }

    private let road: any SyncTransport
    private let patience: Patience
    private let clock: any SyncClock
    private let surroundings: @Sendable () -> SyncSurroundings
    private let report: @Sendable (SyncTry) -> Void

    private var brain: (any SyncTransportDelegate)?
    private var isStopped = false

    /// One try under way. Touched on this actor only.
    private final class Trip: @unchecked Sendable {
        let work: SyncWork
        let began: TimeInterval
        let before: SyncSurroundings
        /// When something was last heard of it.
        var heard: TimeInterval
        /// iCloud has answered something in it.
        var isAnswered = false
        /// What a send carries that iCloud has not answered for yet.
        var records = 0
        var bytes = 0
        /// The brain heard it begin.
        var hasBegun = false
        /// How it ended, as the road told it: trouble is held back here, and whether it came long after patience had run out.
        var told: SyncTrouble?
        var toldLate = false
        var endedWell = false
        var isGivenUp = false
        var over: CheckedContinuation<Outcome, Never>?
        var watch: Task<Void, Never>?

        init(_ work: SyncWork, at now: TimeInterval, _ before: SyncSurroundings) {
            self.work = work
            began = now
            heard = now
            self.before = before
        }
    }

    private struct Outcome {
        var ending: SyncTry.Ending
        var trouble: SyncTrouble?
        var thrown: (any Error)?
        /// The road told a good end.
        var endedWell = false
    }

    private var trips: [SyncWork: Trip] = [:]
    private var rests: [SyncWork: Rest] = [:]

    /// Fetches and sends the brain has heard begin and not end.
    private var open: Set<SyncWork> = []
    /// Tries in a row in which iCloud answered nothing and that were given up for it.
    private var silent = 0
    /// Tries given up for a sign of life since iCloud last answered.
    private var drops = 0
    /// Tries given up while they may have been moving, since the last that ended well: the line is slower than thought.
    private var slow: [SyncWork: Int] = [:]
    /// A fetch was cut off after iCloud had answered in it: the next goes on in the middle of a page, and may hear nothing before
    /// that page is there (which zones changed is not said twice). Until a fetch ends well.
    private var isInPage = false
    /// How long iCloud has been asked in vain, since it last answered (`SyncTry.unanswered`), and the end of the last such try.
    private var unanswered: TimeInterval = 0
    private var unansweredUntil: TimeInterval?
    /// The longest wait between two tries that still counts as asking: a little more than the pump's in front
    /// (`SyncPump.longestInFront`). Longer than that the app was put away.
    private static let longestWait: TimeInterval = 45
    /// Until when iCloud asked to be left alone, and in which words.
    private var limit: (until: TimeInterval, trouble: SyncTrouble)?
    /// The last fetch, or the last fetch or send, ended in trouble the brain was told.
    private var fetchFailed = false
    private var isInTrouble = false

    public init(road: any SyncTransport, patience: Patience = .standard, clock: any SyncClock = SystemSyncClock(),
                surroundings: @escaping @Sendable () -> SyncSurroundings = { SyncSurroundings() },
                report: @escaping @Sendable (SyncTry) -> Void = { _ in }) {
        self.road = road
        self.patience = patience
        self.clock = clock
        self.surroundings = surroundings
        self.report = report
    }

    // MARK: - The road below, for the brain

    public func start(delegate: any SyncTransportDelegate) async {
        brain = delegate
        isStopped = false
        await road.start(delegate: self)
    }

    /// The brain stays until the road has stopped: what the road still tells while it does is handled as ever (an event let
    /// go here would be one the road counts as handled), and a record asked for is answered (none would strike the change
    /// from the road's list, T3).
    public func stop() async {
        isStopped = true
        for (work, rest) in rests { wake(work, rest) }
        await road.stop()
        for trip in Array(trips.values) { finish(trip, Outcome(ending: .failed, trouble: Self.stopped, thrown: Self.stopped)) }
        brain = nil
    }

    public func pending() async -> [PendingChange] { await road.pending() }
    public func add(_ changes: [PendingChange]) async { await road.add(changes) }
    public func remove(_ changes: [PendingChange]) async { await road.remove(changes) }
    public func reset() async { await road.reset() }

    public func fetch() async throws { try await drive(.fetch) }
    public func send() async throws { try await drive(.send) }

    /// The network may live again: the wait between two tries is over, and a try that hangs is given up, so that the next
    /// begins now. A wait iCloud asked for stays, and so does a try that is young or being answered.
    public func sign(_ sign: SyncSign) async {
        if sign != .answer { isInTrouble = false }
        if sign.isNewStart { silent = 0 }
        if sign.isPlain { drops = 0 }
        if sign == .path { heardAtLast() }
        for (work, rest) in rests where !rest.isBinding { wake(work, rest) }
        for trip in Array(trips.values) where hangs(trip, sign) {
            if !sign.isPlain { drops += 1 }
            await giveUp(trip, .dropped(sign))
        }
    }

    private static let stopped = SyncTrouble(.ended, "Sync stopped", detail: "stopped here")

    // MARK: - A fetch or a send, with its tries

    private func drive(_ work: SyncWork) async throws {
        await takeTurn(work)
        defer { giveTurn(work) }
        let allowed = triesAllowed(work)
        var since = clock.now
        var number = 0, counted = 0, free = 0
        while true {
            guard !isStopped else { throw Self.stopped }
            if let (left, trouble) = limitLeft() {
                guard left <= patience.longestPause else {
                    await end(work, trouble)
                    throw trouble
                }
                await rest(work, left, isBinding: true)
                continue
            }
            number += 1
            let before = surroundings()
            let began = clock.now
            let trip = Trip(work, at: began, before)
            let outcome = await go(trip)
            if work == .fetch, trip.isAnswered { isInPage = outcome.trouble != nil }
            guard let trouble = outcome.trouble else {
                if let thrown = outcome.thrown {
                    // Not iCloud's trouble (never started, the process is going): said, never tried again.
                    if open.contains(work) { await end(work, SyncTrouble(.other, "Sync stopped early", detail: "\(thrown)")) }
                    throw thrown
                }
                isInTrouble = false
                if work == .fetch { fetchFailed = false }
                if number > 1 {
                    say(trip, .done, nil, number: number, of: allowed, next: nil)
                }
                // With nothing left to send the road has no end to tell, and the trouble of an earlier send would stand for
                // good: a change whose answer was lost, and that the next fetch found in iCloud, left the bolt in trouble.
                if work == .send, !outcome.endedWell { await tell(.didSend(error: nil)) }
                return
            }

            // What stood still or was given up for a sign says nothing about the network now: not counted.
            var isFree = false
            switch outcome.ending {
            case .stoodStill, .dropped: isFree = free < patience.free
            case .done, .failed, .silent: break
            }
            if isFree { free += 1; since = clock.now } else { counted += 1 }
            if outcome.ending == .silent { silent += 1 }
            if !isFree, !trip.isAnswered, trouble.kind == .network { askedInVain(trip) }
            if trouble.isBinding, let wait = trouble.retryAfter { limit = (clock.now + wait, trouble) }

            var next: TimeInterval?
            if isStopped {
                next = nil
            } else if isFree {
                next = surroundings().isReachable ? 0 : nil
            } else if counted < allowed, counted < 2 || clock.now - since < patience.inAll {
                next = wait(after: trouble, outcome.ending)
            }
            say(trip, outcome.ending, trouble, number: number, of: allowed, next: next)
            if let next {
                if !trouble.isBinding { await rest(work, next, isBinding: false) }
                continue
            }
            isInTrouble = true
            if work == .fetch { fetchFailed = true }
            await end(work, trouble)
            if let thrown = outcome.thrown { throw thrown }
            return // told, not thrown: iCloud was reached, and something of it could not be read
        }
    }

    /// Counts the try, and the wait before it. (A dead tunnel may refuse at once instead of swallowing everything: the time is
    /// then in the waits.)
    private func askedInVain(_ trip: Trip) {
        let from = unansweredUntil.map { max($0, trip.began - Self.longestWait) } ?? trip.began
        unanswered += clock.now - from
        unansweredUntil = clock.now
    }

    private func heardAtLast() {
        unanswered = 0
        unansweredUntil = nil
    }

    /// How soon another try is worth it after `trouble`; nil: not inside this sync.
    private func wait(after trouble: SyncTrouble, _ ending: SyncTry.Ending) -> TimeInterval? {
        switch trouble.kind {
        case .network:
            // With no path at all, the path's return is what to wait for (`sign`).
            guard surroundings().isReachable else { return nil }
        case .busy, .limited, .ended:
            break
        case .account, .other:
            return nil
        }
        // What was given up here has waited long enough.
        let pause = ending == .failed && trouble.kind != .ended ? patience.pause : 0
        let wait = trouble.retryAfter ?? pause
        return wait <= patience.longestPause ? wait : nil
    }

    private func triesAllowed(_ work: SyncWork) -> Int {
        // What waits here goes even when nothing could be fetched, once: the fetch has just had its tries.
        if work == .send, fetchFailed { return 1 }
        // Behind other apps, with the trouble told and nothing new heard of the network: as sparing as before there were tries.
        if isInTrouble, !surroundings().isInFront { return 1 }
        return max(1, patience.tries)
    }

    private func limitLeft() -> (TimeInterval, SyncTrouble)? {
        guard let limit else { return nil }
        let left = limit.until - clock.now
        guard left > 0 else {
            self.limit = nil
            return nil
        }
        var trouble = limit.trouble
        trouble.retryAfter = left
        return (left, trouble)
    }

    private func say(_ trip: Trip, _ ending: SyncTry.Ending, _ trouble: SyncTrouble?, number: Int, of: Int, next: TimeInterval?) {
        let now = clock.now
        report(SyncTry(work: trip.work, ending: ending, trouble: trouble, number: number, of: max(of, number), took: now - trip.began,
                       wasAnswered: trip.isAnswered, before: trip.before, after: surroundings(), next: next,
                       unanswered: unanswered))
    }

    // MARK: - One try

    private func go(_ trip: Trip) async -> Outcome {
        trips[trip.work] = trip
        return await withCheckedContinuation { over in
            trip.over = over
            Task { await self.run(trip) }
            trip.watch = Task { await self.watch(trip) }
        }
    }

    private func run(_ trip: Trip) async {
        var thrown: (any Error)?
        do {
            switch trip.work {
            case .fetch: try await road.fetch()
            case .send: try await road.send()
            }
        } catch {
            thrown = error
        }
        // Given up meanwhile: what it still says is nobody's business.
        guard trips[trip.work] === trip, !trip.isGivenUp else { return }
        var trouble = trip.told ?? (thrown as? any SyncTroubled)?.trouble
        if trouble == nil, thrown == nil, trip.work == .fetch, trip.hasBegun, !trip.endedWell {
            // Begun and never ended (the engine below was made anew in the middle of it): never taken for a good end.
            trouble = SyncTrouble(.ended, "Sync stopped early", detail: "the fetch began and told no end")
        }
        guard trouble != nil else {
            return finish(trip, Outcome(ending: thrown == nil ? .done : .failed, thrown: thrown, endedWell: trip.endedWell))
        }
        finish(trip, Outcome(ending: trip.toldLate || isLate(trip) ? .stoodStill : .failed, trouble: trouble, thrown: thrown))
    }

    /// Nobody gave it up although its patience had run out: the process stood still meanwhile (the app was suspended).
    private func isLate(_ trip: Trip) -> Bool { clock.now - trip.heard > patienceFor(trip) + patience.slack }

    /// One sleep to the moment its patience runs out, again and again as something is heard of it.
    private func watch(_ trip: Trip) async {
        while trips[trip.work] === trip, !trip.isGivenUp {
            let left = trip.heard + patienceFor(trip) - clock.now
            if left > 0 {
                do { try await clock.sleep(for: left) } catch { return }
            } else if handling > 0 {
                // The brain is at work on what iCloud sent: iCloud is not the silent one. Never given up in the middle of it.
                trip.heard = clock.now
            } else {
                return await giveUp(trip, left < -patience.slack ? .stoodStill : .silent)
            }
        }
    }

    private func patienceFor(_ trip: Trip) -> TimeInterval {
        if trip.isAnswered { return patience.nextAnswer * slower(trip.work) + onItsWay(trip) }
        let isLong = patience.longEvery > 0 && silent % patience.longEvery == patience.longEvery - 1
        guard isLong else { return patience.firstAnswer + onItsWay(trip) }
        return max(patience.longFirstAnswer, patience.firstAnswer, pageOwed(trip) ?? 0) + onItsWay(trip)
    }

    /// What the page a fetch goes on with may take. Only the long tries have it: the others tell a line that is dead.
    private func pageOwed(_ trip: Trip) -> TimeInterval? {
        trip.work == .fetch && isInPage && !trip.isAnswered ? patience.nextAnswer * slower(.fetch) : nil
    }

    /// How long what a send carries may be on its way: nothing is heard of it before all of it is there.
    private func onItsWay(_ trip: Trip) -> TimeInterval {
        (Double(trip.records) * patience.perRecord + Double(trip.bytes) / patience.bytesPerSecond) * slower(trip.work)
    }

    private func slower(_ work: SyncWork) -> Double { pow(2, Double(min(slow[work] ?? 0, patience.doublings))) }

    private func hangs(_ trip: Trip, _ sign: SyncSign) -> Bool {
        guard handling == 0, !trip.isGivenUp else { return false }
        let silence = clock.now - trip.heard
        if sign.isPlain { return silence >= (trip.isAnswered ? patience.quiet : patience.young) }
        // iCloud has answered in this very try: that the network lives is no news, and a page may be long on its way. (That
        // the path is another one is: what is on its way over the old one may never arrive.)
        if trip.isAnswered { return silence >= (sign == .path ? patience.quiet : patience.longQuiet) * slower(trip.work) }
        // (Where that is longer than its patience, patience ends it first, and it counts as the silent one it was.)
        return silence >= patience.young * pow(2, Double(min(drops, 10))) + (sign == .path ? 0 : onItsWay(trip))
    }

    private func giveUp(_ trip: Trip, _ ending: SyncTry.Ending) async {
        guard trips[trip.work] === trip, !trip.isGivenUp else { return }
        trip.isGivenUp = true
        let silence = clock.now - trip.heard
        await road.giveUp(trip.work)
        // It may have ended well in that very moment: then there is nothing to try again.
        if trip.endedWell { return finish(trip, Outcome(ending: .done, endedWell: true)) }
        let hadAPagesTime = pageOwed(trip).map { silence >= $0 } ?? false
        switch ending {
        case .silent where trip.isAnswered || trip.bytes > 0 || hadAPagesTime: slow[trip.work, default: 0] += 1
        case .dropped(let sign) where !sign.isPlain && (trip.isAnswered || trip.bytes > 0): slow[trip.work, default: 0] += 1
        default: break
        }
        let trouble = SyncTrouble.silence(for: silence)
        finish(trip, Outcome(ending: ending, trouble: trouble, thrown: trouble))
    }

    private func finish(_ trip: Trip, _ outcome: Outcome) {
        guard trips[trip.work] === trip else { return }
        trips[trip.work] = nil
        trip.watch?.cancel()
        let over = trip.over
        trip.over = nil
        over?.resume(returning: outcome)
    }

    // MARK: - What the road tells

    public func handle(_ event: TransportEvent) async {
        switch event {
        case .willFetch: begins(.fetch)
        case .willSend: begins(.send)
        case .didFetch(let trouble): if ends(.fetch, trouble) { return }
        case .didSend(let trouble): if ends(.send, trouble) { return }
        case .fetched, .owed: answered(.fetch)
        case .sent: answered(.send)
        case .zoneLost: // found by either (T11)
            answered(.fetch)
            answered(.send)
        case .account: break
        }
        await tell(event)
    }

    public func recordToSend(_ key: SyncKey) async -> OutgoingRecord? {
        guard let brain else { return nil }
        handling += 1
        let record = await brain.recordToSend(key)
        handling -= 1
        if let trip = trips[.send] {
            trip.heard = clock.now
            trip.records += record == nil ? 0 : 1
            trip.bytes += record?.roughSize ?? 0
        }
        return record
    }

    /// iCloud answered the road something that is no event of the brain's.
    public func heardFromICloud(_ work: SyncWork) async { answered(work) }

    private func begins(_ work: SyncWork) {
        open.insert(work)
        trips[work]?.hasBegun = true
        trips[work]?.heard = clock.now
    }

    /// Whether the end is kept from the brain for now: trouble in a try of ours, after which another may follow.
    private func ends(_ work: SyncWork, _ trouble: SyncTrouble?) -> Bool {
        if trouble == nil { slow[work] = 0 }
        guard let trip = trips[work] else {
            // The road synced by itself (T14): told as it is.
            open.remove(work)
            return false
        }
        if let trouble {
            trip.toldLate = isLate(trip)
            trip.told = trouble
            return true
        }
        trip.heard = clock.now
        trip.told = nil
        trip.endedWell = true
        // A send that had nothing to send ends well without a word from iCloud.
        if work == .fetch { answered(work) }
        open.remove(work)
        return false
    }

    private func answered(_ work: SyncWork) {
        silent = 0
        drops = 0
        heardAtLast()
        guard let trip = trips[work] else { return }
        trip.isAnswered = true
        trip.records = 0
        trip.bytes = 0
        trip.heard = clock.now
    }

    private func end(_ work: SyncWork, _ trouble: SyncTrouble) async {
        open.remove(work)
        guard !isStopped else { return }
        await tell(work == .fetch ? .didFetch(error: trouble) : .didSend(error: trouble))
    }

    // MARK: - One event at a time (T1)

    /// The brain is handling something, or waits its turn to: nothing is given up in the middle of it.
    private var handling = 0
    private var isTelling = false
    private var tellers: [CheckedContinuation<Void, Never>] = []

    private func tell(_ event: TransportEvent) async {
        guard let brain else { return }
        handling += 1
        if isTelling { await withCheckedContinuation { tellers.append($0) } } else { isTelling = true }
        await brain.handle(event)
        if tellers.isEmpty { isTelling = false } else { tellers.removeFirst().resume() }
        handling -= 1
        for trip in trips.values { trip.heard = clock.now }
    }

    // MARK: - Turns and waits

    private var taken: Set<SyncWork> = []
    private var line: [SyncWork: [CheckedContinuation<Void, Never>]] = [:]

    private func takeTurn(_ work: SyncWork) async {
        guard taken.contains(work) else {
            taken.insert(work)
            return
        }
        await withCheckedContinuation { line[work, default: []].append($0) }
    }

    private func giveTurn(_ work: SyncWork) {
        // Handed straight to the next in line: the turn stays taken.
        if line[work]?.isEmpty ?? true { taken.remove(work) } else { line[work]?.removeFirst().resume() }
    }

    private final class Rest: @unchecked Sendable {
        let isBinding: Bool
        var over: CheckedContinuation<Void, Never>?
        var timer: Task<Void, Never>?
        init(isBinding: Bool) { self.isBinding = isBinding }
    }

    private func rest(_ work: SyncWork, _ seconds: TimeInterval, isBinding: Bool) async {
        guard seconds > 0, !isStopped else { return }
        let rest = Rest(isBinding: isBinding)
        rests[work] = rest
        await withCheckedContinuation { over in
            rest.over = over
            rest.timer = Task {
                try? await clock.sleep(for: seconds)
                wake(work, rest)
            }
        }
    }

    private func wake(_ work: SyncWork, _ rest: Rest) {
        guard rests[work] === rest else { return }
        rests[work] = nil
        rest.timer?.cancel()
        let over = rest.over
        rest.over = nil
        over?.resume()
    }
}

extension OutgoingRecord {
    /// About how many bytes it is on its way to iCloud: enough to know how long that may take.
    var roughSize: Int { record.fields.values.reduce(300 + (system?.count ?? 0)) { $0 + $1.roughSize } }
}

private extension SyncValue {
    var roughSize: Int {
        switch self {
        case .string(let text), .digest(let text), .reference(let text): text.utf8.count
        case .data(let data): data.count
        case .referenceList(let names): names.reduce(0) { $0 + $1.utf8.count }
        case .int, .bool, .millis: 8
        }
    }
}
