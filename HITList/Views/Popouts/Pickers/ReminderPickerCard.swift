import SwiftUI
import HITListCore

/// The Reminder chip's card. First, a reminder of its own from now (brief 48): "In 15 minutes", "In 1 hour"
/// (they write `!15m` / `!1h`) and "Later today…" (a time; tomorrow's if it has passed), whatever the task's
/// date; tapping the chosen one again takes it away. Then a task reminds at its time, or a while before it:
/// the offsets (At time, 5, 10, 15, 30 min, 1 hour, 1 day before) as chips two per row, the last cell a custom
/// "N min before" field; then the time row (typed, or 9 AM / Noon / 5 PM / 8 PM) and when it fires ("Fires
/// 10:45 AM"). Offsets write `!15mb` and keep the card open so a time can follow; a time closes it.
struct ReminderPickerCard: View {
    /// The task's day (nil: today).
    var day: Date?
    var time: PickerTime?
    /// Minutes before the time; 0 is at the time, the task's own; nil is none of its own (at the time, or Settings'
    /// default reminder when one is set).
    var offsetMinutes: Int?
    /// Settings → Reminders → Default reminder (`Preferences.defaultReminderOffset`): what a task with no offset of its
    /// own gets, and what the card shows for one.
    var defaultOffsetMinutes = 0
    /// Settings → Reminders → "Tasks with a time" (brief 214): whether a time with no offset of the task's own reminds.
    /// The task editor passes true for a Flipboard switch, whose time is its reminder.
    var timeAloneReminds = NotificationScheduler.remindsEveryTimedTask()
    /// The person switched Reminders off (brief 214, review B3): the foot says so and promises nothing.
    var remindersOff = NotificationScheduler.remindersSwitchedOff()

    /// The default the card reads (brief 214, review A2): none while a time alone does not remind, so no chip shows a
    /// reminder that is not there, and a tapped chip always sets its minutes.
    private var effectiveDefault: Int { timeAloneReminds ? defaultOffsetMinutes : 0 }
    var now = Date()
    /// Nil removes the time.
    var onTime: (PickerTime?) -> Void
    /// "No reminder": no time, no offset.
    var onClear: () -> Void
    /// Nil hides the offsets.
    var onOffset: ((Int?) -> Void)?
    /// The task's own reminder moment ("!15m"), and the span it was typed as (quick add, before it is saved).
    var reminderDate: Date? = nil
    var fromNow: ReminderSpan? = nil
    /// A "from now" choice; nil takes the moment away. Nil hides the choices.
    var onMoment: ((ReminderMomentPick?) -> Void)? = nil

    @Environment(\.pickerFocusRequest) private var focusRequest
    /// iPhone: the height the card has beside its chip (`PhonePickerPlacement`).
    @Environment(\.pickerRoom) private var pickerRoom
    /// "Later today…" was tapped: its time field shows.
    @State private var picksLater = false

    /// The short layout (brief 107): the regular card is about 490 pt tall, and beside the editor's Reminder pill on the
    /// iPhone Duo's outer display there are about 330. Wider (`PickerKind.width(room:)`), three offsets to a row and the
    /// "from now" choices and the times on one row each, the "Time" header left to the field's own "Add time", tighter
    /// spacing: about 325 pt.
    private var isShort: Bool { PickerKind.reminder.isShort(room: pickerRoom) }

    /// The "from now" spans offered as chips.
    static let fromNowPresets: [ReminderSpan] = [ReminderSpan(minutes: 15), ReminderSpan(minutes: 60)]

    /// "Later today…" at `time`: today, or tomorrow when that time has already gone.
    static func laterToday(_ time: PickerTime, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = time.on(now, calendar: calendar)
        return today > now ? today : time.on(calendar.date(byAdding: .day, value: 1, to: now) ?? now, calendar: calendar)
    }

    /// "In 15 minutes", "In 1 hour"; "In 15 min" in the short layout, for the three to share a row.
    static func fromNowTitle(_ span: ReminderSpan, short: Bool = false) -> String {
        span.totalMinutes == 60 ? "In 1 hour" : span.totalMinutes == 15 ? (short ? "In 15 min" : "In 15 minutes") : "In " + span.text
    }

    /// "Later today…"; "Later…" in the short layout, where the three choices share a row 336 pt wide at the most and
    /// "Later today…" left them 6 pt short of it with the chips' own padding (brief 114).
    static func laterTitle(short: Bool) -> String { short ? "Later…" : "Later today…" }

    /// The offsets, in minutes before the time.
    static let offsetPresets: [Int] = [0, 5, 10, 15, 30, 60, 1440]

    /// The time chips: (label, time).
    static let timePresets: [(String, PickerTime)] = [
        ("9 AM", PickerTime(hour: 9, minute: 0)), ("Noon", PickerTime(hour: 12, minute: 0)),
        ("5 PM", PickerTime(hour: 17, minute: 0)), ("8 PM", PickerTime(hour: 20, minute: 0)),
    ]

    /// "Fires 10:45 AM" (on the task's day), "Fires Mon 11:00 AM" (an offset reaching an earlier day);
    /// nil without a time.
    static func fireText(day: Date?, time: PickerTime?, offsetMinutes: Int?, now: Date = Date(),
                         calendar: Calendar = .current) -> String? {
        guard let time else { return nil }
        let due = time.on(day ?? now, calendar: calendar)
        let fire = due.addingTimeInterval(-Double(max(offsetMinutes ?? 0, 0)) * 60)
        let clock = fire.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(fire, inSameDayAs: due) { return "Fires " + clock }
        return "Fires " + fire.formatted(.dateTime.weekday(.abbreviated)) + " " + clock
    }

    /// What the card's foot says fires (brief 214): with an offset of the task's own, always; with none, only while a time
    /// alone reminds ("Tasks with a time"), at Settings' default; nil without a time, or when nothing will fire.
    static func firesText(day: Date?, time: PickerTime?, own: Int?, defaultMinutes: Int, timeAloneReminds: Bool,
                          now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard own != nil || timeAloneReminds else { return nil }
        return fireText(day: day, time: time, offsetMinutes: chosenOffset(own: own, defaultMinutes: defaultMinutes),
                        now: now, calendar: calendar)
    }

    /// The foot's one line while the person has Reminders switched off (brief 214, review B3).
    static let remindersOffNote = "Reminders are off in Settings → Reminders."

    /// The foot's note with no offset of the task's own (brief 214): true under both positions of "Tasks with a time".
    static func timeNote(timeAloneReminds: Bool) -> String {
        timeAloneReminds ? "Tasks with a time remind you (Settings → Reminders)."
                         : "A time alone doesn’t remind you; choose a reminder."
    }

    /// An offset chip's title, short enough for two per row at iPhone sizes: "At time", "5 min", "1 hour",
    /// "1 day" (the header says "before the time"; the chip on the bar keeps the long "15 min before").
    static func chipTitle(minutes: Int) -> String {
        minutes > 0 ? ReminderOffset.duration(minutes: minutes) : "At time"
    }

    /// The offset chip shown chosen: the task's own; with none of its own, what will happen: Settings' default (every
    /// choice of the setting is a chip), or At time when there is none, since it then fires at the time (the second
    /// review of brief 175: nil showed At time chosen while a default of 30 minutes before was what fired).
    static func chosenOffset(own: Int?, defaultMinutes: Int) -> Int {
        own ?? max(0, defaultMinutes)
    }

    /// Whether the chip for `minutes` shows chosen (brief 214, review A2): the task's own offset; with none, Settings'
    /// default only while a time alone reminds, and no chip while it does not.
    static func showsChosen(_ minutes: Int, own: Int?, defaultMinutes: Int, timeAloneReminds: Bool) -> Bool {
        guard own != nil || timeAloneReminds else { return false }
        return chosenOffset(own: own, defaultMinutes: defaultMinutes) == minutes
    }

    /// What a tap on an offset chip sets: its minutes, 0 ("At time") included; nil (nothing to set) for the chip of
    /// Settings' default on a task with no offset of its own, which is what happens already.
    static func offsetToSet(tapped minutes: Int, own: Int?, defaultMinutes: Int) -> Int? {
        if own == nil, defaultMinutes > 0, minutes == defaultMinutes { return nil }
        return minutes
    }

    /// The custom field's minutes: a whole number from 1 up to the grammar's four weeks.
    static func customOffset(_ text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespaces)), (1...ReminderOffset.maxMinutes).contains(n) else { return nil }
        return n
    }

    private var isCustomOffset: Bool {
        guard let offsetMinutes, offsetMinutes > 0 else { return false }
        return !Self.offsetPresets.contains(offsetMinutes)
    }

    var body: some View {
        let short = isShort
        VStack(alignment: .leading, spacing: short ? 6 : HITSpacing.s) {
            if let onMoment {
                fromNowSection(onMoment)
                sectionRule
            }
            if let onOffset {
                header("Remind me before the time")
                if short {
                    shortOffsets(onOffset)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6, alignment: .leading),
                                        GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: 6) {
                        ForEach(Self.offsetPresets, id: \.self) { minutes in offsetChip(minutes, onOffset) }
                        CustomOffsetField(minutes: isCustomOffset ? offsetMinutes : nil, onCommit: onOffset)
                    }
                }
                sectionRule
            }
            if onOffset == nil || !short {
                header(onOffset == nil ? "Remind me at" : "Time")
            }
            PickerTimeField(time: time, focusTrigger: focusRequest, onCommit: onTime)
            if short {
                // The short layout keeps the four times on one row: where they do not fit it with their alarm icons
                // (the larger text sizes), without them, and only then on two rows (brief 114: at XL their second row
                // met the card's rounded foot).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { timeChips(icons: true) }
                    HStack(spacing: 6) { timeChips(icons: false) }
                    HITChipRow { timeChips(icons: true) }
                }
            } else {
                // The roomy layout: the four times on one row where they fit (the Mac's card), else in the two
                // columns the choices above them keep (round 22: on an iPhone 16 "8 PM" sat alone on a second row).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { timeChips(icons: true) }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6, alignment: .leading),
                                        GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: 6) {
                        timeChips(icons: true)
                    }
                }
            }
            // When it will fire: the task's own offset, else Settings' default while a time alone reminds (brief 214).
            let fire = remindersOff ? nil
                : Self.firesText(day: day, time: time, own: offsetMinutes, defaultMinutes: effectiveDefault,
                                 timeAloneReminds: timeAloneReminds, now: now)
            let clears = time != nil || reminderDate != nil
            // The short layout keeps its room for the choices (brief 114): the general note goes, the hint that an offset
            // needs a time stays; with neither, nor "Fires…" or "No reminder", the foot takes no room at all.
            let notes = remindersOff || (offsetMinutes ?? 0) > 0 || !short
            if fire != nil || clears || notes {
                HStack(alignment: .center, spacing: HITSpacing.s) {
                    if let fire {
                        HStack(spacing: 4) {
                            Image(systemName: "bell.fill").font(.system(size: 10, weight: .semibold))
                            Text(fire).font(HITType.captionBold)
                        }
                        .foregroundStyle(Theme.accent)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("reminderFires")
                    } else if notes {
                        Text(remindersOff ? Self.remindersOffNote
                             : (offsetMinutes ?? 0) > 0 ? "Pick a time too: the reminder counts back from it."
                             : Self.timeNote(timeAloneReminds: timeAloneReminds))
                            .font(HITType.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if clears {
                        Button("No reminder", role: .destructive, action: onClear)
                            .buttonStyle(HITButtonStyle(.destructive, size: .small))
                    }
                }
                .padding(.top, short ? 2 : HITSpacing.xs)
            }
        }
        // Brief 114: text and chips 12 pt from the card's border at the least, 16 where the card has the room.
        .padding(.horizontal, short ? ReminderCardMetrics.shortInset : ReminderCardMetrics.inset)
        .padding(.vertical, short ? ReminderCardMetrics.shortInset : ReminderCardMetrics.inset)
    }

    private func timeChips(icons: Bool) -> some View {
        ForEach(Self.timePresets, id: \.0) { preset in
            HITChip(preset.0, systemImage: icons ? "alarm" : nil, tint: Theme.accent, isSelected: time == preset.1,
                    action: { onTime(preset.1) })
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(HITType.sectionHeader).foregroundStyle(Theme.secondaryText)
    }

    /// The hairline between the sections.
    private var sectionRule: some View {
        Rectangle().fill(Theme.separator).frame(height: 1).padding(.vertical, isShort ? 2 : HITSpacing.xs)
    }

    /// "At time" sends 0, the task's own reminder at its time, as "!At time of task" typed is: the card has no "default"
    /// choice beside it, so it is what a person taps for "at the time", and nil let a Settings default reminder replace
    /// it (the supervisor, after the review of brief 175). A task with no offset of its own shows what will happen
    /// (`chosenOffset`): its Settings default's chip, which a tap leaves as it is (`offsetToSet`).
    private func offsetChip(_ minutes: Int, _ onOffset: @escaping (Int?) -> Void) -> some View {
        let isDefault = offsetMinutes == nil && effectiveDefault > 0 && minutes == effectiveDefault
        let label = ReminderOffset.label(minutes: minutes) + (isDefault ? ", the default" : "")
        return HITChip(Self.chipTitle(minutes: minutes), systemImage: minutes == 0 ? "bell" : "bell.badge",
                       tint: Theme.accent,
                       isSelected: Self.showsChosen(minutes, own: offsetMinutes, defaultMinutes: effectiveDefault,
                                                    timeAloneReminds: timeAloneReminds),
                       action: {
                           if let value = Self.offsetToSet(tapped: minutes, own: offsetMinutes, defaultMinutes: effectiveDefault) {
                               onOffset(value)
                           }
                       })
            .accessibilityLabel(label)
            .help(label)
            .accessibilityIdentifier("reminderOffset\(minutes)")
    }

    /// The short layout's offsets: three to a row, the custom minutes after "1 day" taking the rest of its row.
    private func shortOffsets(_ onOffset: @escaping (Int?) -> Void) -> some View {
        let presets = Self.offsetPresets
        return Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow { ForEach(presets[0..<3], id: \.self) { offsetChip($0, onOffset) } }
            GridRow { ForEach(presets[3..<6], id: \.self) { offsetChip($0, onOffset) } }
            GridRow {
                offsetChip(presets[6], onOffset)
                CustomOffsetField(minutes: isCustomOffset ? offsetMinutes : nil, onCommit: onOffset)
                    .gridCellColumns(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Remind me from now": the spans, "Later today…" and its time field, and when it goes off.
    @ViewBuilder
    private func fromNowSection(_ onMoment: @escaping (ReminderMomentPick?) -> Void) -> some View {
        let picked = reminderDate != nil && !Self.fromNowPresets.contains { $0 == fromNow }
        header("Remind me from now")
        let chips = Group {
            ForEach(Self.fromNowPresets, id: \.self) { span in
                let selected = reminderDate != nil && fromNow == span
                HITChip(Self.fromNowTitle(span, short: isShort), systemImage: "timer", tint: Theme.accent, isSelected: selected,
                        action: { onMoment(selected ? nil : .span(span)) })
                    .accessibilityIdentifier("reminderFromNow\(span.totalMinutes)")
            }
            HITChip(Self.laterTitle(short: isShort), systemImage: "clock", tint: Theme.accent, isSelected: picked || picksLater,
                    action: {
                        if picked { onMoment(nil); picksLater = false } else { picksLater.toggle() }
                    })
                .accessibilityIdentifier("reminderLaterToday")
        }
        if isShort {
            // One row in the short layout's width.
            HITChipRow { chips }
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6, alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                chips
            }
        }
        if picksLater || picked {
            PickerTimeField(time: picked ? reminderDate.map { PickerTime($0) } : nil, placeholder: "Remind at…") { time in
                onMoment(time.map { .at(Self.laterToday($0, now: now)) })
                if time == nil { picksLater = false }
            }
            .accessibilityIdentifier("reminderLaterTodayTime")
        }
        // A span says when it goes off; a picked moment's time is in its field already.
        if let reminderDate, !picked, !remindersOff {
            HStack(spacing: 4) {
                Image(systemName: "bell.fill").font(.system(size: 10, weight: .semibold))
                Text("Goes off " + ReminderChipText.when(reminderDate, now: now))
                    .font(HITType.captionBold)
            }
            .foregroundStyle(Theme.accent)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("reminderMomentFires")
        }
    }
}

/// The card's insets (brief 114): 16 pt in the regular layout, 12 in the short one, never less.
enum ReminderCardMetrics {
    static let inset: CGFloat = HITSpacing.l
    static let shortInset: CGFloat = HITSpacing.m
}

/// The offsets' last cell: a chip-sized box holding "[ 45 ] min" (before); Return sets it.
private struct CustomOffsetField: View {
    /// The current offset when it isn't one of the presets.
    var minutes: Int?
    var onCommit: (Int?) -> Void

    @State private var text: String
    @State private var invalid = false
    @FocusState private var isFocused: Bool

    init(minutes: Int?, onCommit: @escaping (Int?) -> Void) {
        self.minutes = minutes
        self.onCommit = onCommit
        _text = State(initialValue: minutes.map(String.init) ?? "")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HITRadius.chip, style: .continuous)
        let selected = minutes != nil
        // Laid out as its neighbours are (brief 114): the icon, 5 pt, then "N min" as one label, the number's box as wide
        // as what is typed in it, so "N" sits where "5" does in "5 min".
        HStack(spacing: 5) {
            Image(systemName: "timer")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.accent)
            TextField(text: $text) { Text("N").foregroundStyle(Theme.secondaryText) }
                .textFieldStyle(.plain)
                .font(HITType.control)
                .monospacedDigit()
                .multilineTextAlignment(.leading)
                .fixedSize()
                .focused($isFocused)
                .onSubmit(commit)
                .accessibilityLabel("Custom minutes before")
                .accessibilityIdentifier("reminderCustomOffset")
            Text("min")
                .font(HITType.control)
                .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
                .lineLimit(1)
                // A word space after the number, as in "5 min": the Mac's field pads its text by a few points more.
                #if os(macOS)
                .padding(.leading, -4)
                #else
                .padding(.leading, -1)
                #endif
        }
        .padding(.horizontal, HITSpacing.s + 2)
        .contentShape(shape)
        .onTapGesture { isFocused = true }
        .frame(height: HITChip.Size.regular.height)
        .background(shape.fill(selected ? Theme.accent.opacity(0.16) : .clear))
        .overlay(shape.strokeBorder(invalid ? HITColor.danger : isFocused ? Theme.accent : selected ? Theme.accent.opacity(0.45) : Theme.separator,
                                    lineWidth: isFocused || invalid ? 1.5 : 1))
        .help("Type a number of minutes, then Return")
        .onChange(of: text) { _, _ in invalid = false }
        .onChange(of: minutes) { _, value in if !isFocused { text = value.map(String.init) ?? "" } }
    }

    private func commit() {
        guard let n = ReminderPickerCard.customOffset(text) else {
            invalid = !text.isEmpty
            return
        }
        onCommit(n)
    }
}
