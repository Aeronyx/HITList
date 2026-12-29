import SwiftUI
import SwiftData
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// Settings → Reminders: the choices (Reminders, Tasks with a time and its default reminder, the morning summary), then
/// at the foot "If reminders don't arrive": the system's side (the permission, a link to the system's settings, what is
/// scheduled) and a test notification, which matter only when something is wrong.
///
/// Brief 214: a task notifies for a reminder of its own ("!"); "Reminders" is the page's master switch (it was "Notify
/// at due time"), and "Tasks with a time", under it and off by default, also reminds at the time of every task that has
/// one, with "Default reminder" under it. The Mac's page is this view too, so the two read the same.
struct RemindersSettingsSection: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var notificationsEnabled = NotificationScheduler.isEnabled
    @State private var everyTimedTask = NotificationScheduler.remindsEveryTimedTask()
    @AppStorage(Preferences.defaultReminderOffsetMinutes, store: AppGroup.defaults)
    private var defaultOffset = Preferences.defaultReminderOffsetDefault
    @AppStorage(Preferences.morningSummaryEnabled, store: AppGroup.defaults)
    private var morningSummary = Preferences.morningSummaryEnabledDefault
    @AppStorage(Preferences.morningSummaryMinutes, store: AppGroup.defaults)
    private var morningMinutes = Preferences.morningSummaryMinutesDefault

    #if os(iOS)
    @AppStorage(Preferences.lockScreenFirst, store: AppGroup.defaults) private var lockScreenFirst = Preferences.lockScreenFirstDefault
    #endif

    /// The summary time for our time field (brief 99: it was the system's picker), stored as minutes after midnight.
    private var morningTime: PickerTime { Self.summaryTime(minutes: morningMinutes) }
    /// Rebuilds the field after its × (the summary always has a time), so it shows the stored one again.
    @State private var summaryFieldRevision = 0

    static func summaryTime(minutes: Int) -> PickerTime {
        let clamped = min(max(0, minutes), 24 * 60 - 1)
        return PickerTime(hour: clamped / 60, minute: clamped % 60)
    }

    static func summaryMinutes(_ time: PickerTime) -> Int { time.hour * 60 + time.minute }

    /// The field's width in the row: the widest time ("10:30 AM", 73 pt of Inter 17 on iPhone, 56 of 13 on the Mac) with
    /// the field's padding, its clock and its × (70 pt), growing with the text size.
    #if os(macOS)
    static let summaryFieldBaseWidth: CGFloat = 132
    #else
    static let summaryFieldBaseWidth: CGFloat = 156
    #endif
    @ScaledMetric(relativeTo: .body) private var summaryFieldWidth = RemindersSettingsSection.summaryFieldBaseWidth
    static let summaryFieldMinWidth: CGFloat = 120
    @State private var authorization: UNAuthorizationStatus?
    @State private var scheduled = "…"
    @State private var testMessage: String?
    @State private var isSendingTest = false

    var body: some View {
        // No header: the page's title says Reminders.
        HITGroup(footer: Self.footer(remindersOn: notificationsEnabled, everyTimedTask: everyTimedTask)) {
            Toggle(isOn: Binding(get: { notificationsEnabled }, set: switchReminders)) {
                HITMenuRowLabel(Self.remindersTitle, subtitle: Self.remindersSubtitle, systemImage: "bell")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("settings-reminders")

            Toggle(isOn: Binding(get: { everyTimedTask }, set: switchTimedTasks)) {
                HITMenuRowLabel(Self.timedTasksTitle, subtitle: Self.timedTasksSubtitle, systemImage: "clock")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            // Under Reminders: nothing notifies while it is off.
            .disabled(!notificationsEnabled)
            .accessibilityIdentifier("settings-timed-tasks")

            if offersDefaultReminder {
                HITMenuRow(Self.defaultReminderTitle, subtitle: Self.defaultReminderSubtitle,
                           systemImage: "bell.badge", trailing: {
                    Menu {
                        Picker("Default reminder", selection: $defaultOffset) {
                            ForEach(Preferences.defaultReminderOffsetChoices, id: \.self) { minutes in
                                Text(Preferences.defaultReminderLabel(minutes: minutes)).tag(minutes)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        MenuValueLabel(text: Preferences.defaultReminderLabel(minutes: defaultOffset))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityIdentifier("settings-default-reminder")
                })
                .onChange(of: defaultOffset) { _, _ in Task { await rescheduleAndRefresh() } }
            }

            #if os(iOS)
            Toggle(isOn: $lockScreenFirst) {
                HITMenuRowLabel(Self.lockScreenTitle, subtitle: Self.lockScreenSubtitle, systemImage: LiveTaskButton.symbol)
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .disabled(!notificationsEnabled)
            .accessibilityIdentifier("settings-lock-screen-first")
            .onChange(of: lockScreenFirst) { _, on in
                // Switched on while iOS has Live Activities off for HITList, nothing would ever come of it.
                if on, !DevicePermissions.allowsLiveActivities { LiveTaskNotices.shared.show(.refused(.switchedOff)) }
                Task { await LiveTaskCenter.shared?.look() }
            }
            #endif

            Toggle(isOn: $morningSummary) {
                HITMenuRowLabel(Self.morningSummaryTitle, subtitle: Self.morningSummarySubtitle, systemImage: "sun.horizon")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("settings-morning-summary")
            .onChange(of: morningSummary) { _, on in
                Task {
                    if on, !(await NotificationScheduler.requestPermission()) { morningSummary = false }
                    await rescheduleAndRefresh()
                }
            }
            if morningSummary {
                HITMenuRow(Self.summaryTimeTitle, systemImage: "clock", trailing: {
                    // The cards' time field (`PickerTimeField`): type "8am", "7:30", "noon", then Return.
                    PickerTimeField(time: morningTime) { time in
                        if let time { morningMinutes = Self.summaryMinutes(time) } else { summaryFieldRevision += 1 }
                    }
                    .id(summaryFieldRevision)
                    // The title keeps its one line first; the field takes the rest, up to its width (on iPhone 16 that
                    // is 153 pt, room for "10:30 AM").
                    .frame(minWidth: Self.summaryFieldMinWidth, maxWidth: summaryFieldWidth)
                    .layoutPriority(-1)
                })
                .onChange(of: morningMinutes) { _, _ in Task { await rescheduleAndRefresh() } }
            }
        }

        HITGroup(Self.troubleTitle, footer: Self.troubleFooter(remindersOn: notificationsEnabled, everyTimedTask: everyTimedTask)) {
            HITMenuRow("Notifications", systemImage: "hand.raised",
                       value: NotificationStatus.authorizationText(authorization))
                .accessibilityIdentifier("settings-notification-authorization")
            HITMenuRow("Open system settings", systemImage: "gearshape", accessory: .chevron) { openSystemSettings() }
            HITMenuRow("Scheduled", systemImage: "clock.badge", value: scheduled)
                .accessibilityIdentifier("settings-notification-scheduled")
            HITMenuRow("Send a test notification", systemImage: "paperplane", accessory: .none) { sendTest() }
                .disabled(isSendingTest)
                .accessibilityIdentifier("settings-notification-test")
            if let testMessage {
                Text(testMessage)
                    .font(HITType.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .hitRowPadding()
            }
        }
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the system settings: the permission may have changed.
            if phase == .active { Task { await refresh() } }
        }
    }

    // MARK: Words (brief 214)

    static let remindersTitle = "Reminders"
    static let remindersSubtitle = "A task with a ! reminder notifies you"
    static let timedTasksTitle = "Tasks with a time"
    static let timedTasksSubtitle = "Every task with a time notifies you too"
    static let defaultReminderTitle = "Default reminder"
    static let defaultReminderSubtitle = "For timed tasks with no reminder of their own"
    #if os(iOS)
    /// Brief 236. Its alert is iOS's condition for a card that comes by itself.
    static let lockScreenTitle = "Show on the Lock Screen first"
    static let lockScreenSubtitle = "A task with a time and a ! reminder appears there an hour before, with one alert"
    #endif
    static let morningSummaryTitle = "Morning summary"
    static let morningSummarySubtitle = "Today's and overdue tasks, once a day"
    static let summaryTimeTitle = "Summary time"
    static let troubleTitle = "If reminders don't arrive"

    /// "Default reminder" is offered only while both switches are on: it applies to the tasks "Tasks with a time" adds.
    static func offersDefaultReminder(remindersOn: Bool, everyTimedTask: Bool) -> Bool { remindersOn && everyTimedTask }

    private var offersDefaultReminder: Bool {
        Self.offersDefaultReminder(remindersOn: notificationsEnabled, everyTimedTask: everyTimedTask)
    }

    /// The first group's footer: how a task comes to notify as the switches stand, then the device and the summary. A
    /// Flipboard switch's time is its reminder: said while "Tasks with a time" is off (on, the default applies to it).
    /// While Reminders is off no task notifies (the morning summary is a switch of its own), so it says only that (brief
    /// 214, review B1).
    static func footer(remindersOn: Bool, everyTimedTask: Bool) -> String {
        guard remindersOn else { return "No task notifies you until Reminders is on. The summary skips a day with nothing due." }
        return (everyTimedTask
            ? "A task's own reminder wins over the default. "
            : "Type ! in quick add to give a task a reminder. A Flipboard switch with a time reminds you at that time. ")
            + "Each device reminds you of the tasks it has synced. The summary skips a day with nothing due."
    }

    /// "If reminders don't arrive"'s footer: with Reminders on and "Tasks with a time" off, the likeliest reason a task
    /// stayed quiet; nothing otherwise.
    static func troubleFooter(remindersOn: Bool, everyTimedTask: Bool) -> String? {
        guard remindersOn, !everyTimedTask else { return nil }
        return "A Flipboard switch aside, a task with a time and no reminder of its own notifies you only while Tasks with a time is on."
    }

    /// The first group's rows as they read (title, subtitle), in order: what a hosted test checks on the Mac and the
    /// iPhone, where this one view is the page.
    static func rows(remindersOn: Bool, everyTimedTask: Bool, morningSummary: Bool) -> [(title: String, subtitle: String?)] {
        var rows: [(title: String, subtitle: String?)] = [(remindersTitle, remindersSubtitle),
                                                         (timedTasksTitle, timedTasksSubtitle)]
        if offersDefaultReminder(remindersOn: remindersOn, everyTimedTask: everyTimedTask) {
            rows.append((defaultReminderTitle, defaultReminderSubtitle))
        }
        #if os(iOS)
        rows.append((lockScreenTitle, lockScreenSubtitle))
        #endif
        rows.append((morningSummaryTitle, morningSummarySubtitle))
        if morningSummary { rows.append((summaryTimeTitle, nil)) }
        return rows
    }

    /// "Reminders" switched by hand: on asks for the system's permission first (through `whileAsking`) and stays off on
    /// a no; either way the choice is stored, so it is kept.
    private func switchReminders(_ on: Bool) {
        notificationsEnabled = on
        Task {
            if on, !(await NotificationScheduler.requestPermission()) { notificationsEnabled = false }
            NotificationScheduler.isEnabled = notificationsEnabled
            await rescheduleAndRefresh()
            #if os(iOS)
            await LiveTaskCenter.shared?.look() // what would appear on the Lock Screen by itself goes with it
            #endif
        }
    }

    /// "Tasks with a time" switched by hand: it asks nothing of the system, since Reminders is on.
    private func switchTimedTasks(_ on: Bool) {
        everyTimedTask = on
        NotificationScheduler.setRemindsEveryTimedTask(on)
        Task { await rescheduleAndRefresh() }
    }

    private func refresh() async {
        authorization = await NotificationScheduler.authorizationStatus()
        // Never chosen here while the system already allows notifications: Reminders is on (brief 214, item 2).
        if await NotificationScheduler.adoptGrantedPermission(center: NotificationScheduler.SystemPermissionAsking()) {
            notificationsEnabled = true
        }
        scheduled = await NotificationScheduler.pendingSummary()
    }

    private func rescheduleAndRefresh() async {
        await NotificationScheduler.reschedule(context: context, reason: "settings")
        await refresh()
    }

    private func sendTest() {
        isSendingTest = true
        Task {
            let result = await NotificationScheduler.sendTest()
            testMessage = result.message
            isSendingTest = false
            await refresh()
            // The test has gone out (or not) by now; show the count without it.
            try? await Task.sleep(for: .seconds(NotificationScheduler.testDelay + 1))
            await refresh()
        }
    }

    private func openSystemSettings() {
        #if os(iOS)
        let url = URL(string: UIApplication.openNotificationSettingsURLString)
        #else
        let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        #endif
        if let url { openURL(url) }
    }
}

/// The label of a Menu in a settings row: the current value in grey with an up-down chevron, like a
/// pop-up button drawn in the design system's colours.
struct MenuValueLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: HITSpacing.xs) {
            Text(text)
                .font(HITType.body)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(Theme.secondaryText)
        .contentShape(Rectangle())
    }
}
