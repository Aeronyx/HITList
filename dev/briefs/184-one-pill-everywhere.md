# 184: one pill of one size on every screen; Upcoming's layout inside its menu; Settings under the guide

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block, the Round 37
record), then `HITList/Support/DesignSystem/README.md`, `HITList/Views/Tabs/ScreenMenu.swift` whole (its header says
what the top-right controls are and why), `dev/SUPERVISOR.md` section 7 for what George has decided about them
(briefs 35, 66, 70, 99, 106), and every `.screenChrome {` call in the app (`grep -rn 'screenChrome' HITList`).

George, 2026-12-01, on 0.9.20:

> The Upcoming page should not have two hamburger menus next to each other, I also made a rule that the top right
> button box on iOS should be a consistent width. Put List vs Week mode as an option inside the Filters menu and
> standardize that widget's width on all pages.

> Put Settings below the Quick Add guide on iOS.

## What is there now

- `screenChrome` gives every screen the bolt and a pill of two controls: the screen's own (the filter lines of
  `ViewOptionsMenu` on a list, New… on Browse, the flip sound on the Flipboard) and the magnifying glass or gear.
- Upcoming passes two controls for the first slot: `layoutMenu` (brief 161's List and Week, a menu behind a glyph
  much like the filter lines) and its `ViewOptionsMenu`. So its pill has three controls and is wider than every other
  screen's, on the iPhone, the iPad and the Mac alike. On the Mac that breaks brief 66's rule in the same way
  (`ScreenControlMetrics`: "the pill keeps its width from screen to screen").
- On the iPhone and iPad the pill is the system's toolbar group and each control is as wide as its glyph makes it:
  `screenControlFrame()` fixes the frame on the Mac only. The Duo's title row has its own fixed pill
  (`TitleRowControlMetrics`).
- Browse's last section is Completed, Settings, Quick add guide (`BrowseView.lastRows`).

## What to build

1. **Upcoming's layout is a choice inside its view options**, on every platform: the menu behind the filter lines
   opens with Layout (the two layouts by the names `UpcomingLayout.title(showsBoard:)` gives them, the current one
   ticked, each with its symbol), then what is there now (Show overdue, Days shown where it applies), then the
   screen's own items under their divider (Jump to today). `layoutMenu` leaves the bar. The choice is still kept per
   device under the same key, and it still takes effect at once. Keep an identifier a test can find the choice by.
2. **The pill is the same on every screen of a device**: two controls, each in the same frame whatever its glyph, the
   same gap between them, the same distance from the bolt and from the screen's edge. On the iPhone and iPad give
   the two controls a frame of their own as the Mac has (do not shrink a 44 pt target; widen the narrow ones to the
   widest). Measure before and after, on every screen that has the pill: Inbox, Today, Upcoming (both layouts), the
   Flipboard, Browse, a Group, a label's list, a saved filter's list, Completed, Shared Tasks if it has one, and any
   other `screenChrome` call you find. A UI test walks them and fails if the pill's frame, or either control's,
   differs between any two by more than half a point; a second walks the Mac's (or a hosted test measures them, as
   `MobileChromeTests` pins the Duo's). If a screen has a different number of controls for a reason, that is a
   finding: say which and why, and make it two.
3. **Settings is the last row of Browse**, under Quick add guide: Completed, Quick add guide, Settings. The comment
   that says why the guide sits under Settings goes; the tests that pin the order follow. Nothing else about either
   row changes. (The Mac and the iPad's sidebar have no such pair; if you find one anywhere else on iOS, put it in the
   same order and say where.)

Decide what this brief does not say the way the app already decided it elsewhere, and list each such choice in your
report as George's to reverse.

## What you may not change

- The bolt, what the magnifying glass and gear do, the Duo's column budget.
- Rows, their swipes and their menus: brief 183 edits those regions of `UpcomingView.swift`, `TaskListView.swift` and
  `InboxView.swift` at this moment. In those three files you touch the `.screenChrome { … }` call, `layoutMenu` and
  the layout's own state, nothing else.
- What a layout shows: `UpcomingWeekView` and the board are as they are.

## Ownership

`HITList/Views/Tabs/ScreenMenu.swift`, `MobileShell.swift`, `BrowseView.swift`; the toolbar pill's files in
`HITList/Support/DesignSystem/`; the `.screenChrome { … }` call (and what it passes) in every view that has one;
`Upcoming/UpcomingView.swift`'s `layoutMenu` and layout state; their tests (`MobileChromeTests`, the UI classes that
tap `upcomingLayout`, Browse's order) and new ones of your own (`ScreenPillUITests`). Nothing in `dev/`,
`CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first (the walk that measures the pill fails on Upcoming today), then green: core, Mac and iPhone
  suites; your UI class, the Upcoming and Browse UI classes, and the Duo's (`DuoColumnUITests`, on an `iPhone Duo`
  simulator, one simulator booted at a time) to their last test.
- The numbers: a table in your report of the pill's frame on each screen, before and after, iPhone 16 and Mac.
- Pictures in `round-38/184/` in the notes folder, dark, demo data: the top of every screen in item 2's list on an
  iPhone 16 simulator, before (0.9.20) beside after, as one sheet; Upcoming's menu open in each layout; Browse's
  last section; the Mac's toolbar on Upcoming and on a list, before and after. Read each for the floors.
- The Mac at rest on Upcoming: 0.0% CPU between a companion's moves, as before (nothing endless in the toolbar).
- Your report: what a person will see, in words George could paste into release notes; each choice of yours he might
  reverse; the table COMMON asks for.
