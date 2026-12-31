#if os(iOS)
import SwiftUI
import WidgetKit
import HITListCore

/// A task on the Lock Screen, in the Dynamic Island and in StandBy (brief 236), each form of it a view of its own so that
/// the hosted tests draw them too. `LiveTaskWidget`, in the extension, puts them where iOS wants them.
///
/// It is the app's row in a larger hand: the ring in the priority's colour, the title, its time in its due colour, its Group.
/// The ring is the widgets' button (`WidgetCompletionIntent`; a `Button`, never a `Toggle`), the rest opens the task.
struct LiveTask: Equatable {
    let id: UUID
    let state: LiveTaskAttributes.ContentState
    /// The moment it is drawn as of (`ContentState.moment`).
    let now: Date
    /// Its ring is a button. The hosted tests' pictures can't draw one.
    var isLive = true

    var palette: ThemePalette { ThemePalette.named(state.themeID) }
    var priority: Priority { Priority(clamping: state.priority) }
    /// P4's own colour all but disappears on a dark ground, as in the widgets.
    var ringColor: Color { priority == .p4 ? palette.secondaryText : priority.color }
    var when: LiveTaskWhen? { LiveTaskWhen(state, now: now) }
}

/// When the task is due, in words that stay true for as long as nothing draws them again: until its time, or midnight
/// (`ContentState.changesAt`).
struct LiveTaskWhen: Equatable {
    /// "3:00 PM", "Tomorrow 9:00 AM", "Friday".
    let text: String
    /// The same with less room: "3:00 PM", "Fri 9:00 AM", "Fri".
    let brief: String
    /// For the island beside the camera: "3:00", "Today", "Fri".
    let short: String
    let systemImage: String
    let tint: Color
    let isLate: Bool

    init?(_ state: LiveTaskAttributes.ContentState, now: Date, calendar: Calendar = .current, locale: Locale = .current) {
        guard let due = state.due else { return nil }
        // Within half a day either side a time needs no day, and "Tomorrow" would be wrong once midnight has passed.
        let isNear = state.hasTime && abs(due.timeIntervalSince(now)) <= LiveTaskAttributes.ContentState.longestShown
        let format = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        text = isNear ? DueFormatter.timeText(for: due, calendar: calendar, locale: locale)
            : DueFormatter.text(for: due, hasTime: state.hasTime, now: now, calendar: calendar)
        short = if isNear {
            due.formatted(format.hour(.defaultDigits(amPM: .omitted)).minute())
        } else if calendar.isDate(due, inSameDayAs: now) {
            "Today"
        } else {
            due.formatted(abs(due.timeIntervalSince(now)) < 6 * 86_400 ? format.weekday(.abbreviated) : format.month(.defaultDigits).day())
        }
        brief = isNear ? text : state.hasTime ? "\(short) \(DueFormatter.timeText(for: due, calendar: calendar, locale: locale))" : short
        systemImage = state.isRecurring ? "repeat" : isNear ? "clock" : "calendar"
        tint = HITColor.due(due, hasTime: state.hasTime, now: now, calendar: calendar)
        isLate = DueFormatter.isOverdue(due, hasTime: state.hasTime, isCompleted: false, now: now, calendar: calendar)
    }
}

// MARK: - The Lock Screen, and StandBy, which draws the same view at twice its size

struct LiveTaskLockScreenView: View {
    let task: LiveTask

    /// The HIG's 14 pt for the Lock Screen, and a little more at the sides, where the card's corners turn.
    static let margin: CGFloat = 16
    static let ringSize: CGFloat = 26
    static let ringGap: CGFloat = 12

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            LiveTaskCheck(task: task, size: Self.ringSize)
                .padding(.trailing, Self.ringGap - LiveTaskCheck.outset(Self.ringSize))
            VStack(alignment: .leading, spacing: 4) {
                LiveTaskTitle(task: task, font: HITType.headline)
                LiveTaskMeta(task: task)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, Self.margin - LiveTaskCheck.outset(Self.ringSize))
        .padding(.trailing, Self.margin)
        .padding(.vertical, 14)
        // iOS cuts a card at 160 pt: past this size two lines of title and the line under it no longer fit.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .privacySensitive()
    }
}

/// The ring, or the filled check once the task is done; a button of at least 44 pt.
struct LiveTaskCheck: View {
    let task: LiveTask
    let size: CGFloat

    static let target: CGFloat = 44
    /// The target's room around the ring.
    static func outset(_ size: CGFloat) -> CGFloat { max(0, (target - size) / 2) }

    var body: some View {
        if task.isLive, !task.state.isDone {
            Button(intent: WidgetCompletionIntent(taskID: task.id, due: task.state.due, hasTime: task.state.hasTime,
                                                  action: .complete, widget: LiveTaskWords.widget)) { ring }
                .buttonStyle(.plain)
                .accessibilityLabel("Complete \(task.state.title)")
        } else {
            ring.accessibilityHidden(true)
        }
    }

    private var ring: some View {
        LiveTaskRing(task: task, size: size)
            .frame(width: Self.target, height: Self.target)
            .contentShape(Rectangle())
    }
}

struct LiveTaskRing: View {
    let task: LiveTask
    let size: CGFloat

    var body: some View {
        Image(systemName: task.state.isDone ? "checkmark.circle.fill" : "circle")
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(task.ringColor)
            .frame(width: size, height: size)
    }
}

struct LiveTaskTitle: View {
    let task: LiveTask
    let font: Font

    var body: some View {
        Text(task.state.title)
            .font(font)
            .strikethrough(task.state.isDone)
            .foregroundStyle(task.state.isDone ? task.palette.secondaryText : task.palette.text)
            .lineLimit(2)
            // Two lines where it needs them, whatever height the island offers.
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(LiveTaskWords.spoken(task))
    }
}

/// The time in its due colour, and the Group at the trailing end, as a row's second line has them. Where the line is too
/// narrow the Group is shortened, and left out before it is only a letter: the time is what the card is for.
struct LiveTaskMeta: View {
    let task: LiveTask

    static let shortestGroup: CGFloat = 84

    var body: some View {
        if let when = task.when {
            ViewThatFits(in: .horizontal) {
                line(when) { LiveTaskGroup(task: task).fixedSize() }
                line(when) { LiveTaskGroup(task: task).frame(idealWidth: Self.shortestGroup, maxWidth: .infinity, alignment: .trailing) }
                line(when) { EmptyView() }
            }
            .lineLimit(1)
            // The title says it all (`LiveTaskWords.spoken`).
            .accessibilityHidden(true)
        } else {
            LiveTaskGroup(task: task).lineLimit(1).accessibilityHidden(true)
        }
    }

    private func line(_ when: LiveTaskWhen, @ViewBuilder group: () -> some View) -> some View {
        HStack(spacing: HITSpacing.s) {
            HStack(spacing: 4) {
                Image(systemName: when.systemImage).imageScale(.small)
                Text(when.text)
            }
            .font(HITType.subheadlineSemibold)
            .foregroundStyle(task.state.isDone ? task.palette.secondaryText : when.tint)
            .fixedSize()
            Spacer(minLength: 0)
            group()
        }
    }
}

struct LiveTaskGroup: View {
    let task: LiveTask

    var body: some View {
        if let name = task.state.groupName {
            HStack(spacing: 5) {
                Text(name)
                LiveTaskGroupDot(task: task)
            }
            .font(HITType.subheadline)
            .foregroundStyle(task.palette.secondaryText)
        }
    }
}

struct LiveTaskGroupDot: View {
    let task: LiveTask
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(Color(itemHex: task.state.groupColorHex ?? "#9A9A9A")).frame(width: size, height: size)
    }
}

// MARK: - The Dynamic Island

/// Beside the camera, leading: the ring.
struct LiveTaskCompactLeading: View {
    let task: LiveTask

    var body: some View {
        LiveTaskRing(task: task, size: 18)
            .padding(.leading, 3)
            .accessibilityLabel(LiveTaskWords.spoken(task))
            .privacySensitive()
    }
}

/// Beside the camera, trailing: the time, or the Group's dot for a task without a day.
struct LiveTaskCompactTrailing: View {
    let task: LiveTask

    var body: some View {
        Group {
            if let when = task.when {
                Text(when.short)
                    .font(HITFont.inter(15, .semibold).monospacedDigit())
                    .foregroundStyle(when.tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } else if task.state.groupName != nil {
                LiveTaskGroupDot(task: task, size: 10)
            } else {
                Image(systemName: "checklist").font(.system(size: 14, weight: .semibold)).foregroundStyle(task.palette.secondaryText)
            }
        }
        .padding(.trailing, 3)
        .accessibilityHidden(true)
    }
}

/// Beside another app's: the time where it has one, since a ring alone says nothing; otherwise the ring.
struct LiveTaskMinimal: View {
    let task: LiveTask

    var body: some View {
        Group {
            if task.state.hasTime, let when = task.when {
                Text(when.short)
                    .font(HITFont.inter(13, .semibold).monospacedDigit())
                    .foregroundStyle(when.tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            } else {
                LiveTaskRing(task: task, size: 18)
            }
        }
        .accessibilityLabel(LiveTaskWords.spoken(task))
        .privacySensitive()
    }
}

/// Held open: the Group and the time either side of the camera, and under it the ring and the title.
struct LiveTaskExpandedLeading: View {
    let task: LiveTask

    var body: some View {
        HStack(spacing: 5) {
            if task.state.groupName != nil {
                LiveTaskGroupDot(task: task)
            } else {
                Image(systemName: "tray").imageScale(.small)
            }
            Text(task.state.groupName ?? "Inbox")
        }
        .font(HITType.subheadline)
        .foregroundStyle(task.palette.secondaryText)
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
    }
}

struct LiveTaskExpandedTrailing: View {
    let task: LiveTask

    var body: some View {
        if let when = task.when {
            ViewThatFits(in: .horizontal) {
                Text(when.text)
                Text(when.brief)
                Text(when.short)
            }
            .font(HITType.subheadlineSemibold)
            .foregroundStyle(task.state.isDone ? task.palette.secondaryText : when.tint)
            .lineLimit(1)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityHidden(true)
        }
    }
}

struct LiveTaskExpandedBottom: View {
    let task: LiveTask

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            LiveTaskCheck(task: task, size: LiveTaskLockScreenView.ringSize)
                .padding(.trailing, LiveTaskLockScreenView.ringGap - LiveTaskCheck.outset(LiveTaskLockScreenView.ringSize))
            LiveTaskTitle(task: task, font: HITType.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, -LiveTaskCheck.outset(LiveTaskLockScreenView.ringSize))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .privacySensitive()
    }
}

// MARK: - Words

enum LiveTaskWords {
    /// Which "widget" its check says it is, for the sync log (`WidgetCompletionIntent`).
    static let widget = "lock screen"

    /// VoiceOver's one stop for the card: "Water the plants, 3:00 PM, overdue, Home".
    static func spoken(_ task: LiveTask) -> String {
        var parts = [task.state.title]
        if task.state.isDone { parts.append("done") }
        if let when = task.when, !task.state.isDone {
            parts.append(when.text)
            if when.isLate { parts.append("overdue") }
        }
        if let group = task.state.groupName { parts.append(group) }
        return parts.joined(separator: ", ")
    }
}
#endif
