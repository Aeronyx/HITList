# HITList design system

HITList draws its own controls. Never use `.bordered`, `.borderedProminent`, a default `Toggle`,
a segmented `Picker`, or a `Form` in new UI; use the components below. Colours come from `Theme`
(the current dark palette; see Themes below) and `Priority.color`; numbers come from `HITTokens.swift`. Every component
is in `DesignSystemGallery` (open it in the Xcode canvas) and rendered by `DesignSystemTests`.

## Tokens (`HITTokens.swift`)
`HITSpacing.xs/s/m/l/xl` = 4/8/12/16/24. `HITRadius.chip/field/card/pill` = 6/10/14/999.
Type is **Inter** everywhere (`HITFont.inter(size, weight, relativeTo:)`; six static 18 pt cuts ship in the
bundle and `UIAppFonts`/`ATSApplicationFontsPath` register them). Use the `HITType` roles, never
`.font(.subheadline)`: `.largeTitle`, `.title1/2/3` (+ `.title2Bold`), `.headline`, `.body`, `.callout`
(+ `Medium`/`Bold`), `.subheadline` (+ `Medium`/`Semibold`), `.footnote`, `.caption` (+ `Bold`),
`.caption2` (+ `Semibold`), `.control` (button/chip labels), `.title` (sheet titles, fixed 17 semibold),
`.taskName` (quick-add title, bold, one step above body: 19 on iOS, 15 on Mac), `.taskTitle`/`.taskMeta` (a task
row's title, with `.taskTitleTracking`, and its second line), `.sectionHeader`, `.listSectionHeader` (task-list headers, applied by `taskSectionHeader`; rows and headers measure from `ListMetrics`), `.mono`/`.monoCaption` (system mono for
queries). SF Symbols keep `.font(.system(size:weight:))`. The window root sets `.font(HITType.body)`, so
unstyled `Text` is Inter. The Mac draws text without font smoothing (`HITFont.smoothsMacText`, set at launch by
`installPlatformAppearance`), as the iPhone always has.

| Task lists (round 15, brief 67) | Mac | iPhone |
|---|---|---|
| Row title (`taskTitle`) | Inter 14 regular, tracking 0 | Inter 17 regular, tracking −0.3 |
| Second line (`taskMeta`) | Inter 12 regular | Inter 13 regular |
| Section header (`listSectionHeader`) | Inter 14 bold | Inter 16 semibold |
| Title baseline to second line's | 22 pt (`rowLineGap` 5.5) | 20.9 pt (`rowLineGap` 4) |

On the Mac the row under the mouse shows `TaskRowTools`: six dots 6 pt outside the check circle, and Edit and Reschedule ending where
the Group's dot does; opacity alone, on `quick`, and never over the title. A list has them by `taskRowTools(sortedBy:)`. What takes a
dragged task (`takesDraggedTasks`, a day in Upcoming) lights only where the drop would change something: the accent at 22% under a
1.5 pt accent outline; between two rows, a 2 pt accent line.

The Mac row matches George's target (Todoist's Mac row, SF Pro 14 over 12 drawn without smoothing) in width and
weight; the iPhone row is the size the Duo's outer display used since brief 63, now every iPhone's.

`HITColor.onAccent` (near-black text on accent), `.text`, `.danger` (P1 red),
and the due colours `.dueToday` (green) / `.dueTomorrow` (orange) / `.dueLater` (purple) /
`.dueOverdue` (red) with `HITColor.due(date, hasTime:now:)` choosing among them.
`Color.darkened(by:)` for pressed fills.

## Motion (`HITMotion`)
Six roles; pick by what is happening. Nothing outside `celebrate` bounces or takes over 250 ms to arrive.

| Role | Curve | Use for |
|---|---|---|
| `quick` | 100 ms ease-out | hover highlights, press feedback |
| `standard` | 150 ms ease-in-out | state changes: selection, focus ring, enabled, a row expanding |
| `enter` | 200 ms ease-out | something appearing: toast, popout, revealed field |
| `exit` | 150 ms ease-in | something leaving: a completed row sliding away, a toast expiring |
| `emphasis` | spring, response 0.28, damping 0.8 (arrives in ~233 ms, 1.5% overshoot) | moving parts: toggle thumb, segment highlight |
| `CompletionMotion.gap` | 220 ms ease-in-out, begun 80 ms into the row's fade (a Mac list: its own 250 ms) | a list closing over completed rows; those checked quickly one after another go together (`Binding.finish`, one for every list) |
| `celebrate` | scale to 1.2 in 90 ms, spring settle (0.3 / 0.62) | the completion check, nothing else |
| `tabPill` | spring, response 0.28, damping 0.86 (no visible bounce; the pill stretches 10% mid-way) | the island's pill sliding to the tapped tab, and the tab's icon and label with it |
| `tabSwitch` | 160 ms ease-out (120 ms with Reduce Motion) | the iPhone's change of tab: the new screen fades in, as one picture, over the old one, which stays opaque underneath (`tabSwitchTransition`) |

Each has a `(reduceMotion:)` variant (`HITMotion.emphasis(reduceMotion:)`): `quick`/`standard` become instant,
`enter`/`exit`/`emphasis` a 100 ms ease, `celebrate` nil. Pass `@Environment(\.accessibilityReduceMotion)`, or
read `@HITEffectsSetting private var effects` and use `effects.animation(.emphasis)`, which also calms the
larger movements when the app's Reduce Effects switch is on. `HITMotion.spring` is the deprecated old name of
`emphasis`.

```swift
.animation(HITMotion.quick(reduceMotion: reduceMotion), value: isHovered)
.animation(effects.animation(.emphasis), value: isOn)
withAnimation(effects.animation(.enter)) { showToast = true }
```

Built on the roles (round 17, brief 75; each measured frame by frame on the simulator and the Mac):
- **With the keyboard** (iPhone cards): `KeyboardObserver.height` moves on `KeyboardObserver.Follow`, the keyboard's
  own curve (an ease-out, `1 - e^(-t/τ)`, τ a fifth of the notification's duration), set on the next turn of the run
  loop: a SwiftUI change made inside UIKit's keyboard animation is drawn wrongly. Never animate with the keyboard
  any other way.
- **Panels** (Mac and iPad quick add, editor, shared task): `PanelBackdrop.transition` fades the backdrop and panel
  as the panel comes down 6 pt into place, in on `enter`, back up and out on `exit`. (Not a scale: under one, the
  editor's scrolling row of pills came to rest scrolled 2.5 pt off.)
- **The Mac sidebar's selection**: `macSidebarSelectionGlide(selection)` on a column of `MacSidebarRow`s draws one
  fill that glides to the selected row on `tabPill`, as the iPhone island's pill does.
- **Numbers** that change in place roll (`.contentTransition(.numericText(value:))` on `standard`).

## Hover (`HITHover.swift`)
`hitHover { isHovered = $0 }`, never `onHover`: what lies under an open card, a calendar, a toast or a sheet is not hovered, though
the mouse is over it. On the Mac the sidebar, each list row and each toolbar button follow the mouse on their own, whatever is drawn
over them, so a layer has to say that it is up:
- **A layer over part of the window**: `hoverCovered(by: isUp)` on the content under it, before the `overlay` that draws the layer.
- **Something small that floats** in the window (a toast, a tip): `hoverCoversWhileHovered()` on it. Never on what a popover shows: it
  covers nothing, and closing under the mouse it would leave its cover behind.
- **A new sheet**: `slateSheet()`, which has `hoverWindow()`. Without it nothing in the sheet is ever hovered.
- **A control in the Mac's toolbar**: `hitHover(in: .toolbar)`. The toolbar stays in use under a panel, so its buttons still light there.

`HoverSourcesTests` holds the sources to it, and `HoverCoverTests` moves a made-up mouse under each layer.

## The Mac's pointer (`HITPointer.swift`, round 45)
An I-beam lasts as long as the mouse is where a click would write. `PointerKeeper` sees to it for every field and every layer, by a hit
test as the app comes to rest, so a new field, card or tip has nothing to do for it. Nobody else sets a pointer by hand (`NSCursor…set()`,
a cursor rect, `.pointerStyle(.horizontalText)`): macOS never takes it back when the view goes.
- **A text view of our own** (an `NSTextView` in a representable): `PointerText` says what the pointer is over it, `cursorUpdate` and
  `mouseMoved` go to `PointerKeeper.heard`, `viewDidMoveToWindow` to `PointerKeeper.stands`, and `textPointer()` tells SwiftUI.
- **Another shape over a control** (a link, a handle): SwiftUI's own `.pointerStyle(.link)`, `.grabIdle`. The keeper leaves it alone.

`PointerSourcesTests` holds the sources to it, and `PointerTests` closes every card under a made-up mouse and goes over every field.

## Material (`HITMaterial.swift`)
`hitGlass(in:tint:interactive:fallback:)` is the one way to draw Liquid Glass: glass on iOS 26 / macOS 26 when
effects are allowed, the slate fill otherwise (`fallback`, else the tint, else `Theme.surface`). Glass is off
under Settings → Appearance → Reduce effects (`Preferences.reduceEffects`) and the system's Reduce
Transparency (`HITEffects.allowsGlass(osSupportsGlass:reduceEffects:reduceTransparency:)`, pure). Glass is a
highlight, not a wallpaper: bars, floating controls and moving highlights, never list rows or page backgrounds.

```swift
header.hitGlass(in: Rectangle())                                  // a bar
plus.hitGlass(in: Circle(), tint: Theme.accent, interactive: true) // a floating control
highlight.hitGlass(in: Capsule(), fallback: Theme.separator)      // keeps today's slate when glass is off
```

Where the components use glass (iOS 26 / macOS 26, effects allowed; build 5's slate look otherwise):
`HITSheetChrome`'s header bar (the content scrolls under it, `scrollEdgeEffectStyle(.soft, for: .top)`; this is
also the iPhone Settings sheet's bar), `HITSegmented`'s moving highlight, and the hover fill of an unselected
`HITChip`. Everything else stays slate.

## Themes (`Theme.swift`)
Four dark palettes (`ThemePalette.all`): **Slate** (default, build 5's colours), **Graphite** (neutral greys,
off-white `#E6E1D6` accent), **Midnight** (blue-black, cyan `#4FD1E8`), **Moss** (green-black, `#8FD694`). Each
has eight colours: `background`, `surface`, `elevated`, `separator`, `accent`, `secondaryText`, `text`,
`onAccent`. `Theme.background` etc. and `HITColor.text`/`.onAccent` read the current one from
`ThemeStore.shared` (`@Observable`, saved at `Preferences.theme`), so views redraw live when it changes. Never
cache a `Theme` colour in a `static let` or `@State`; read it in `body`. Due and priority colours are the same in
every theme. Every text/surface pair passes WCAG AA (`ThemeTests`).

## Which component
| Need | Use |
|---|---|
| The one main action on a screen (Save, Add, the quick-add submit) | `.buttonStyle(.hitPrimary)`; circle: `HITButtonStyle(.primary, shape: .circle)` |
| Any other visible button | `.hitSecondary` |
| Cancel, Done, quiet inline actions | `.hitGhost` |
| Delete / Remove / Reset | `.hitDestructive` (red outline, fills on hover/press) |
| A bare icon (toolbar, row accessory, sidebar "+") | `.hitIcon` / `HITIconButtonStyle(font:alignment:)` |
| Smaller buttons in rows | `HITButtonStyle(.secondary, size: .small)` (28 pt; regular is 34) |
| On/off | `Toggle(...).toggleStyle(.hit)` |
| Date, priority, project, label, reminder tokens | `HITChip`, several in `HITChipRow` (wraps) |
| A task's labels, or one label anywhere | `LabelsChip`; ask `HiddenFromClaude.shared.hides(name)`: the label that hides a task from Claude is gray (`HiddenFromClaude.gray`) with a lock, and its words stand in the labels card alone (`HiddenFromClaudeMark(says: true)`), elsewhere in `.help` and for VoiceOver; but only while Claude integration is on and it does hide |
| A task that is hidden from Claude, in a row | `TaskRowTitleLine(isHidden: task.isHiddenFromClaude)`: a small gray lock (`TaskRowLock`) at the end of the title's line, and `task.labelsInARow` under it, which leaves the hiding label out |
| A chip as a `Menu` label | `HITChipLabel` |
| Text input | `HITField` (single or `axis: .vertical`); a `TextField` you can't replace: `.textFieldStyle(HITTextFieldStyle())` |
| A task's description | `NotesBox` with a `NotesFormatter`: the words, their box, and the formatting buttons at its lower edge (below) |
| 2-4 exclusive options (P1-P4, date presets, a filter) | `HITSegmented` + `HITSegment`; `size: .small` (28 pt in all) beside small buttons |
| A color choice | `HITColorDots(selection: $hex, preview: .group(name))`: eight dots, and a wheel after the last (below) |
| A day (due date, deadline), a time and a repeat with it | the date menu, `DatePickerCard` (below); a calendar alone: `HITCalendar`, never the system `DatePicker` |
| An editor sheet | `HITSheetChrome` with `HITSection`s inside |
| A sheet whose pages open inside it (iPhone and iPad Settings) | `HITSheetPages`: the first screen under the bar, a page pushed in on `enter`/`exit` with "‹ back" in the bar, the edge swipe, Esc; never a second sheet |
| Settings-style lists | `HITGroup` of `HITMenuRow`s |
| A section's header over rows (Browse's "Groups +", a `HITGroup`'s title) | `HITSectionHeader`: the task lists' header type in grey, on the rows' edge, an optional "+"; one style everywhere (§7) |

All of them: hover state on macOS, 35% opacity when `.disabled`, Reduce Motion respected.

## Snippets
```swift
// Buttons
Button("Save", action: save).buttonStyle(.hitPrimary)
Button("Cancel") { dismiss() }.buttonStyle(.hitGhost)
Button { submit() } label: { Image(systemName: "arrow.up") }
    .buttonStyle(HITButtonStyle(.primary, shape: .circle))
    .disabled(title.isEmpty)

// Toggle: label left, 42x24 switch right; the whole row toggles.
Toggle("Haptics", isOn: $haptics).toggleStyle(.hit)

// Chips: tint colours the icon; selected fills with the tint. onDismiss adds an x.
HITChipRow {
    HITChip("Today", systemImage: "calendar", tint: .green, isSelected: hasDate) { showDate = true }
        .popover(isPresented: $showDate) { DatePopover() }
    HITChip("P2", systemImage: "flag.fill", tint: Priority.p2.color, isSelected: true) { showPriority = true }
    HITChip("@calls", systemImage: "tag", onDismiss: { remove(label) }) { }
}
Menu { projectButtons } label: { HITChipLabel("Inbox", systemImage: "tray") }
    .menuStyle(.button).buttonStyle(.plain).fixedSize()

// Fields: elevated box, accent focus ring, red ring when invalid. .onSubmit etc. pass through.
HITField("Task name", text: $title, autofocus: true).onSubmit(save)
HITField("Description", text: $notes, axis: .vertical, lineLimit: 1...6)
HITField("Search projects", text: $search, systemImage: "magnifyingglass", clearable: true)
HITField("Search", text: $search, focusRequests: searches)   // `searches += 1` puts the caret in it (Browse pressed again in the bar)

// Segmented
HITSegmented(selection: $priority, segments: Priority.allCases.map {
    HITSegment($0, "P\($0.rawValue)", systemImage: $0.symbol, tint: $0.color)
})

// Editor sheet: ghost Cancel left, title centred, primary right; Esc cancels, Cmd-Return saves.
// No NavigationStack; present with .sheet { … .slateSheet() }.
HITSheetChrome("New Project", isPrimaryEnabled: !name.isEmpty, onPrimary: save) {
    HITSection("Name") { HITField("Name", text: $name, autofocus: true).onSubmit(save) }
    HITSection("Color") { HITColorDots(selection: $colorHex, preview: .group(name)) }
}
// cancelTitle: nil gives a Done-only sheet; background: Theme.background for a page of groups.

// A sheet with pages (brief 86): any view inside opens one with @Environment(\.hitPages) var pages; pages(page).
HITSheetPages("Settings", path: $path, title: \.title, onPrimary: { dismiss() }) {
    HITGroup { HITMenuRow("General", systemImage: "gearshape") { path.append(.general) } }
} destination: { page in
    SettingsPageContent(page: page)
}

// Settings-style rows
HITGroup("Reminders", footer: "Only tasks with a time get a notification.") {
    HITMenuRow("Sound", systemImage: "speaker.wave.2", value: "Bubble") { open() }        // chevron
    HITMenuRow("Details", accessory: .expand(isExpanded: open)) { open.toggle() }        // turns down
    HITMenuRow("Back up now", systemImage: "externaldrive", accessory: .none) { backUp() }
    HITMenuRow("Reset…", systemImage: "arrow.counterclockwise", role: .destructive, accessory: .none) { reset() }
    HITMenuRow("Account", value: "Available")                                           // read-only
    HITMenuRow("Custom", systemImage: "waveform") { Button("Remove") { }.buttonStyle(HITButtonStyle(.destructive, size: .small)) }
    Toggle(isOn: $on) { HITMenuRowLabel("Notify", subtitle: "…", systemImage: "bell") }
        .toggleStyle(.hit).hitRowPadding()   // any other content in a group: .hitRowPadding()
}
```

## Calendar (`HITCalendar.swift`)
A month grid in Inter, drawn by us instead of the system graphical `DatePicker`: "November 2026" in
`HITType.headline`, ‹ and › with a dot between them that returns to this month (accent while another month
shows; with `circlesOnEdges` the three stand over the last three columns), weekday initials in
`Theme.secondaryText`, then always six weeks of 32 pt day circles so the height never changes (`rowPitch` and
`controlSize` make room for a thumb). Today is ringed in the accent; the selected day is filled with it and its number is
`HITColor.onAccent`; the neighbouring months' days are dimmed and past days a little dimmer; hover fills
`Theme.elevated` (`quick`). With keyboard focus, the arrow keys move the selection (crossing months) and
Return picks it; a click picks at once. Weeks start on the user's choice (`Preferences.weekStartWeekday()`).
The grid maths is pure and tested: `HITCalendar.weeks(for:month:weekStart:calendar:)`,
`weekdayInitials(weekStart:calendar:)`, `moved(_:_:calendar:)`.

```swift
HITCalendar(selection: due, today: now, weekStart: Preferences.weekStartWeekday(),
            focusTrigger: focusRequest) { day in onPick(day) }
```

## Colors a person picks (`HITColorWheel.swift`, round 45)
`HITColorDots` is the quick way; the ring after its last dot opens `HITColorWheel` under it, in place: a disc of hue and saturation, a
slider for the brightness, the hex value to type or paste, and the Group, label or filter as a list will show it (`HITColorPreview`).
- **Draw a stored color with `Color(itemHex:)`**, never `Color(hex:)`: it can be any color now, and one too dark for our backgrounds is
  drawn lighter (`HexColor.readable`, core), while the store keeps what was picked. `ColorWheelTests` holds the sources to it.
- A sheet makes room when told (`onWheel`): `ProjectEditorView` comes all the way up on an iPhone, so nothing of the wheel is to scroll to.
- The arithmetic (hex, hue, luminance, the name VoiceOver says) is core's `HexColor` and `HueColor`, tested without a view.
- For VoiceOver a control of our own gets `accessibilityAdjustableAction`, one element for each value (`AdjustableValue`).
- A test that presses a SwiftUI gesture in a hosted Mac window needs a key window **and** a hosting view that accepts the first mouse
  (`ColorWheelTests.FirstMouse`): the app is never in front there, and AppKit then gives a click to buttons only.

## Sounds (`HITList/Support/Delight/`, `dev/sounds/`)
`SoundSet` names the two pairs, `CompletionSound` and `AddSound` the sounds. The gun's four are two shots and two loads of the eight that
`dev/sounds/guns.py` cuts from recordings (`dev/sounds/recordings/`, CC0); `--install <two shots> <two loads>` puts others in, with their
names. A new sound is measured by `measure.py` against the ones there are, and `hear.swift` says what a trained ear calls it: at the same
LUFS a wide sound is twice as loud to the ear as a narrow one and a dull one drowns in a room, so go by the sone in a room. A screen test
that would make a sound passes `-muteSounds YES`.

## Popouts (`HITList/Views/Popouts/`)
There is no detail column: tasks are added and opened in two popouts, presented by the one
`PopoutController` that `ContentView` puts in the environment and draws with `PopoutHost`.

| Popout | iPhone | Mac (and iPad) |
|---|---|---|
| `QuickAddPopout` (new task) | detached oval (`ovalCardChrome()`: 28 pt continuous corners, slate `Theme.surface`, hairline border, shadow) inset 12 pt from the screen edges, floating 12 pt above the keyboard over a black 0.5 backdrop that closes on tap; opened by the oval accent "+" above the tab bar's right end (`MobileShell`; iPad keeps the floating "+") | the same contents in the 560 pt panel centred ~18% from the top over a dimmed backdrop; opened by ⌘N and the toolbar "+" |
| Inline add (same card, in place) | the "Add task" row opens the oval card | the "Add task" row at the end of a list expands into the card, in view and without the list moving (`InlineCardInView`; the row has `ListMetrics.addRowRoom` under it) |
| `TaskPopout` (open a task) | bottom sheet, medium/large detents, grabber: a title card (check circle, title, Group row, date row), value pills (Description, Priority, Reminder, Labels, Repeat, Deadline, Location), the Sub-tasks checklist, and one Confirm pill that saves typing and closes (brief 32) | the same top-centred panel; ⌘Return confirms |

```swift
// A list that tasks can be added into: ⌘N context, floating "+" (iOS) or toolbar "+" (Mac).
content.quickAddEntry(.project(name: project.name))
// The last row of the list.
Section { InlineAddRow(context: .today, key: "list", room: ListMetrics.addRowRoom) }
// Opening a task: select its row in a List(selection: popouts.selection), or
popouts.open(task)
```
- `QuickAddContext` sets the defaults: Today/Upcoming = today without a time, an Upcoming day = that
  day, a project = that project, a label = that label, Inbox = undated in the Inbox.
- The quick-add card, top to bottom: the title (placeholder "Task Name", `HITType.taskName`, Inter 19
  bold, `TokenHighlightField(bordered: false)` since the card is the frame), any revealed Description /
  Location fields, then one slim horizontally scrolling bar of `HITChip(size: .compact)` chips (30 pt capsules; an untitled chip is a 30 pt icon
  circle): **"+"**, **Date** ("Today" in green from Today, "Date" elsewhere), **Priority**, **Reminder**
  ("11:00 AM · 15 min before"), **Group** (its name, or "Inbox"), then **Labels**, **Deadline**,
  **Repeat** once set or picked from "+". Last, × and the pill: at the end of the chips' line on the Mac and the iPad, on a
  line of their own on the iPhone and the board (`QuickAddPopout.Metrics`: 87 pt in a list, 97 as the Mac's panel, 151 on the
  iPhone, 127 on the board). The toast says where the task went ("Added to Inbox · Open").
- **The pill** (`QuickAddPill`, brief 237): the arrow that adds from the first letter on; with nothing to add the microphone (`waveform`,
  accent on the hollow pill); while it listens, stop with four bars that follow the voice. `SpeechListener` writes the words into the title
  and never adds. What went wrong is one line under the title (`QuickAddNoticeLine`).
- **Several pasted lines** (`PastedTasksQuestion`): in the chips' place the first three tasks with their days, then × · Keep as one · Add 7 tasks.
- **"+"** is a menu: Paste (while the clipboard holds text), Description, Labels, Location, Deadline, Repeat. Picking one reveals it in the card
  (`QuickAddDraft.reveal`): Description and Location are fields that take the cursor; Labels, Deadline and
  Repeat add their chip to the bar and open its popover. Deadline and Location have no text token; they
  live in `QuickAddDraft` (`deadline`, `locationName`) and reach `QuickAddResult` and `TaskActions.create`.
- `QuickAddDraft` keeps the text and the chips in step (typing fills chips; picking a chip writes its
  token: `tomorrow`, `5:30pm`, `p2`, `#"Two Words"`, `@label`, `every weekday`, `!15mb`). Pure; see
  `PopoutTests`. Example: "Haircut tom 11am p1 !15mb" = Tomorrow · P1 · 11:00 AM · 15 min before.
- **Relative times** (`DateExpressionParser.matchRelativeTime`): "in 10 minutes", "in 10 min", "in two
  hours", "in an hour", "in half an hour" set the due time that far from now, to the minute; "in 3 days",
  "in a week", "in 2 weeks", "in a month" set the day (number words one to twelve, or digits), keeping a
  time typed beside them. One `.date` token. Minutes and hours need "in": "Run 10 minutes" is a title.
- **Reminder grammar** (HITListCore `ReminderPhrase`, `ReminderOffset`; brief 48, 0.7.0): `!15m`, `!2h`,
  `!1d`, `!1h30m` = a reminder that long **from now**, with or without a due date (`TaskItem.reminderDate`);
  `!15mb`, `!1hb`, `!1db` = that long **before** the due time, which needs a time ("tom 11am", "in 2 hours");
  `!0` or `!at` = at the due time. Nothing else is one (`!`, `!0mb`, `!m`, `!15` stay title text). A "!" phrase
  lights up and counts only once it is complete: followed by a space, or at Confirm. One from-now and one
  before-due reminder may stand together; a later one of the same kind overrides. It tints like a time. The Reminder card's offsets (At time, 5, 10,
  15, 30 min, 1 hour, 1 day before, two per row, and a custom "N min before" field) write the token and
  stay open so a time can follow; a time (typed or 9 AM / Noon / 5 PM / 8 PM) closes it. The card says
  when it fires ("Fires 10:45 AM"). Stored as `TaskItem.reminderOffsetMinutes` (nil = at the time);
  the notification goes out at due − offset reading "in 15 min · Haircut" (`NotificationPlan`).
- **The date menu** (`Pickers/DatePickerCard.swift`, brief 242) is what opens wherever a date is picked: the editor's date and deadline,
  quick add's chips, "Reschedule…" and the calendar button of a row, the board's overdue tasks, a shared task, Review Inbox. It opens on
  its choices, a list of full-width rows (`DateMenuRow`: Today, Tomorrow, This weekend, Next week, No date where there is one to take
  away; a hairline; Pick a date…, Time, Repeat), the day each means at its right in the secondary color and a check mark on the one in
  force. One press picks and closes. The last three open a step in the same place with a way back; the menu goes to a step's height in the
  motion the steps change in, and the calendar fills the card its choices were in. Symbols and words stand in the editor's two columns
  (`DateMenuMetrics`). A new step is a page in `DatePickerCard`, its rows a `DateMenuList`; never a second card.
  On an iPhone it is a sheet from the bottom (`PickerSheet`), as tall as its content, rows 52 pt on the glass; under quick add it takes the
  keyboard's place and the card stands on whichever is there (`KeyboardObserver.top`). On an iPad it is a popover of the same rows. On the
  Mac it is a 260 pt card in the window, solid slate whatever the effects (it is read from top to bottom, and glass showed the pills under
  it between its lines). It never covers the task's title (`PickerPlacement.menu`: under its row, else beside its words, else above; from
  a chip or a tile above before beside, where its neighbors are; `pickerTitle()` says which text the title is) and has the keys as soon as
  it is open (`PickerKeys`): ↑ ↓ Return, T M W N for the four days, Esc a step back and then closed.
- **Picker cards.** Each chip opens a card through `pickerAnchor(_ kind:isPresented:content:)`, and each
  popout's root has one `pickerOverlay()` (`Views/Popouts/Pickers/PickerPresenter.swift`). On the Mac the
  card is drawn inside the window, never as an `NSPopover`: below its chip, above it when there is no
  room, slid inside when neither fits, and clamped so it never leaves the window
  (`PickerPlacement.frame(anchor:cardSize:bounds:)`, tested). It is `Theme.surface` (glass when effects
  are allowed) with a hairline border, 14 pt corners and a soft shadow, in and out with `enter`/`exit`.
  Escape and a click outside close only the card (not the popout); picking closes it; Tab moves the
  keyboard into it and closing gives it back to the title. Because the popout panel clips what it draws,
  the card lives on one transparent layer over the window's content (`PickerLayerHost`) and a local event
  monitor handles Escape, Tab and clicks while a card is open. iPhone and iPad keep SwiftUI popovers.
- The cards: `DatePickerCard` (above; the Deadline's has `title: "Deadline"` and no time or repeat),
  `ReminderPickerCard`, and in `PopoutPickers.swift` priority, group, labels, repeat and location. A typed time
  ("9am", "17:30", "noon") is a `PickerTimeField`. They are shared by both popouts.
  `TaskPopout` shows Deadline and Location chips when set (tap to edit, × to remove) and offers Location /
  Deadline in its `…` menu.
- Return saves and keeps the card open and empty; Esc, × or a tap on the backdrop closes. Completing in
  `TaskPopout` plays the usual completion feedback, closes it, and shows the undo toast.

## Descriptions (`HITList/Views/Popouts/NotesField/`, round 44)
`NotesField` is a small text editor: bold, italic, underline, strikethrough, code, links, bullets and numbers of five
levels. It shows words and never a mark, and speaks Markdown with its owner (`TaskItem.notes`; core's `Notes/` reads,
writes and edits it without a view). Return makes a line, ⌘Return is the owner's `onSubmit`, Esc the card's.
- `NotesEditor` is what both platforms' text views share: a new rule for a key goes into core's `NotesEditing`, never into a
  view. `NotesLook` has every font, colour and distance; `NotesTextStack.restyle` makes them from two attributes of ours, so
  nothing else a letter carries is ever stored. Never set a text view's `font`: it takes the styles from every letter.
- Undo is whole states (`NotesHistory` says why the system's was no use).
- **`NotesBox`** is what a card draws (round 45): the field, its box and, while it is written in, the formatting buttons at the box's
  lower edge under a thin line. In quick add the box is always there (`place: .box`); in the editors the words stand plainly under the title
  and get their box with the writing (`place: .card`), in room they have anyway. The words never move for it, and what is below the box goes
  down by the buttons' height alone (`NotesFormatBar.height`). The iPhone's quick add stands on the keyboard and grows upward: its foot
  takes one line instead of two meanwhile (`QuickAddFoot`), 40 pt for 40.
- Where the box goes on under the card's foot, which stands over the keyboard, the buttons stand at the edge of what one sees of it
  (`NotesFormatBar.lift`), and the caret's line is kept above them (`NotesField.foot`).
- `formatter.expect()` where a control leads to the description: the buttons come with the box and not after the keyboard. The box reads
  `NotesFormatter.isUp`, the buttons the rest: a card that read what is on at the caret would be drawn again at every move of it.
- The keys are `NotesKey`; their combinations stand once, in `HITShortcuts`. Esc is told by the text itself (`onExit`).

```swift
@State private var isWriting = false // plain, as the title's
@State private var formatter = NotesFormatter()
NotesBox(text: $draft.notes, focus: $isWriting, formatter: formatter, identifier: "editorDescription", onExit: close, onSubmit: confirm)
    .padding(NotesBox.outsets) // in the title card
```

## Places (`HITList/Views/Places/`)
Every list and the Flipboard open where they were left: `.keepsPlace(page, now:, opening:) { sections }` on a `List`,
`.keepsScrollPlace(page, now:)` on a `ScrollView`. A list's place is its top rows by name and offset, so what is completed
or synced meanwhile moves nothing; it is set in the page's first layout, in the collection view or the table underneath,
since SwiftUI's own scroll positions do nothing to a `List`. Name every section and row the list draws, in order: with one
missing the keeper does nothing and the page opens at its top (`ListPlaceKeeperTests.testEveryPageNamesTheRowsItDraws`).
Today opens at the day (`PageOpening.section`), "↑ 12 overdue" (`OverdueAbove`) in its header. What is kept, and for
how long: `PagePlaces`. Screen tests that open one store more than once pass `-forgetPlaces`.

## The iPhone's shell (`HITList/Views/Tabs/`)
`MobileTab` names the pages, `MobileTab.bar` the four the island has a button for: Inbox, Today, Upcoming, Browse. The Flipboard is a page
as they are, with two ways in (round 46):
- **Behind Today** (`TabCard`, `TabHold`): held for 0.4 s the button turns over, and shows that side for as long as the Flipboard is on show,
  whoever opened it (`MobileTab.barButton`). The hold is the button's own press that lasts, no gesture: a plain press waits for nothing.
  Off at the accessibility text sizes, where a finger that stays gets the system's large picture of the button.
- **At the top left** of Inbox, Today and Upcoming (`FlipboardButton`, an item of `screenChrome`'s bar). On the Flipboard it is lit and leads
  back to where one came from, with the list that was open there (`ShellPlace.beforeFlipboard`).
- Nothing stands at the bottom left: a toast has the line of the "+" to itself (`PopoutHost.phoneToastInsets`).
- The top right holds two controls on every page of every device: the page's own, then Settings (`screenChrome`).
- A page asks something of the shell through `mobileChrome?.pages` (`ShellPages`), never through a closure or a `Binding` it is handed.
- What answers a press is drawn first and by itself (`IslandPill`, `TabCard`), the page a frame later (`MobileShell.turn(to:)`).

## Notices (`HITList/Views/Notices/`, round 45)
What HITList has to say by itself (an update is out; what iOS's question about the icon's number is for) is a `Notice` offered to
`NoticeDesk.shared`, never a card, sheet or alert of its own. The desk shows one at a time, once HITList has been in front for
four seconds with nothing over the lists, and the next only after the person has left and come back. `holds` is asked at that
moment, so nothing settled is said; `shown` is where "once" is written down. A symbol, a title, two sentences at most, "Not now"
and one button: above the "+" on the iPhone, at the window's top right on the Mac, the iPad and the Duo's inner display.

## Notes for builders
- `HITMenuRow("Title") { … }` with a statement closure is a tappable row; a closure that returns a
  view is the trailing control. Keep action closures non-empty.
- `HITGroup` puts hairlines between its direct children, including `if` and `ForEach` rows.
- System controls kept on purpose: `Menu` bodies, `confirmationDialog`, `alert`, file importer and
  exporter, navigation/toolbars, and `List` (swipe actions, selection, reordering). Style their
  labels, not their chrome.
