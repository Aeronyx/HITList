#if os(iOS)
import ActivityKit
import AVFAudio
import Observation
import UIKit

/// What this iPhone or iPad lets HITList do, for Settings → General → "On this iPhone" (brief 236): one line for each
/// thing that iOS switches on its own page and HITList has something behind. HITList can read these and not change them.
///
/// To add one: a function that turns the system's state into a `Line` (pure, so its words are tested), and that line in
/// `read()`.
@MainActor
@Observable
final class DevicePermissions {
    struct Line: Identifiable {
        let id: String
        let title: String
        let systemImage: String
        /// "On" or "Off": one short word, which the largest text leaves whole. Why it is off is the note's.
        let value: String
        /// What it is good for while it is on; what waits while it is off. Never a fault.
        let note: String
        /// For what iOS lets HITList ask from here: the row then asks. Nil: it only says how things stand.
        var ask: (@MainActor () async -> Void)?
    }

    private(set) var lines: [Line] = []

    init() { read() }

    /// Read again whenever the app comes forward: the switches are on iOS's page, not here.
    func read() {
        lines = [
            Self.backgroundRefresh(UIApplication.shared.backgroundRefreshStatus,
                                   lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled),
            Self.liveActivities(allowed: Self.allowsLiveActivities),
            Self.microphone(AVAudioApplication.shared.recordPermission),
        ]
    }

    static var allowsLiveActivities: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    static func backgroundRefresh(_ status: UIBackgroundRefreshStatus, lowPower: Bool) -> Line {
        let (value, note) = switch status {
        case .available: ("On", "Keeps widgets, reminders and sync fresh while HITList is closed")
        // Low Power Mode holds it back whatever the switch says, and gives it back by itself.
        case .denied where lowPower: ("Off", "Low Power Mode is on. Widgets, reminders and sync wait until you open HITList")
        case .restricted: ("Off", "Not allowed on this \(device). Widgets, reminders and sync wait until you open HITList")
        default: ("Off", "Widgets, reminders and sync wait until you open HITList")
        }
        return Line(id: "background-refresh", title: "Background refresh", systemImage: "arrow.clockwise", value: value, note: note)
    }

    static func liveActivities(allowed: Bool) -> Line {
        Line(id: "live-activities", title: "Live Activities", systemImage: "platter.filled.bottom.iphone", value: allowed ? "On" : "Off",
             note: allowed ? "Show on Lock Screen, in a task's menu, keeps it in sight" : "No task can be shown on the Lock Screen")
    }

    static func microphone(_ permission: AVAudioApplication.recordPermission) -> Line {
        var line = Line(id: "microphone", title: "Microphone", systemImage: "mic", value: "Off",
                        note: "Quick add can't write down a task you speak")
        if permission == .granted {
            line = Line(id: line.id, title: line.title, systemImage: line.systemImage, value: "On", note: "Quick add writes down a task you speak")
        } else if permission == .undetermined {
            line = Line(id: line.id, title: line.title, systemImage: line.systemImage, value: "Not asked",
                        note: "Quick add asks the first time you speak a task") { _ = await AVAudioApplication.requestRecordPermission() }
        }
        return line
    }

    /// "iPhone" or "iPad", as people call what they hold.
    static var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    static var title: String { "On this \(device)" }
    static var settingsTitle: String { "HITList in \(device) Settings…" }

    /// HITList's own page in iOS's Settings, where all of them are switched.
    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
#endif
