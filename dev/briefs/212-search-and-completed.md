# 212: search shows at most three completed tasks, and Completed can be searched

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 39 record, the Round 40 block), then core's
`TaskOrdering.swift` (`search`, lines 272 to 284) and `SearchIntent.swift`, `HITList/Views/Search/SearchScreen.swift`
and `SidebarSearch.swift` (`SearchResultsModel`), the search half of `HITList/Views/Tabs/BrowseView.swift`
(`BrowseSearchResults`, `SearchResults`), `HITList/Views/CompletedPaging.swift`, `ShowCompletedWindow.swift`
(`ShowCompletedFoot`, the row that already leads to Completed), and how `TaskListView.swift` draws the Completed
list (`selection == .completed`, lines 97 to 108 and 377 to 380).

George, 2026-12-03, the day before he brings about five thousand completed tasks over from Todoist:

> Completed tasks should only be visible when sought out by the user; I largely only use completed tasks to search
> for prior information. I rarely even open the Completed tasks page in Todoist, I just search for information in a
> completed task/description using the search bar and a max of 2-3 completed tasks will appear directly below the
> search bar (one of which is always what I'm looking for) and if not there's a button to head to the full Completed
> tasks page to perform a more rigorous search if needed.

## What is there now

A plain-text search (not a filter query) lists every match in one section headed "N tasks": the open ones, then every
completed one, struck through, with no cap (`TaskOrdering.search`). With five thousand completed tasks a common word
lists hundreds of old rows. The Completed screen has no search of its own. Completing a row in the results shows no
toast.

## The rule

1. **Open tasks as now.** The open matches, in today's order, under their own count.
2. **Then "Completed": at most three** (one constant, in core, with a test that names it). Which three: a match in the
   title before a match only in the notes; inside each, the most recently completed first. Struck through as now, each
   opens its card as now. No completed match: no section.
3. **Then, when more than three completed tasks match, one row that leads to the rest**: "All N completed matches" (word
   it in the app's voice; `ShowCompletedFoot` is the nearest thing there is). It opens the Completed screen with the
   search text already in that screen's own search field (item 4). On the Mac through `openList(.completed)`; on the
   iPhone as `ShowCompletedFoot` goes there. With three or fewer, no row.
4. **Completed gets a search field of its own** ("Search completed"), at the top of the Completed screen on both
   platforms, in the app's own field style (`HITField`; the only `.searchable` in the app is `InboxPicker`'s, do not add
   another). Typing narrows Completed by the same rule as search (every word, in the title or the notes, whatever the
   case or the accents), over **every** completed task and not only the page that is loaded, most recently completed
   first, paged as now (`CompletedPaging`). Empty field: Completed exactly as it is today. A field that finds nothing
   says so (`EmptyListWords`). The text is the screen's own state: leaving Completed forgets it.
5. **No keystroke walks every completed task in memory.** The count and the three rows come from fetches with a
   predicate and a limit (`fetchCount`, `fetchLimit`), and so does the Completed screen's narrowed list. Say how search
   finds its open matches today and what a keystroke costs before and after on `-seedGrownStore 500,5000` and
   `500,50000` (the probe's `store` plan measures a list; add search to what it measures if that is the short way).
   If a predicate cannot say "whatever the accents", say what it can and how the three rows stay right.
6. **A filter query is unchanged**: it hides completed tasks unless its words name them (`mentionsCompleted`), and
   shows no Completed section of this kind.
7. **Completing or reopening a row in the results shows the list's toast with Undo** (`.completionToast`), as
   `TaskListView` does, on both platforms. (213 adds a toast for moves to the lists; the search rows are yours. Use what
   is on master today.)
8. A hidden Flipboard switch stays out, subtasks stay out, as now.
9. VoiceOver reads the section's heading and the row ("All 41 completed matches, button"); identifiers
   `searchCompletedSection`, `searchAllCompleted`, `completedSearchField`.

## Yours, and not

Yours: `TaskOrdering.search` and what it needs in core; `HITList/Views/Search/**`; the search half of
`Views/Tabs/BrowseView.swift`; `Views/CompletedPaging.swift`; in `Views/TaskListView.swift` only the Completed list's
query and the field above it (name the lines in your report: 213 has that file's swipes and its toast). New files
beside them. Tests: `TaskOrderingTests.testSearchMatchesTitlesAndNotesIncludingCompletedTasks` and
`ListRulesTests.testBrowseSearchFindsCompletedTasksAndNotes` change on purpose; say each old and new expectation.

Not yours: `TaskRow.swift`, the popouts, Settings, the models, anything under `Services/`.

## Proof

- A failing test first for each of items 2, 3 and 4.
- Core tests for the cap and the order of the three; app tests on an in-memory store for the count, the row, the
  narrowed Completed list across more than one page, and a query of two words.
- A UI test on an iPhone 16 simulator: a search with five completed matches shows three and the row; the row opens
  Completed with the text in its field and all five listed; clearing the field shows Completed whole.
- The Mac: hosted tests and no screen captures (the Round 40 block says why).
- Pictures on the iPhone 16 simulator: the results with the Completed section, Completed narrowed, Completed with
  nothing found. Look at each before you report it: no text against a border (12 pt from the screen's edge, 8 pt
  inside a row).
- The keystroke's cost, old beside new, on both store sizes.
