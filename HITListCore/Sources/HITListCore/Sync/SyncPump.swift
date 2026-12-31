import Foundation

/// When the app's engine asks for the next sync by itself (`dev/SYNC-ENGINE.md` section 6a, "the pump"): pure, so that
/// every wait can be read and tested.
public enum SyncPump {
    /// The waits after a change, and then after each sync that left something waiting or ended in trouble. A new change
    /// starts from the top.
    public static let ladder: [TimeInterval] = [1, 5, 30, 120, 600]
    /// While somebody can see the app and the system has a path, iCloud that can't be reached is tried again at least this
    /// often. (George's iPhone, 2026-12-30: after a quarter of an hour without an answer the next try was ten minutes away.)
    public static let longestInFront: TimeInterval = 30
    /// iCloud limits this device and names no time.
    public static let unnamedLimit: TimeInterval = 30
    /// How close together two syncs may be that only a sign of life asks for. The app's own relay answers every few seconds.
    public static let betweenSigns: TimeInterval = 10

    /// How long to wait, `step` tries after the last thing new. Longer where iCloud asked for longer, whoever looks.
    public static func wait(step: Int, trouble: SyncTrouble?, around: SyncSurroundings, ladder: [TimeInterval] = ladder) -> TimeInterval {
        var wait = ladder.isEmpty ? 0 : ladder[min(max(0, step), ladder.count - 1)]
        guard let trouble else { return wait }
        switch trouble.kind {
        case .network, .busy, .ended:
            if around.isInFront, around.isReachable { wait = min(wait, longestInFront) }
        case .limited:
            if trouble.retryAfter == nil { wait = max(wait, unnamedLimit) }
        case .account, .other:
            break
        }
        return max(wait, trouble.retryAfter ?? 0)
    }

    /// Whether a sign that the network lives again is a reason to sync now: something waits to go, or the last sync ended in
    /// trouble. A sync that is running is not asked again (`PatientTransport.sign` frees it if it hangs), and after an
    /// ordinary sign the last one asked for so must be a moment ago.
    public static func answers(_ sign: SyncSign, waiting: Int, trouble: SyncTrouble?, sinceLastSign: TimeInterval?) -> Bool {
        if trouble?.isBinding == true, sign != .person { return false }
        guard waiting > 0 || trouble != nil || sign.isAlwaysAReason else { return false }
        if sign == .answer, let sinceLastSign, sinceLastSign < betweenSigns { return false }
        return true
    }
}

extension SyncSign {
    /// Other devices may have changed something meanwhile, or somebody asked: a reason even when all was well.
    var isAlwaysAReason: Bool {
        switch self {
        case .front, .person: true
        // A push of the engine's own is answered with a sync by whoever hears it (`SyncEngine.syncWithin`); others are only
        // a sign that the network lives.
        case .push, .answer, .path, .unlocked: false
        }
    }
}
