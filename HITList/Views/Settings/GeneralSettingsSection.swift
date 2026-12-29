import SwiftUI
import SwiftData

/// Settings → General: where the iPhone opens, the first day of the week and the app icon badge (deleting always asks
/// since brief 213, so "Confirm before deleting" went; its stored value is left where it lies and read nowhere; calendar events have their own page since brief 136, `CalendarSettingsPage`). Keys in `SettingsPreferences.swift`. No header: the page's
/// title says General (the Mac adds the keyboard shortcuts under it; iPhone and iPad what iOS lets HITList do, `DevicePermissionsGroup`).
struct GeneralSettingsSection: View {
    @Environment(\.modelContext) private var context

    @AppStorage(Preferences.startTab, store: AppGroup.defaults) private var startTab = Preferences.startTabDefault
    @AppStorage(Preferences.weekStart, store: AppGroup.defaults) private var weekStart = Preferences.weekStartDefault
    @AppStorage(Preferences.showBadge, store: AppGroup.defaults) private var showBadge = Preferences.showBadgeDefault

    var body: some View {
        HITGroup {
            #if os(iOS)
            // `trailing:` spelled out: a bare trailing closure picks HITMenuRow's action initializer.
            HITMenuRow("Start screen", subtitle: Self.startScreenNote, systemImage: "house", trailing: {
                Menu {
                    // Read through startTabValue so a stored "browse" (no longer a tab) ticks Today.
                    Picker("Start screen", selection: Binding(get: { Preferences.startTabValue(startTab).rawValue },
                                                              set: { startTab = $0 })) {
                        ForEach(Preferences.startScreenChoices) { tab in Text(tab.title).tag(tab.rawValue) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    MenuValueLabel(text: Preferences.startTabValue(startTab).title)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityIdentifier("settings-start-screen")
            })
            #endif
            HITMenuRow("Week starts on", systemImage: "calendar", trailing: {
                Menu {
                    Picker("Week starts on", selection: $weekStart) {
                        ForEach(Preferences.weekStartChoices, id: \.self) { choice in
                            Text(Preferences.weekStartLabel(choice)).tag(choice)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    MenuValueLabel(text: Preferences.weekStartLabel(weekStart))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityIdentifier("settings-week-start")
            })
            Toggle(isOn: $showBadge) {
                HITMenuRowLabel("App icon badge", subtitle: "Counts overdue and today's open tasks",
                                systemImage: "app.badge")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("settings-badge")
            .onChange(of: showBadge) { _, on in
                Task {
                    if on, !(await NotificationScheduler.requestPermission()) { showBadge = false }
                    await NotificationScheduler.reschedule(context: context, reason: "badge setting")
                }
            }
        }
        // Brief 98: the quick add guide, a page on iPhone and iPad, shown below the row on the Mac.
        QuickAddGuideSettingsRow()
        #if os(iOS)
        DevicePermissionsGroup()
        #endif
    }

    /// Under Start screen (it was the group's footer).
    static let startScreenNote = "Applies the next time HITList opens"
}
