import Foundation
import OSLog

/// The shared container for the store and settings, so widgets, App Intents and a Share extension
/// can read them later. The id must match `com.apple.security.application-groups` in the platform's
/// entitlements (project.yml for iOS, HITList-macOS.entitlements for macOS).
///
/// macOS uses the team-prefixed form. With `group.com.trammells.hitlist`, a signed Release build on
/// macOS 26 got "Unsatisfied entitlements: com.apple.security.application-groups" from
/// taskgated-helper and containermanagerd "REJECTED ... Group containers identifiers should be
/// prefixed by requestor's team ID", and the group's UserDefaults could not be read: the Mac team
/// provisioning profile Xcode generates does not carry app groups. Team-prefixed groups need no
/// profile entry on macOS. iOS requires the `group.` form.
enum AppGroup {
    #if os(macOS)
    static let id = "UC8N98H3RT.com.trammells.hitlist"
    #else
    static let id = "group.com.trammells.hitlist"
    #endif

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    /// Nil only when the app group entitlement is missing (e.g. a build signed without it).
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }

    /// The settings suite: the app group itself, or, for a run on a side store (`HITLIST_STORE_SUFFIX=<name>`, or a
    /// Development build's own store; see `ModelContainerFactory.storeName` and `settingsSuffix`), a suite of that
    /// store's own, so a session's probe or a Run from Xcode never changes George's real settings (the last Settings
    /// pane, a sticky card, the Stream ring's connection). TestFlight and App Store builds never have a suffix.
    static func suiteName(suffix: String?) -> String {
        guard let suffix, !suffix.isEmpty else { return id }
        return "\(id).\(suffix)"
    }

    /// App settings shared with future extensions. Falls back to `.standard` without the entitlement.
    /// The first access copies settings written by builds that predate the app group.
    static let defaults: UserDefaults = {
        let suffix = suiteSuffix
        let name = suiteName(suffix: suffix)
        guard containerURL != nil, let shared = UserDefaults(suiteName: name) else {
            log.error("App group \(id, privacy: .public) unavailable; using standard UserDefaults")
            return .standard
        }
        if carriesOldSettings(suffix: suffix) { migrateSettings(from: .standard, to: shared) }
        return shared
    }()

    /// The same settings, for what the app writes down for itself and no view shows: the text of an open card, which reminders were set,
    /// whether iCloud holds everything. SwiftUI brings every view that reads a setting (`@AppStorage`) up to date after each write through
    /// `defaults`, whichever key was written: the open list with all its rows, up to four times for one added task (round 46). Of a write
    /// through this second way in it does not hear. Reading gives the same through either; what a view shows is written through `defaults`.
    static let notes: UserDefaults = {
        guard defaults !== UserDefaults.standard, let second = UserDefaults(suiteName: suiteName(suffix: suiteSuffix)) else { return defaults }
        return second
    }()

    /// Which settings suite this process uses: the one its store has. Its launcher's (`HITLIST_STORE_SUFFIX`); in a
    /// process that hosts unit tests, one of the tests' own; otherwise the suffix the store guard gives this build
    /// (`SyncStoreGuard.isolationSuffix`: "Development" for a build run from Xcode, nothing for a TestFlight or App
    /// Store build, whose suite is the app group's own and holds which sync its store is on).
    ///
    /// A launcher's suffix counts only as the store's name takes it (`SyncStoreGuard.validSuffix`), and the guard's
    /// suffix is taken from the build itself, not from the environment variable the guard sets at launch (round
    /// 37, brief 177). The suite is named once, the first time anything asks for it, and until then
    /// `SyncRecovery.waitForPreviousInstance()` asked one line before the guard had run: a Development build
    /// launched with no suffix opened HITList-Development.store with the real app's settings, since round 11. In
    /// round 36 that became costly: three seconds into such a launch the Stream ring's inbox, finding no key under
    /// the Development store's name, wrote "not connected" into the real app's suite.
    ///
    /// The tests' own suite: on a Mac the Debug build that hosts the tests is in the real app's group, so
    /// with no suffix it read and could write the real app's settings: on 2026-11-20, hours after George's own Mac
    /// moved to the new sync, a test saw his store's preference and found "a move waiting", and any test that wrote a
    /// preference without naming its own suite would have written his (one moved a store back in a test, with its
    /// own suite, by care alone). No test can reach the real suite by default now.
    static func settingsSuffix(environment: [String: String], build: SyncEnvironment = .current) -> String? {
        if let suffix = SyncStoreGuard.validSuffix(environment[SyncStoreGuard.suffixVariable]) { return suffix }
        if environment["XCTestConfigurationFilePath"] != nil { return testsSuffix }
        return SyncStoreGuard.isolationSuffix(environment: build, processEnvironment: environment)
    }

    static let testsSuffix = "xctest"

    /// The suffix the suite was named for: settled once, the first time the suite or this is asked for.
    static let suiteSuffix: String? = settingsSuffix(environment: ProcessInfo.processInfo.environment)

    /// Whether the suite in use is the one this launch would name now that its store's suffix is settled.
    /// `HITListApp.init` checks it in a Debug build: false means something asked for the settings before the launch
    /// had said which store this is, and got another store's.
    static var suiteFollowsStore: Bool {
        follows(named: suiteSuffix, environment: ProcessInfo.processInfo.environment, build: .current)
    }

    /// The check itself: the suffix a suite was named for against what `environment` and `build` name now.
    static func follows(named: String?, environment: [String: String], build: SyncEnvironment) -> Bool {
        named == settingsSuffix(environment: environment, build: build)
    }

    /// Only the real store's suite takes what builds before the app group left in `.standard`. A side store's suite
    /// starts empty: on George's iPhone `.standard` still says "the default filters are seeded", so every UI test's
    /// fresh store there came up without its filters (round 35).
    static func carriesOldSettings(suffix: String?) -> Bool {
        suffix?.isEmpty ?? true
    }

    /// Settings that moved from `UserDefaults.standard` into the app group. UI state stays in `.standard`.
    static let migratedSettingKeys = [
        "disableCloudKit",
        TaskActions.didSeedDefaultsKey,
        NotificationScheduler.enabledKey,
        "backup.serverURL",
        "backup.automatic",
        "backup.intervalHours",
        "backup.lastAt",
    ]

    static let settingsMigratedKey = "appGroup.settingsMigrated"

    /// Copies each setting that exists in `old` and not yet in `new`, once.
    static func migrateSettings(from old: UserDefaults, to new: UserDefaults) {
        guard !new.bool(forKey: settingsMigratedKey) else { return }
        for key in migratedSettingKeys {
            if let value = old.object(forKey: key), new.object(forKey: key) == nil { new.set(value, forKey: key) }
        }
        new.set(true, forKey: settingsMigratedKey)
    }
}
