import Foundation
import OSLog
import UserNotifications
#if os(macOS)
import AppKit
#endif

/// The icon itself (round 45): puts the number on it, and says whether the system lets HITList do that.
///
/// - **iPhone and iPad**: the number is the notification center's, and iOS draws it only for an app that may send notifications,
///   with "Badges" on in its page of Settings. `BadgePlan.changes` go to it as requests, so the number is right with HITList closed.
/// - **Mac**: the Dock's tile, which belongs to the running app. It needs no permission (tried on macOS 27.3 with an app that had
///   never asked for one), and it goes with HITList when that quits: with nobody to keep it right there is no number. The app
///   stays open behind its closed window, and hears of midnight itself. macOS leaves it out only for an app whose notifications or
///   badges somebody has switched off.
///
/// The icon is the device's: only the scheduler reaches it, and only in a launch that owns that (`NotificationScheduler.ownsReminders`).
@MainActor
enum IconBadge {
    /// What the system says about a number on HITList's icon here.
    enum Standing: Equatable {
        case shows
        /// iOS has never been asked for notifications.
        case notAsked
        /// Notifications are off for HITList.
        case refused
        /// Notifications are on, and the number alone is switched off.
        case badgesOff
    }

    nonisolated static func standing(_ authorization: UNAuthorizationStatus, badges: UNNotificationSetting) -> Standing {
        switch authorization {
        case .denied: return .refused
        case .notDetermined:
            #if os(macOS)
            return .shows // the Dock asks nobody
            #else
            return .notAsked
            #endif
        default: return badges == .disabled ? .badgesOff : .shows
        }
    }

    static func standing() async -> Standing {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return standing(settings.authorizationStatus, badges: settings.badgeSetting)
    }

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "notifications")
    /// The last number put there, for the log: one line for each change.
    private static var last: Int?

    /// Every pass puts the number there, the same one too: a request of ours, or a switch in Settings, may have changed it since.
    static func show(_ count: Int) async {
        #if os(macOS)
        await clearEarlierBuildsNumber()
        let label = count > 0 ? String(count) : nil
        if NSApp?.dockTile.badgeLabel != label { NSApp?.dockTile.badgeLabel = label }
        #else
        do {
            try await UNUserNotificationCenter.current().setBadgeCount(count)
        } catch {
            log.error("Setting the badge failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        #endif
        guard count != last else { return }
        last = count
        log.info("Badge: \(count)")
    }

    #if os(macOS)
    private static var clearedEarlier = false

    /// Until 1.0.3 the Mac's number was the notification center's too, which keeps it with HITList quit.
    private static func clearEarlierBuildsNumber() async {
        guard !clearedEarlier else { return }
        clearedEarlier = true
        try? await UNUserNotificationCenter.current().setBadgeCount(0)
    }
    #endif
}
