import Foundation
import CoreLocation

/// The device's approximate location through Core Location (brief 80): permission while in use, reduced accuracy (a
/// town is plenty; `NSLocationDefaultAccuracyReduced` makes the prompt offer only that), one fix at a time, never
/// updates in the background. Made only once the person has switched Weather on (`CompanionWeather` creates it
/// lazily), so with the setting off, never asked, the app never touches Core Location.
///
/// **Not in a build that borrows the app's name** (round 44): a Debug build and the unit tests' host carry the real
/// app's bundle id, and on a Mac the location permission is kept by bundle id together with who signed it, so a
/// manager made there may be what lost the real app's. `HeldBackLocationSource` stands in for this one on such a run,
/// unless a launch argument says otherwise (`mayBeMade`). This is the one place that makes a `CLLocationManager`.
///
/// The fix is handed to the caller and forgotten: nothing here keeps, logs or sends it.
@MainActor
final class CoreLocationSource: NSObject, WeatherLocationSource {
    /// A fix that has not arrived by then has failed (the service backs off to the next time the app comes forward).
    static let fixTimeout: Duration = .seconds(30)

    private let manager: CLLocationManager
    /// The permission as last heard of, so the system telling the same one again is no news.
    private var known: WeatherAccess
    var accessChanged: (@MainActor () -> Void)?
    private var accessWaiters: [CheckedContinuation<WeatherAccess, Never>] = []
    private var fixWaiters: [CheckedContinuation<CLLocation, Error>] = []
    private var timeout: Task<Void, Never>?

    struct NoFix: Error, CustomStringConvertible {
        let reason: String
        var description: String { reason }
    }

    /// Whether `run` may make a `CLLocationManager`: on a Mac only the app people have, or a run told to ask for real
    /// (`-askLocationAtLaunch YES`). `isDevelopmentSigned`: a Release build made on this Mac, to measure it.
    nonisolated static func mayBeMade(_ run: LaunchLocationQuestion.Run, onMac: Bool = isMac,
                                      isDevelopmentSigned: Bool = SyncEnvironment.current.isDevelopment) -> Bool {
        guard onMac, run.build == .debug || run.isTestHost || isDevelopmentSigned else { return true }
        return LaunchLocationQuestion.optedIn(run.arguments) && !LaunchLocationQuestion.dryRun(run)
    }

    nonisolated static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// The device's location, or the stand-in where this run may not touch it.
    static func forThisRun(_ run: LaunchLocationQuestion.Run = .current) -> any WeatherLocationSource {
        mayBeMade(run) ? CoreLocationSource() : HeldBackLocationSource()
    }

    override init() {
        assert(Self.mayBeMade(.current), "this build would touch the real app's location permission")
        let manager = CLLocationManager()
        self.manager = manager
        known = Self.access(manager.authorizationStatus)
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.delegate = self
    }

    func access() -> WeatherAccess { Self.access(manager.authorizationStatus) }

    nonisolated static func access(_ status: CLAuthorizationStatus) -> WeatherAccess {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorizedAlways, .authorizedWhenInUse: .allowed
        @unknown default: .denied
        }
    }

    /// An answer that has not come by then ends the wait with the permission as it is (still not determined): with
    /// Location Services off, or a prompt the system never shows, no answer ever comes (round 32, brief 157).
    static let accessTimeout: Duration = .seconds(60)
    private var accessTimer: Task<Void, Never>?

    func requestAccess() async -> WeatherAccess {
        let current = access()
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            accessWaiters.append(continuation)
            guard accessWaiters.count == 1 else { return }
            manager.requestWhenInUseAuthorization()
            accessTimer = Task { [weak self] in
                try? await Task.sleep(for: Self.accessTimeout)
                guard !Task.isCancelled else { return }
                self?.finishAccess()
            }
        }
    }

    /// Hands every waiter the permission as it is now.
    private func finishAccess() {
        accessTimer?.cancel()
        accessTimer = nil
        let current = access()
        known = current
        let waiters = accessWaiters
        accessWaiters = []
        for waiter in waiters { waiter.resume(returning: current) }
    }

    func approximateLocation() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { continuation in
            fixWaiters.append(continuation)
            guard fixWaiters.count == 1 else { return }
            manager.requestLocation()
            timeout = Task { [weak self] in
                try? await Task.sleep(for: Self.fixTimeout)
                guard !Task.isCancelled else { return }
                self?.finishFix(.failure(NoFix(reason: "no location within \(Self.fixTimeout)")))
            }
        }
    }

    private func finishFix(_ result: Result<CLLocation, Error>) {
        timeout?.cancel()
        timeout = nil
        let waiters = fixWaiters
        fixWaiters = []
        for waiter in waiters { waiter.resume(with: result) }
    }

    private func authorizationChanged() {
        let current = access()
        // The delegate hears the current status as soon as it is set; only an answer ends the wait.
        if !accessWaiters.isEmpty {
            if current != .notDetermined { finishAccess() }
        } else if current != known {
            known = current
            accessChanged?()
        }
    }
}

extension CoreLocationSource: CLLocationManagerDelegate {
    // The manager was made on the main thread, so its delegate is called there.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { authorizationChanged() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        MainActor.assumeIsolated { finishFix(.success(last)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let code = (error as? CLError)?.code.rawValue ?? -1
        MainActor.assumeIsolated { finishFix(.failure(NoFix(reason: "Core Location error \(code)"))) }
    }
}

/// No location, no question and no `CLLocationManager`, for the runs that must leave the real app's permission alone
/// (`CoreLocationSource.mayBeMade`): it answers as a device that holds no answer.
@MainActor
final class HeldBackLocationSource: WeatherLocationSource {
    struct HeldBack: Error {}

    var accessChanged: (@MainActor () -> Void)?

    func access() -> WeatherAccess { .notDetermined }
    func requestAccess() async -> WeatherAccess { .notDetermined }
    func approximateLocation() async throws -> CLLocation { throw HeldBack() }
}
