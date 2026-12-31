import Foundation

/// Time as the engine's patience counts it: seconds that only go forward, through a device's sleep and an app's suspension
/// too. The tests hold one they move by hand (`ManualSyncClock`).
public protocol SyncClock: Sendable {
    var now: TimeInterval { get }
    /// Returns once `seconds` have passed, or throws when the task is canceled first.
    func sleep(for seconds: TimeInterval) async throws
}

public struct SystemSyncClock: SyncClock {
    private static let start = ContinuousClock.now

    public init() {}

    public var now: TimeInterval { Self.start.duration(to: ContinuousClock.now).seconds }

    public func sleep(for seconds: TimeInterval) async throws {
        // A little leeway, so that the system can let the timer fall in with others; never so much that a wait grows long.
        try await Task.sleep(for: .seconds(max(0, seconds)), tolerance: .seconds(min(0.5, max(0, seconds) * 0.1)), clock: .continuous)
    }
}

extension Duration {
    /// The same in seconds, as `SyncClock` counts.
    public var seconds: TimeInterval { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
