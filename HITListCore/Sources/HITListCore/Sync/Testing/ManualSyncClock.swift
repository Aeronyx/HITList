#if DEBUG
import Foundation

/// The engine's patience on a clock the test moves by hand (`SyncClock`): nothing passes until `advance`, and what sleeps is
/// woken in the order of its moment, so a minute of silence takes no time and every run is the same run.
public final class ManualSyncClock: SyncClock, @unchecked Sendable {
    private struct Sleeper {
        var id: Int
        var until: TimeInterval
        var over: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var time: TimeInterval = 0
    private var sleepers: [Sleeper] = []
    private var cancelled: Set<Int> = []
    private var nextID = 0
    /// Sleeps no longer than this pass at once, moving the time on by themselves (the simulation: waits between two tries).
    private let passes: TimeInterval

    public init(passing: TimeInterval = 0) { passes = passing }

    public var now: TimeInterval { lock.withLock { time } }
    /// How many sleep now.
    public var asleep: Int { lock.withLock { sleepers.count } }
    /// How long until the first of them wakes.
    public var untilNext: TimeInterval? { lock.withLock { sleepers.map(\.until).min().map { $0 - time } } }

    public func sleep(for seconds: TimeInterval) async throws {
        if seconds <= passes {
            lock.withLock { time += max(0, seconds) }
            return
        }
        let id: Int = lock.withLock { nextID += 1; return nextID }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (over: CheckedContinuation<Void, any Error>) in
                let isCancelled: Bool = lock.withLock {
                    if cancelled.remove(id) != nil { return true }
                    sleepers.append(Sleeper(id: id, until: time + seconds, over: over))
                    return false
                }
                if isCancelled { over.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let over: CheckedContinuation<Void, any Error>? = lock.withLock {
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else {
                    cancelled.insert(id)
                    return nil
                }
                return sleepers.remove(at: index).over
            }
            over?.resume(throwing: CancellationError())
        }
    }

    /// The process stands still for that long (the app suspended, the device asleep): the time goes on and nobody is woken
    /// yet. The next `advance` wakes whoever is late, as the system does when the process runs again.
    public func standStill(for seconds: TimeInterval) { lock.withLock { time += seconds } }

    /// Moves the time on, waking whoever's moment comes, earliest first.
    public func advance(by seconds: TimeInterval) {
        let due: [Sleeper] = lock.withLock {
            time += seconds
            let due = sleepers.filter { $0.until <= time }.sorted { ($0.until, $0.id) < ($1.until, $1.id) }
            sleepers.removeAll { $0.until <= time }
            return due
        }
        for sleeper in due { sleeper.over.resume() }
    }
}
#endif
