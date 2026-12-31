import Foundation
#if os(iOS)
import UIKit
#endif

/// iPhone and iPad: a sync begun while somebody looked ends although they look away (round 45, brief 240). iOS suspends an
/// app a few seconds after it is left, in the middle of whatever it asks: a request frozen there fails when the app runs
/// again, minutes or hours later, and a person who looks for ten seconds never saw the healthy try after a dead one. While
/// the engine is at work the system is asked for its half minute; it is given back the moment nothing is.
@MainActor
final class SyncAwake {
    /// Asks the system for time, with what to do when that runs out; the answer gives it back.
    private let ask: (_ over: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)?
    private var giveBack: (@MainActor () -> Void)?
    /// The system's time ran out during this stretch of work: not asked for again until the next.
    private var isSpent = false

    init(ask: @escaping (_ over: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)?) { self.ask = ask }

    var isHeld: Bool { giveBack != nil }

    func set(_ isAtWork: Bool) {
        guard isAtWork else {
            isSpent = false
            release()
            return
        }
        guard giveBack == nil, !isSpent else { return }
        giveBack = ask { [weak self] in
            self?.isSpent = true
            self?.release()
        }
    }

    private func release() {
        let giveBack = giveBack
        self.giveBack = nil
        giveBack?()
    }

    /// Whether there is an application to ask. There is none yet in the app's `init`, where the engine begins.
    private static var hasLaunched = false

    /// Said by the app's delegate as the launch ends: from here on the system can be asked, and an engine that began before is
    /// kept awake from now on.
    static func launched() {
        hasLaunched = true
        SyncEngine.shared?.holdAwake()
    }

    /// The app's: iOS's background time, never before `launched`. A Mac app is not suspended, and hosted tests leave the system
    /// alone.
    static func system(isTesting: Bool = SyncAppDelegateSupport.isTesting) -> SyncAwake {
        #if os(iOS)
        guard !isTesting else { return SyncAwake { _ in nil } }
        return SyncAwake { over in
            guard hasLaunched else { return nil }
            var id = UIBackgroundTaskIdentifier.invalid
            id = UIApplication.shared.beginBackgroundTask(withName: "Sync with iCloud") { MainActor.assumeIsolated { over() } }
            guard id != .invalid else { return nil }
            return { UIApplication.shared.endBackgroundTask(id) }
        }
        #else
        return SyncAwake { _ in nil }
        #endif
    }
}
