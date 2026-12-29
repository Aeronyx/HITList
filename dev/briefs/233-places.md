# 233. A page keeps its place, Today opens at today, and a calm change of page (round 44)

George's words: `ROUND-44.md`, fourth point. The report `places` is the design (its option A) and is taken whole, with these decisions:

1. **The calm change of page first**, as a commit of its own: no 6 pt rise (it takes the page off the top safe area and lays its list out again in every frame), the leaving page stays opaque underneath
   and the new one fades in over it (0.16 s, on top by `zIndex`). Film it before and after on a simulator and give the numbers.
2. **`PagePlaces` and `ListPlaceKeeper`** (`Views/Places/`): the rows at the top by id and offset, set in the page's first layout, never seen to move. Inbox, Today, Upcoming and the Flipboard, across a restart
   too; Groups, labels and filters on the Mac and iPad while the app runs. Pages of other tabs are still never kept alive.
3. **Today opens at today**: the day's header at the top when its tasks fill the page, else the end of the list in view; Overdue one pull above. On the iPhone's tab, on the Mac's sidebar row, at a launch.
   The kept place wins on the same day; **a place up in Overdue is kept for five minutes only** (`PagePlace.keptAt`), then, after a restart and on a new day Today opens at today. A second press on the open tab
   goes to today, a third to the very top.
4. **Overdue stays noticed**: "↑ 12 overdue" at the end of the day's header, red, 44 pt to tap, scrolls to the top. The calendar's events stand directly above the day's header when there are overdue tasks.
5. A list pushed from Browse is still gone when its tab is left (George, 2026-11-07), and opens at its top.
6. The way a page opens must cost no more than 20 ms over 1.0.2 (`ResponseAutopilot`, the `runs` line; the notes folder's `ab.sh` shows how).

The keeper does nothing when the list's sections and rows are not the ones it was told (a test for every page), never moves a list under a finger, and reads once after a scroll, then rests. iOS and
macOS 26 are not on this Mac: write the hosted tests so that GitHub's run proves them there. The screen tests get a launch argument that forgets the places. Others change these files too: `TaskListView`,
`InboxView`, `UpcomingView` (228, 230), `SidebarView` (229, 230), `MobileShell` (234, the pages' `mobileChrome`): small changes, one place each.
