# 242. The date menu (round 45)

George, with two pictures: "The task edit menu for dates is quite awkward on both devices; on macOS it partially blocks the task title, and on iOS the whole thing is a mess; many boxes are too close
to the edge/don't have enough padding, the whole thing is a bit cramped, and simply changing the task to 'Tomorrow' requires the user to reach up and press a tiny button. Firstly, the calendar
shouldn't even pop up initially; it should start with a quickset of options including Today, Tomorrow, Next Week, Weekend, and No Date, and then an option to pop out the calendar. Design this
whole implementation to be much sleeker and more user-friendly."

**Step one, the choices**, a list of full-width rows and nothing else:

    [icon] Today          Wed
    [icon] Tomorrow       Thu
    [icon] This weekend   Sat, Jan 2
    [icon] Next week      Mon, Jan 4
    [icon] No date
    ---------------------------------
    [icon] Pick a date…            >
    [icon] Time           9:00 AM  >
    [icon] Repeat         Never    >

- The day each one means stands at its right in the secondary color; the one in force has a check mark. A date that is none of the four is named on "Pick a date…" ("Fri, Jan 15"). "No date" is there only
  when there is a date to take away. The four keep the colors and symbols they have today.
- One press on a choice sets it and closes the menu. "Pick a date…" opens the calendar **in the same place**, the menu growing into it with one calm motion, the choices folding to one line above or away, with a
  way back. Time and Repeat open their own step in the same way. Whoever has a time or a repeat keeps it when only the day changes.
- **iPhone**: a sheet from the bottom, under the thumb: rows at least 52 pt tall across the whole width, 16 pt from its edges inside, a grabber, no arrow, only as tall as it needs. The calendar step makes it
  taller; days at least 44 pt apart. With the keyboard up (quick add), the sheet takes the keyboard's place and gives it back, and the card above does not jump. **iPad**: a popover of the same rows.
- **Mac**: a card about 260 pt wide at the date's own row or chip, never over the task's title: under it, else beside it, else above, in any window size we allow (`PickerPlacement`). Up, Down, Return, Escape; T, M, W,
  N for the four choices, shown faintly at the right on hover only. The calendar step fits the same card without moving its top edge.
- Spacing by the design system: 12 pt inside at least, 8 between, nothing nearer to a rounded border than `CardInsetsUITests` allows.

**Everywhere a date is picked**: the editor's date and deadline (title "Deadline", "No deadline"), quick add's chip, a row's calendar button and "Reschedule…", several tasks at once, Upcoming's
board, Shared Tasks, Review Inbox. One view, one set of words. The old tile row goes. Quick add's typed dates, the `Dates` rules (`DatePreset`), and what a pick saves do not change.

**Show it before you polish it**: after the first working version take pictures of step one and the calendar step on an iPhone 16 and on the Mac (a hosted window) and look at them as George would: to the
pixel, one hand, half asleep. Then an iPad, a folded Duo (short screen), the largest text size, Reduce Motion, VoiceOver. Save the final pictures under `build.noindex/shots/242/` and name them in the report.

Others near you: 244 (`TaskPopout`, `QuickAddPopout`: the description's buttons), 241 (the Mac's rows). The Reminder card and the Repeat card keep their contents.
