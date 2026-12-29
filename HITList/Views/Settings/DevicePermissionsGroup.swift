#if os(iOS)
import SwiftUI

/// Settings → General → "On this iPhone" (brief 236): what iOS lets HITList do here, and the way to the page that changes it.
struct DevicePermissionsGroup: View {
    @State private var permissions = DevicePermissions()
    @Environment(\.scenePhase) private var scenePhase
    /// A picture's own; nil: this device's, read again whenever the app comes forward.
    var lines: [DevicePermissions.Line]?

    var body: some View {
        HITGroup(DevicePermissions.title) {
            ForEach(lines ?? permissions.lines) { line in
                row(line).accessibilityIdentifier("settings-device-\(line.id)")
            }
            HITMenuRow(DevicePermissions.settingsTitle, systemImage: "gearshape") { DevicePermissions.openSettings() }
                .accessibilityIdentifier("settings-device-open")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { permissions.read() }
        }
    }

    @ViewBuilder
    private func row(_ line: DevicePermissions.Line) -> some View {
        if let ask = line.ask {
            HITMenuRow(line.title, subtitle: line.note, systemImage: line.systemImage, value: line.value) {
                Task {
                    await ask()
                    permissions.read()
                }
            }
        } else {
            HITMenuRow(line.title, subtitle: line.note, systemImage: line.systemImage, value: line.value)
        }
    }
}
#endif
