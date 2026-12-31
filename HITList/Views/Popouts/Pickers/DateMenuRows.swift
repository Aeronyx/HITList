import SwiftUI
import HITListCore

// What the date menu says (brief 242): the days it offers by name, the row for each and the rows that open a step of their own. The menu
// itself is `DatePickerCard`.

/// One of the days the date menu offers by name. Pure, so tests can pin the days.
struct DatePreset: Identifiable, Equatable {
    enum Kind: String, Hashable { case today, tomorrow, weekend, nextWeek, none }

    let kind: Kind
    let title: String
    /// Nil removes the date.
    let date: Date?

    var id: Kind { kind }

    /// Today; tomorrow; the next Saturday after today; the first day of next week (the user's week start); no date.
    static func all(now: Date, weekStart: Int, calendar: Calendar = .current, clearTitle: String = "No date") -> [DatePreset] {
        let parser = DateExpressionParser(calendar: calendar, now: now, weekStart: weekStart)
        // On a Saturday or a Sunday this weekend is already here: the one meant is the next.
        let isWeekend = [1, 7].contains(calendar.component(.weekday, from: now))
        return [
            DatePreset(kind: .today, title: "Today", date: parser.today),
            DatePreset(kind: .tomorrow, title: "Tomorrow", date: parser.day(1)),
            DatePreset(kind: .weekend, title: isWeekend ? "Next weekend" : "This weekend",
                       date: parser.nextWeekday(7, after: parser.today, inclusive: false)),
            DatePreset(kind: .nextWeek, title: "Next week", date: parser.day(7, from: parser.startOfWeek(containing: now))),
            DatePreset(kind: .none, title: clearTitle, date: nil),
        ]
    }

    var symbol: String {
        switch kind {
        case .today: "star"
        case .tomorrow: "sunrise"
        case .weekend: "sofa"
        case .nextWeek: "arrow.right.circle"
        case .none: "circle.slash"
        }
    }

    var tint: Color {
        switch kind {
        case .today: PopoutTint.today
        case .tomorrow: PopoutTint.tomorrow
        case .weekend: Theme.accent
        case .nextWeek: PopoutTint.later
        case .none: Theme.secondaryText
        }
    }

    /// The key that picks it while the menu is open (the Mac).
    var key: Character? {
        let shortcut: HITShortcut? = switch kind {
        case .today: HITShortcuts.dateToday
        case .tomorrow: HITShortcuts.dateTomorrow
        case .weekend: HITShortcuts.dateWeekend
        case .nextWeek: HITShortcuts.dateNextWeek
        case .none: nil
        }
        return shortcut?.shortcut?.key.character
    }

    /// The day it means, as it stands at its right: "Wed" for today and tomorrow, "Sat, Jan 2" for the others.
    func day(calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let date else { return nil }
        let format = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let isNear = kind == .today || kind == .tomorrow
        return date.formatted(isNear ? format.weekday(.abbreviated) : format.weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// A row of the date menu: its symbol, its words, what stands at its right in gray, and in the last column a check mark (the one in
/// force) or a "›" (it opens a step of its own).
struct DateMenuRow: Identifiable, Equatable {
    enum ID: Hashable {
        case preset(DatePreset.Kind)
        /// The ways into the other steps.
        case calendar, time, repeats
        /// The time step's.
        case clock(PickerTime), noTime
        /// The repeat step's.
        case rule(RepeatChoice.Kind), ruleInForce, custom, noRepeat
        /// A step's first line, which leads back (`DateMenuHeader`; no row, but a place VoiceOver goes to).
        case back
    }

    let id: ID
    var symbol: String?
    var tint: Color = Theme.secondaryText
    let title: String
    /// The rest of the title, quieter: "on Wednesday" after "Every week".
    var detail = ""
    var value: String?
    /// The value where the whole of it does not fit ("Every month" for "Every month on the 15th").
    var shortValue: String?
    var isTicked = false
    var opens = false
    /// Under a hairline.
    var startsGroup = false
    var key: Character?
    /// What VoiceOver reads: "Tomorrow, Thursday, December 31".
    let spoken: String

    /// For the screen tests.
    var name: String {
        switch id {
        case .preset(let kind): "dateChoice-\(kind.rawValue)"
        case .calendar: "datePickerCalendar"
        case .time: "datePickerTime"
        case .repeats: "datePickerRepeat"
        case .clock(let time): "dateTime-\(time.hour)"
        case .noTime: "dateTime-none"
        case .rule(let kind): "repeatChoice-\(kind.rawValue)"
        case .ruleInForce: "repeatCurrent"
        case .custom: "repeatCustom"
        case .noRepeat: "repeatNone"
        case .back: "datePickerBack"
        }
    }

    /// The menu's first step: Today, Tomorrow, This weekend, Next week, and No date where there is one to take away; then the ways to a
    /// day of one's own, a time and a repeat. A date that is none of the four stands on "Pick a date…". Where two of them are the same
    /// day (on a Friday tomorrow is the weekend), the first is the one ticked.
    static func choices(selected: Date?, now: Date, weekStart: Int, calendar: Calendar = .current, locale: Locale = .current,
                        clearTitle: String = "No date", canClear: Bool = true, hasTime: Bool = false, time: PickerTime? = nil,
                        hasRepeat: Bool = false, recurrence: RecurrenceRule? = nil) -> [DateMenuRow] {
        let long = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).month(.wide).day()
        let presets = DatePreset.all(now: now, weekStart: weekStart, calendar: calendar, clearTitle: clearTitle)
        let ticked = selected.flatMap { day in
            presets.first { preset in preset.date.map { calendar.isDate($0, inSameDayAs: day) } ?? false }?.kind
        }
        var rows: [DateMenuRow] = []
        for preset in presets where preset.kind != .none || (canClear && selected != nil) {
            rows.append(DateMenuRow(id: .preset(preset.kind), symbol: preset.symbol, tint: preset.tint, title: preset.title,
                                    value: preset.day(calendar: calendar, locale: locale), isTicked: preset.kind == ticked, key: preset.key,
                                    spoken: preset.date.map { "\(preset.title), \($0.formatted(long))" } ?? preset.title))
        }
        let other = ticked == nil ? selected : nil
        rows.append(DateMenuRow(id: .calendar, symbol: "calendar",
                                tint: other.map { PopoutTint.date($0, now: now, calendar: calendar) } ?? Theme.secondaryText,
                                title: "Pick a date…", value: other.map { day($0, now: now, calendar: calendar, locale: locale) },
                                opens: true, startsGroup: true,
                                spoken: other.map { "Pick a date, now \($0.formatted(long))" } ?? "Pick a date"))
        if hasTime {
            let text = time?.text(locale: locale, calendar: calendar) ?? "None"
            rows.append(DateMenuRow(id: .time, symbol: "clock", tint: time == nil ? Theme.secondaryText : Theme.accent, title: "Time",
                                    value: text, opens: true, spoken: "Time, \(text)"))
        }
        if hasRepeat {
            rows.append(DateMenuRow(id: .repeats, symbol: "repeat", tint: recurrence == nil ? Theme.secondaryText : PopoutTint.today,
                                    title: "Repeat", value: recurrence?.rowText ?? "Never", shortValue: recurrence?.shortText, opens: true,
                                    spoken: ChipSpeech.repeats(recurrence?.rowText)))
        }
        return rows
    }

    /// The time step's: the Reminder card's four times under their names, and No time where there is one to take away.
    static func times(_ time: PickerTime?, calendar: Calendar = .current, locale: Locale = .current) -> [DateMenuRow] {
        let names = [("Morning", "sun.horizon"), ("Noon", "sun.max"), ("Afternoon", "sun.haze"), ("Evening", "moon")]
        var rows = zip(names, ReminderPickerCard.timePresets.map(\.1)).map { name, at in
            let text = at.text(locale: locale, calendar: calendar)
            return DateMenuRow(id: .clock(at), symbol: name.1, tint: Theme.accent, title: name.0, value: text, isTicked: at == time,
                               spoken: "\(name.0), \(text)")
        }
        if time != nil {
            rows.append(DateMenuRow(id: .noTime, symbol: "circle.slash", title: "No time", spoken: "No time"))
        }
        return rows
    }

    /// The repeat step's: the Repeat menu's own choices, worded for the task's day by core (`RepeatChoice`), as `RepeatMenuList` has them
    /// under the Repeat chip. A rule that is none of the seven stands over them, ticked, in its own words.
    static func repeats(_ rule: RecurrenceRule?, on day: Date, weekStart: Int, calendar: Calendar = .current) -> [DateMenuRow] {
        let ticked = RepeatChoice.matching(rule, on: day, calendar: calendar)?.kind
        var rows: [DateMenuRow] = []
        if let rule, ticked == nil {
            let words = rule.displayText(weekStart: weekStart)
            rows.append(DateMenuRow(id: .ruleInForce, title: words, isTicked: true, spoken: words))
        }
        for choice in RepeatChoice.all(for: day, calendar: calendar) {
            rows.append(DateMenuRow(id: .rule(choice.kind), title: choice.lead, detail: choice.detail, isTicked: ticked == choice.kind,
                                    startsGroup: !rows.isEmpty && rows.last?.id == .ruleInForce, spoken: choice.title))
        }
        rows.append(DateMenuRow(id: .custom, title: "Custom…", opens: true, spoken: "Custom"))
        if rule != nil { rows.append(DateMenuRow(id: .noRepeat, title: "Don’t repeat", startsGroup: true, spoken: "Don’t repeat")) }
        return rows
    }

    /// A day that is none of the four: "Fri, Jan 15", or "Jan 15, 2028" where it is so far off that its year is not plain.
    static func day(_ day: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let format = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let months = calendar.dateComponents([.month], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).month ?? 0
        return abs(months) < 10 ? day.formatted(format.weekday(.abbreviated).month(.abbreviated).day())
            : day.formatted(format.month(.abbreviated).day().year())
    }
}

/// The date menu's measures. Its symbols and words stand in the task editor's two columns (`EditorMetrics`), so that hung from the
/// editor's date row the menu's words are right under the row's.
enum DateMenuMetrics {
    /// From the card's border to its symbols and marks.
    static let side: CGFloat = EditorMetrics.inset
    /// From the card's border to the highlight of the row under the mouse or the finger.
    static let inset: CGFloat = 6
    #if os(macOS)
    static let width: CGFloat = 260
    /// Custom… is a form of its own, whose Daily · Weekly · Monthly · Yearly need this (the Repeat chip's card).
    static let formWidth: CGFloat = 320
    static let rowHeight: CGFloat = 34
    /// The Repeat menu's nine or ten choices, denser, as they were in the date card's dropdown.
    static let repeatRowHeight: CGFloat = 30
    /// A step's first line, the way back.
    static let headerHeight: CGFloat = 38
    /// Above the first row and under the last.
    static let ends: CGFloat = 6
    /// Above and under a hairline.
    static let rule: CGFloat = 4
    /// The check mark's and the "›"'s column, and what is between it and the words.
    static let markColumn: CGFloat = 12
    static let markGap: CGFloat = 8
    static let daySize: CGFloat = 27
    static let dayPitch: CGFloat = 28
    static let monthControls: CGFloat = 24
    static let fieldLine: CGFloat? = nil
    /// The highlight's corners go round with the card's.
    static let radius: CGFloat = HITRadius.card - inset
    #else
    static let width: CGFloat = 360
    static let formWidth: CGFloat = 360
    /// A thumb's row: 52 pt on the glass, never less. The system draws a sheet that stands clear of the screen's edges a little smaller
    /// than it is laid out (377 / 393 on an iPhone 16), so everything here is that much larger.
    static let rowHeight: CGFloat = 55
    static let repeatRowHeight: CGFloat = 55
    static let headerHeight: CGFloat = 52
    static let ends: CGFloat = 8
    static let rule: CGFloat = 8
    static let markColumn: CGFloat = 16
    static let markGap: CGFloat = 10
    static let daySize: CGFloat = 41
    static let dayPitch: CGFloat = 48
    static let monthControls: CGFloat = 46
    /// The time's box: 48 pt with the 10 it has above and below its line.
    static let fieldLine: CGFloat? = 28
    static let radius: CGFloat = HITRadius.card
    #endif
    /// Under the calendar's last week.
    static let calendarFoot: CGFloat = HITSpacing.m
    /// The most a week's row grows to fill the card's height: about as far as one day is from the next.
    static let pitchStretch: CGFloat = 6

    /// The calendar step's height with its weeks `pitch` apart: the way back, the month's line, the initials, six weeks and the foot.
    static func calendarHeight(pitch: CGFloat) -> CGFloat {
        let month = max(22, monthControls - 2) + HITSpacing.xs
        let initials: CGFloat = daySize < HITCalendar.cellSize ? 14 : 16
        return headerHeight + month + initials + CGFloat(HITCalendar.weeksShown) * pitch + calendarFoot
    }

    /// The weeks' distance that fills a card already `height` tall, so that the calendar comes in the very card its choices were in.
    static func pitch(filling height: CGFloat) -> CGFloat {
        let spare = (height - calendarHeight(pitch: dayPitch)) / CGFloat(HITCalendar.weeksShown)
        return dayPitch + min(max(0, spare), pitchStretch)
    }

    /// What is left of a card `height` tall once the weeks are as far apart as they go.
    static func spare(filling height: CGFloat) -> CGFloat { max(0, height - calendarHeight(pitch: pitch(filling: height))) }

    /// How tall the card is for a step, coming from its choices. One a little less tall keeps their height: a card that gave way by a few
    /// points under the hand would only look unsteady.
    static func height(of step: CGFloat, after choices: CGFloat?) -> CGFloat {
        guard let choices, step < choices, choices - step <= steady else { return step }
        return choices
    }

    static let steady: CGFloat = 32

    /// The Mac: the room kept for the menu where it opens (`PickerPlacement.menu`): its eight rows, which the calendar fits in.
    static func reserve(rows: Int, hasTitle: Bool) -> CGFloat {
        let choices = CGFloat(rows) * rowHeight + 2 * rule + 1 + 2 * ends + (hasTitle ? headerHeight - ends : 0)
        return max(choices, calendarHeight(pitch: dayPitch))
    }
}

/// A row as it is drawn, on the sheet of the iPhone, in the iPad's popover and in the Mac's card.
struct DateMenuRowLabel: View {
    let row: DateMenuRow
    /// The Mac: its key shows faintly while the row is highlighted.
    var showsKey = false

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            if let symbol = row.symbol {
                Image(systemName: symbol)
                    .font(.system(size: EditorMetrics.iconSize, weight: .medium))
                    .foregroundStyle(row.tint)
                    .frame(width: EditorMetrics.iconColumn)
                    .padding(.trailing, EditorMetrics.gap)
            }
            if typeSize.isAccessibilitySize {
                // Side by side neither has the width.
                VStack(alignment: .leading, spacing: 2) {
                    title
                    value
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                title.layoutPriority(1)
                Spacer(minLength: HITSpacing.s)
                value
            }
            mark
                .frame(width: DateMenuMetrics.markColumn)
                .padding(.leading, DateMenuMetrics.markGap)
        }
    }

    private var title: some View {
        words
            .font(HITType.body)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var words: Text {
        let title = Text(row.title).foregroundStyle(HITColor.text)
        if row.detail.isEmpty { return title }
        return Text("\(title) \(Text(row.detail).foregroundStyle(Theme.secondaryText))")
    }

    @ViewBuilder
    private var value: some View {
        if let value = row.value {
            ViewThatFits(in: .horizontal) {
                Text(value).fixedSize()
                Text(row.shortValue ?? value)
            }
            .font(DateMenuMetrics.valueFont)
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
        }
    }

    @ViewBuilder
    private var mark: some View {
        if row.isTicked {
            Image(systemName: "checkmark")
                .font(.system(size: DateMenuMetrics.tickSize, weight: .semibold))
                .foregroundStyle(Theme.accent)
        } else if row.opens {
            Image(systemName: "chevron.right")
                .font(.system(size: DateMenuMetrics.tickSize - 1, weight: .semibold))
                .foregroundStyle(Theme.secondaryText.opacity(0.7))
        } else if showsKey, let key = row.key {
            Text(String(key).uppercased())
                .font(HITType.subheadlineMedium)
                .foregroundStyle(Theme.secondaryText.opacity(0.7))
                .fixedSize()
        } else {
            Color.clear.frame(height: 1)
        }
    }
}

extension DateMenuMetrics {
    #if os(macOS)
    static let valueFont = HITType.callout
    static let headerFont = HITType.control
    static let tickSize: CGFloat = 12
    #else
    static let valueFont = HITType.subheadline
    static let headerFont = HITType.subheadlineSemibold
    static let tickSize: CGFloat = 15
    #endif
}

/// The menu's press and highlight: a rounded fill a few points inside the card, as in the app's other lists that float. All of the
/// row's width takes the press.
struct DateMenuRowStyle: ButtonStyle {
    var isHighlighted = false
    var height = DateMenuMetrics.rowHeight

    func makeBody(configuration: Configuration) -> some View {
        DateMenuRowBody(configuration: configuration, isHighlighted: isHighlighted, height: height)
    }

    private struct DateMenuRowBody: View {
        let configuration: ButtonStyleConfiguration
        let isHighlighted: Bool
        let height: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: DateMenuMetrics.radius, style: .continuous)
            let fill: Color = configuration.isPressed ? Theme.separator.opacity(0.6) : isHighlighted ? Theme.elevated : .clear
            configuration.label
                .padding(.horizontal, DateMenuMetrics.side - DateMenuMetrics.inset)
                // Words on two lines keep their distance from the highlight's edge.
                .padding(.vertical, HITSpacing.xs)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(shape.fill(fill))
                .padding(.horizontal, DateMenuMetrics.inset)
                .contentShape(Rectangle())
                .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isHighlighted)
                .animation(HITMotion.quick(reduceMotion: reduceMotion), value: configuration.isPressed)
        }
    }
}

/// Rows with one highlight between the mouse and the keys: whichever moved last has it, as in a Mac's menu. The keys come from the
/// window's picker layer (`PickerKeys`): ↑ and ↓ move it, Return, the space bar or → take it, a row's letter takes that row.
struct DateMenuList: View {
    let rows: [DateMenuRow]
    var rowHeight = DateMenuMetrics.rowHeight
    /// VoiceOver's place in the menu.
    var spoken: AccessibilityFocusState<DateMenuRow.ID?>.Binding
    let pick: (DateMenuRow) -> Void

    @Environment(\.pickerKeys) private var keys
    @Environment(\.dateMenuPlace) private var place
    @State private var id = UUID()
    /// The rows as they were when one of them was pressed, that one ticked: so the menu goes, whatever the pick changes in it.
    @State private var left: [DateMenuRow]?
    /// Where the arrow keys are.
    @State private var keyboardRow: DateMenuRow.ID?
    /// The row under the mouse, and whether the mouse went there itself (`RestingMouse`): Return takes only such a row.
    @State private var hoveredRow: DateMenuRow.ID?
    @State private var wentThere = false
    #if os(macOS)
    @State private var mouse = RestingMouse()
    #endif

    private var highlighted: DateMenuRow.ID? { keyboardRow ?? hoveredRow }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(left ?? rows) { row in
                if row.startsGroup { DateMenuRule() }
                Button { take(row) } label: {
                    DateMenuRowLabel(row: row, showsKey: highlighted == row.id)
                }
                .buttonStyle(DateMenuRowStyle(isHighlighted: highlighted == row.id, height: rowHeight))
                .hitHover { hover(row.id, $0) }
                .accessibilityElement(children: .ignore)
                .accessibilityFocused(spoken, equals: row.id)
                .accessibilityLabel(row.spoken)
                .accessibilityAddTraits(row.isTicked ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier(row.name)
            }
        }
        .onChange(of: rows, initial: true) { _, _ in keys?.take(by: id, press) }
        .onChange(of: keyboardRow) { _, row in if let row { place?.scrollTo(row) } }
        .onDisappear { keys?.release(by: id) }
    }

    private func take(_ row: DateMenuRow) {
        if !row.opens {
            left = rows.map { other in
                var other = other
                other.isTicked = other.id == row.id
                return other
            }
        }
        pick(row)
    }

    private func hover(_ row: DateMenuRow.ID, _ isInside: Bool) {
        if isInside {
            #if os(macOS)
            wentThere = mouse.hasMoved()
            #endif
            if wentThere { keyboardRow = nil }
            hoveredRow = row
        } else if hoveredRow == row {
            hoveredRow = nil
        }
    }

    private func press(_ key: PickerKey) -> Bool {
        let at = keyboardRow ?? (wentThere ? hoveredRow : nil)
        switch key {
        case .up, .down:
            guard !rows.isEmpty else { return false }
            let step = key == .up ? -1 : 1
            let index = at.flatMap { id in rows.firstIndex { $0.id == id } } ?? (step > 0 ? -1 : rows.count)
            keyboardRow = rows[min(max(index + step, 0), rows.count - 1)].id
            return true
        case .pick:
            // Nothing highlighted: Return is the typed time's, or nobody's.
            guard let row = rows.first(where: { $0.id == at }) else { return false }
            take(row)
            return true
        case .right:
            guard let row = rows.first(where: { $0.id == at }), row.opens else { return false }
            take(row)
            return true
        case .left:
            return false
        case .letter(let letter):
            guard let row = rows.first(where: { $0.key == letter }) else { return false }
            take(row)
            return true
        }
    }
}

/// The hairline between two groups of rows, on the rows' own edges.
struct DateMenuRule: View {
    var body: some View {
        Rectangle().fill(Theme.separator).frame(height: 1)
            .padding(.horizontal, DateMenuMetrics.side)
            .padding(.vertical, DateMenuMetrics.rule)
    }
}

/// A step's first line: its name in the middle and, where there is a way back, a "‹" at its start. All of the line goes back, so nobody
/// aims for the arrow.
struct DateMenuHeader: View {
    let title: String
    var spoken: AccessibilityFocusState<DateMenuRow.ID?>.Binding
    var back: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        if let back {
            Button(action: back) {
                name.overlay(alignment: .leading) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: DateMenuMetrics.tickSize + 1, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .buttonStyle(DateMenuRowStyle(isHighlighted: isHovered, height: DateMenuMetrics.headerHeight))
            .hitHover { isHovered = $0 }
            .accessibilityFocused(spoken, equals: .back)
            .accessibilityLabel("\(title), back")
            .accessibilityIdentifier("datePickerBack")
        } else {
            name.frame(minHeight: DateMenuMetrics.headerHeight)
                .padding(.horizontal, DateMenuMetrics.side)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("datePickerTitle")
        }
    }

    /// Quieter than what it is over: the month's name, the rows.
    private var name: some View {
        Text(title)
            .font(DateMenuMetrics.headerFont)
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
            // "Pick a date" at the largest text, beside the way back.
            .minimumScaleFactor(0.7)
            .padding(.horizontal, HITSpacing.xl)
            .frame(maxWidth: .infinity)
    }
}
