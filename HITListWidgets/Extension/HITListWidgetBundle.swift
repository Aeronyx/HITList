import SwiftUI
import WidgetKit

/// HITList's widgets (brief 74). Each reads the snapshot the app writes (`WidgetSnapshotStore`) and asks
/// HITListCore's `WidgetContent` what to show at each moment of its timeline. On iPhone and iPad a task's Live Activity
/// (`LiveTaskWidget`) as well, which has no timeline and no snapshot.
@main
struct HITListWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        UpcomingWidget()
        FlipboardWidget()
        #if os(iOS)
        LiveTaskWidget()
        #endif
    }
}
