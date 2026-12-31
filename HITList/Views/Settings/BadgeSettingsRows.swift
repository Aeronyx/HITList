import SwiftUI
import SwiftData

/// Settings → General → "App icon badge" (round 45): the number of tasks due today on HITList's icon, on unless it is switched off,
/// and "Include overdue tasks" under it. Where the system draws no number, a row under them says so and leads to its page.
struct BadgeSettingsRows: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Preferences.showBadge, store: AppGroup.defaults) private var isOn = Preferences.showBadgeDefault
    @AppStorage(Preferences.badgeIncludesOverdueKey, store: AppGroup.defaults) private var includesOverdue = Preferences.badgeIncludesOverdueDefault
    @State private var standing = IconBadge.Standing.shows
    /// A picture's own; nil: this device's, read again whenever the app comes forward.
    var shown: IconBadge.Standing?

    static let title = "App icon badge"
    static let subtitle = "How many tasks are due today"
    static let overdueTitle = "Include overdue tasks"

    var body: some View {
        Toggle(isOn: $isOn) {
            HITMenuRowLabel(Self.title, subtitle: Self.subtitle, systemImage: "app.badge")
        }
        .toggleStyle(.hit)
        .hitRowPadding()
        .accessibilityIdentifier("settings-badge")
        .onChange(of: isOn) { _, on in apply(asking: on) }
        .task { await read() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the system's page.
            if phase == .active { apply(asking: false) }
        }

        Toggle(isOn: $includesOverdue) {
            HITMenuRowLabel(Self.overdueTitle, systemImage: "calendar.badge.exclamationmark")
        }
        .toggleStyle(.hit)
        .hitRowPadding()
        .disabled(!isOn)
        .accessibilityIdentifier("settings-badge-overdue")
        .onChange(of: includesOverdue) { _, _ in apply(asking: false) }

        if isOn, let line = Self.line(for: shown ?? standing) {
            HITMenuRow(line.title, subtitle: line.subtitle, systemImage: "exclamationmark.circle", iconTint: HITColor.dueTomorrow,
                       accessory: line.asks ? .none : .chevron) {
                if line.asks { apply(asking: true) } else if let url = NotificationStatus.systemSettingsURL { openURL(url) }
            }
            .accessibilityIdentifier("settings-badge-standing")
        }
    }

    /// Why there is no number although the switch is on; nil where there is one.
    static func line(for standing: IconBadge.Standing) -> (title: String, subtitle: String, asks: Bool)? {
        switch standing {
        case .shows: nil
        case .notAsked: ("Allow notifications…", "The icon can't show a number without them", true)
        case .refused: ("Notifications are off for HITList", "The icon can't show a number without them. Allow them in \(NotificationStatus.systemSettingsName)", false)
        case .badgesOff: ("Badges are off for HITList", "Switch them on in \(NotificationStatus.systemSettingsName)", false)
        }
    }

    /// The number follows at once. `asking`: the switch, or the row, was pressed by hand: that is when the system may ask.
    private func apply(asking: Bool) {
        Task {
            if asking, await IconBadge.standing() == .notAsked { _ = await NotificationScheduler.requestPermission() }
            await NotificationScheduler.reschedule(context: context, reason: "badge setting")
            await read()
        }
    }

    private func read() async { standing = await IconBadge.standing() }
}
