#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

/// The Live Activity itself (brief 236): one task, put on the Lock Screen from its menu. The app starts, changes and ends it
/// (`LiveTaskCenter`); its forms are `LiveTaskViews`.
struct LiveTaskWidget: Widget {
    /// An activity has no timeline, where the widgets register Inter.
    init() { WidgetFonts.register() }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiveTaskAttributes.self) { context in
            let task = LiveTask(context)
            LiveTaskLockScreenView(task: task)
                .activityBackgroundTint(task.palette.background)
                .activitySystemActionForegroundColor(task.palette.text)
                .widgetURL(DeepLink.task(task.id).url)
        } dynamicIsland: { context in
            let task = LiveTask(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { LiveTaskExpandedLeading(task: task).padding(.leading, 6) }
                DynamicIslandExpandedRegion(.trailing) { LiveTaskExpandedTrailing(task: task).padding(.trailing, 6) }
                DynamicIslandExpandedRegion(.bottom) { LiveTaskExpandedBottom(task: task).padding(.horizontal, 6) }
            } compactLeading: {
                LiveTaskCompactLeading(task: task)
            } compactTrailing: {
                LiveTaskCompactTrailing(task: task)
            } minimal: {
                LiveTaskMinimal(task: task)
            }
            .widgetURL(DeepLink.task(task.id).url)
            .keylineTint(task.palette.accent)
        }
    }
}

private extension LiveTask {
    init(_ context: ActivityViewContext<LiveTaskAttributes>) {
        self.init(id: context.attributes.taskID, state: context.state,
                  now: context.state.moment(clock: Date(), isStale: context.isStale))
    }
}
#endif
