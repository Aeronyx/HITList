import Foundation
import HITListCore

/// Keeps Development and Production apart on one device (brief 25, item 6).
///
/// Every build of HITList on a device shares one app group, so before this guard a build run from Xcode
/// (CloudKit Development) opened the same `HITList.store` as the TestFlight build (Production). CloudKit's
/// mirroring keeps its change tokens and per-record metadata in the store without saying which
/// environment they belong to: the Development build would then import Development records into the
/// store the Production build mirrors, and its own edits would reach only Development, so they never
/// appeared on the other devices. George's Mac store was mirrored by a Development build until the
/// TestFlight app replaced it on the same store.
///
/// So a Development build opens `HITList-Development.store` (and writes `sync-log-Development.jsonl`)
/// unless `HITLIST_STORE_SUFFIX` already names a side store. Production builds keep `HITList.store`.
enum SyncStoreGuard {
    static let suffixVariable = "HITLIST_STORE_SUFFIX"
    static let developmentSuffix = "Development"

    /// A launcher's suffix as every reader takes it: letters, digits and "-" (`ClaudeWire.cleanSuffix`, the rule
    /// `ModelContainerFactory.storeName` has always had), or nil. One rule for the store's file, this guard and the
    /// settings suite (round 37, the review of brief 177). Before, a suffix with any other character ("s_1") was "a
    /// side store was named" to the guard and to the suite, and no suffix at all to the store's name: a Development
    /// build so launched opened HITList.store itself, on CloudKit Development, the very mix this guard is for.
    static func validSuffix(_ raw: String?) -> String? { ClaudeWire.cleanSuffix(raw) }

    /// The suffix a build should use: Development's own, or nil to keep the current store name. Never for
    /// a TestFlight or App Store build: `SyncEnvironment.resolve` never calls one Development, and this is
    /// the second lock, since a side store there would open empty and look like every task was lost.
    static func isolationSuffix(environment: SyncEnvironment, processEnvironment: [String: String]) -> String? {
        guard environment.cloudKit == .development, !environment.channel.isDistribution else { return nil }
        if validSuffix(processEnvironment[suffixVariable]) != nil { return nil }
        return developmentSuffix
    }

    /// What the launch does about the variable, as a value: set it to Development's suffix, take away one no reader
    /// can use, or leave it.
    enum Settling: Equatable {
        case set(String)
        case clear
        case leave
    }

    static func settling(environment: SyncEnvironment, processEnvironment: [String: String]) -> Settling {
        if let suffix = isolationSuffix(environment: environment, processEnvironment: processEnvironment) { return .set(suffix) }
        if let raw = processEnvironment[suffixVariable], !raw.isEmpty, validSuffix(raw) == nil { return .clear }
        return .leave
    }

    /// Called in `HITListApp.init` before anything reads the store name, the settings or the sync log (after the
    /// Debug-only baked side store, which names a store of its own). Returns the suffix it set, if any. Whatever
    /// reads the variable afterwards sees it; the settings suite, which is named once, takes the same suffix from
    /// `isolationSuffix` itself (`AppGroup.settingsSuffix`), so it is right even if it is asked for first. A suffix
    /// no reader can use is taken away, so the readers that take the variable as it stands (the sync log, the
    /// widgets' snapshot, the share sheet's outbox) agree with the store's name and the suite: no suffix.
    @discardableResult
    static func isolateDevelopmentStore(environment: SyncEnvironment = .current,
                                        processEnvironment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        switch settling(environment: environment, processEnvironment: processEnvironment) {
        case .set(let suffix):
            setenv(suffixVariable, suffix, 1)
            return suffix
        case .clear:
            unsetenv(suffixVariable)
            return nil
        case .leave:
            return nil
        }
    }
}
