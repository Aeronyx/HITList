import Foundation
import SwiftUI
import SwiftData
import UserNotifications
import UniformTypeIdentifiers
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Settings → About → "Copy diagnostics": a plain-text block to paste into a bug report. `text` is pure
/// (every field passed in); `current(storePath:context:)` gathers the live values.
struct Diagnostics: Equatable {
    var version: String
    var build: String
    var os: String
    var device: String
    var syncState: String
    var lastImport: Date?
    var lastExport: Date?
    var cloudKitEnvironment: String
    var storePath: String
    var notifications: String
    /// `AccountState.label`: "Signed in", "Not signed in", …
    var account: String = "not checked yet"
    /// `profileLine`: whether a profile exists and whether it has synced. Never its name or picture.
    var profile: String = "none on this device"

    var text: String {
        let stamp = Date.ISO8601FormatStyle(timeZone: .current)
        func time(_ date: Date?) -> String { date.map { $0.formatted(stamp) } ?? "never" }
        return """
            HITList \(version) (\(build))
            OS: \(os)
            Device: \(device)
            Sync: \(syncState)
            Last import: \(time(lastImport))
            Last export: \(time(lastExport))
            CloudKit environment: \(cloudKitEnvironment)
            Store: \(storePath)
            Notifications: \(notifications)
            iCloud account: \(account)
            Profile: \(profile)
            """
    }

    @MainActor
    static func current(storePath: String, context: ModelContext) async -> Diagnostics {
        let monitor = CloudSyncMonitor.shared
        let authorization = await NotificationScheduler.authorizationStatus()
        let reminders = NotificationScheduler.Settings().diagnosticsWords  // brief 214: Tasks with a time too
        return Diagnostics(
            version: AppInfo.version, build: AppInfo.build, os: AppInfo.osVersion, device: AppInfo.deviceModel,
            syncState: monitor.stateForReports.summary(),
            lastImport: monitor.lastImportAt, lastExport: monitor.lastExportAt,
            cloudKitEnvironment: environment,
            storePath: storePath,
            notifications: "\(NotificationStatus.authorizationText(authorization)), \(reminders)",
            account: AccountState.current.label,
            profile: profileLine(for: (try? ProfileStore(context: context).all()) ?? [], lastExport: monitor.lastExportAt))
    }

    /// "1 record, changed 2026-11-04T11:20:00-05:00, exported since": how many profile records this device
    /// holds and whether the last change has gone up to iCloud since (an export after it). Two or more
    /// records are two devices' profiles waiting for the merge after the next import.
    static func profileLine(for profiles: [Profile], lastExport: Date?) -> String {
        profileLine(records: profiles.count, updatedAt: profiles.map(\.updatedAt).max(), lastExport: lastExport)
    }

    static func profileLine(records: Int, updatedAt: Date?, lastExport: Date?) -> String {
        guard records > 0, let updatedAt else { return "none on this device" }
        let stamp = Date.ISO8601FormatStyle(timeZone: .current)
        let count = records == 1 ? "1 record" : "\(records) records (merged after the next import)"
        let synced: String
        if let lastExport { synced = lastExport >= updatedAt ? "exported since" : "not exported since" } else { synced = "never exported" }
        return "\(count), changed \(updatedAt.formatted(stamp)), \(synced)"
    }

    /// The CloudKit environment this build talks to and how it got here, "Production · TestFlight build 12"
    /// (`SyncEnvironment.current`). It used to say "Development (Mac)" for every Mac build, the TestFlight
    /// one included, which is Production.
    static var environment: String { SyncEnvironment.current.summary }

    /// Puts `text` on the general pasteboard.
    @MainActor
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    // MARK: Copy for Claude (brief 200; the round-39 security review, item 11; review round 1, finding 7)
    //
    // Universal Clipboard is kept on purpose: George copies on the iPhone and pastes into Claude on the Mac. What is
    // added: the copy leaves an iPhone's or iPad's pasteboard after ten minutes, and on the Mac it is marked concealed
    // for clipboard histories.

    /// How long Copy for Claude stays on an iPhone's or iPad's pasteboard: long enough to switch to Claude and paste.
    static let privateCopyLifetime: TimeInterval = 10 * 60

    #if os(iOS)
    /// Gone after `privateCopyLifetime`; not local only, so Universal Clipboard still carries it to the Mac.
    static func privateCopyOptions(now: Date) -> [UIPasteboard.OptionsKey: Any] {
        [.expirationDate: now.addingTimeInterval(privateCopyLifetime)]
    }

    /// Puts `text` on `pasteboard` for a few minutes (Copy for Claude's tasks).
    @MainActor
    static func copyPrivately(_ text: String, to pasteboard: UIPasteboard, now: Date = Date()) {
        pasteboard.setItems([[UTType.utf8PlainText.identifier: text]], options: privateCopyOptions(now: now))
    }
    #else
    /// The marker clipboard managers and history apps read as "don't show or keep this" (nspasteboard.org).
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// Puts `text` on `pasteboard` marked concealed, so clipboard history apps neither show nor keep it; Universal
    /// Clipboard still carries it (Copy for Claude's tasks).
    @MainActor
    static func copyPrivately(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: concealedType)
    }
    #endif
}

/// What a Paste button put in a field, and the pasteboard's change count at that moment (brief 200; the round-39
/// security review, item 4). After a successful Connect of the Stream ring the inbox link is taken off the pasteboard,
/// but only while the pasteboard still holds exactly what was pasted (its change count has not moved) and what was
/// pasted is the link that connected. The pasteboard's contents are never read for it, so no system "paste" notice
/// appears; a link pasted some other way (the field's own Paste, a shortcut) is left where it is.
struct PastedText: Equatable {
    let text: String
    let changeCount: Int

    func shouldClear(after connected: InboxLink, changeCount current: Int) -> Bool {
        current == changeCount && InboxLink(text) == connected
    }

    #if os(iOS)
    /// Empties `pasteboard` when `shouldClear`; whether it did.
    @MainActor @discardableResult
    func clearIfStillHeld(after connected: InboxLink, in pasteboard: UIPasteboard) -> Bool {
        guard shouldClear(after: connected, changeCount: pasteboard.changeCount) else { return false }
        pasteboard.items = []
        return true
    }
    #else
    /// Empties `pasteboard` when `shouldClear`; whether it did.
    @MainActor @discardableResult
    func clearIfStillHeld(after connected: InboxLink, in pasteboard: NSPasteboard) -> Bool {
        guard shouldClear(after: connected, changeCount: pasteboard.changeCount) else { return false }
        pasteboard.clearContents()
        return true
    }
    #endif
}
