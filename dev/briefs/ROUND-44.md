# Round 44: the first day with HITList as the main app (2026-12-28, evening; for 1.0.3)

## What George asked

1.0.2 is on both their devices, the last import from Todoist went well and Claude Duet works with HITList. Their notes of the first day, in their words:

> * The in-list "Add task" button on macOS is a bit finicky and poorly implemented. It doesn't have enough scroll space/padding below it and also the
>   task box pops up hidden beneath the bottom until you scroll because there isn't enough space to show it. Compare this to screenshots 3 and 4
>   [Todoist] where both the "Add task" button and the task box itself have enough space/padding to fit on the bottom cleanly without even moving the
>   task list. Overall, our task list is a bit too jumpy when adding/completing tasks on both devices and the task box should probably be a bit
>   smaller/not as tall. Please make improvements here as it's one of the main points of interaction with the app.
> * Then, in the fifth screenshot, I'm showing how hovering over a task with the cursor on macOS should bring up a few user options including the grabable
>   icon on the far left allowing the user to drag and drop the task (which is actually a rejected operation for most of my personal usage as my tasks
>   are always ordered/filtered by priority, date, and time, making drag-and-drop impossible/a toast should pop up saying so like "Cannot move because of
>   set sorting option", but it's still both a nice visual to show which task is hovered and an ability that other users might want) as well as a few
>   options to quick edit/comment on the task on the far upper right side. I don't care much about the right-side buttons as users can simply just select
>   the task to view all of their edit options, but I do want to have at least a button or two that makes it clear which task is hovered and makes the
>   app feel a bit more responsive/interactive.
> * It's pouring rain outside but my creature (Glim) doesn't appear to be getting rained on (on macOS; Button on my iPhone is getting rained on correctly).
> * Switching between tabs on the bottom bar feels slightly better in 1.0.2 but it's still not quite snappy/the screen transition is a bit jumpy/flickery;
>   in any case, the speed is perfectly fine for now, but the functionality is still lacking; my place on a given tab should be kept between moves,
>   especially on the "Today" tab where if I'm already at the bottom of the page under all of my overdue tasks, it should stay there, even after an app
>   restart. I don't want to have to scroll down past all of my overdue tasks every time I open the "Today" tab if I was already viewing the bottom of the
>   list where my actual current tasks are (as I almost always am). Pressing the Today tab on iOS or macOS should honestly default you to the bottom of the
>   page (where your Today tasks actually reside) rather than your Overdue ones.
> * My mouse on macOS still has hover effects on the app even when there's something superimposing the buttons it's "hovering" e.x. in the 6th attached
>   screenshot you can see where my mouse was hovering the "Flipboard" tab despite the "Add task" box being the focus of the app in that moment.
> * Adding a task should have a small sound!
> * The buttons on the top right of every iOS tab (Layout/Filters/Volume and Browse) are spaced slightly too far apart, and also the Settings button should
>   be a bit more obvious than being hidden behind Browse. Perhaps make the Settings button appear as one of the buttons on the Flipboard instead of Volume,
>   but I also don't love that idea because Settings should always be top right and I don't want to move the Browse button around inconsistently. Come up
>   with a better option here.
> * "Descriptions" need a big upgrade and should function as full mini-text editors with bolding, bullet points, underlines, smart spacing, etc. I just tried
>   to press return/enter to start a newline on macOS and all it did was highlight the whole box.
>
> Some iPhone settings/permissions that HITList could benefit from from having as options: Live Activities; Background App Refresh (seems important!); Paste
> from other apps; Use with Siri Requests; Microphone access.
>
> Finally, try to cut down on testing and preflight script time wherever possible; we've become a bit bloated with testing to the point where any change takes
> over an hour due to how much we check every single time. I understand that tests are important, but we haven't revised them in a while, so it's worth a look.

## How the round is cut

Ten readers traced each point first (read-only); their reports are the designs, and each brief says what of them was decided. Then a builder for each brief in a
work folder of its own, from the branch `round-44`, a reviewer told to break what came out, and the supervisor merges.

| Brief | What | Owns |
|---|---|---|
| 228 | The "Add task" row, its card, and how a list moves | `QuickAddEntry`, `QuickAddPopout` (layout), `CompactQuickAddCard`, `CompletionMotion`, `CompletionAnimator`, `UpcomingBoard`'s add card |
| 229 | What is covered is not hovered | `HITHover`, the 27 places that hover, `PickerPresenter` |
| 230 | A row under the mouse: handle, two buttons, drag, sort by hand | `TaskRow` (Mac), `TaskRowTools`, `TaskDrag`, the sidebar as a target, `ListSort` |
| 231 | Descriptions: Markdown read, written and edited, without a view | core `Notes/`, and whoever only shows a description |
| 232 | Descriptions: the editor | `Views/Popouts/NotesField/`, the three cards' description |
| 233 | A page keeps its place; Today opens at today; a calm change of page | `Views/Places/`, `MobileShell` (the change of tab), `HITTokens` (`TabSwitch`) |
| 234 | The top right corner of the iPhone | `ScreenMenu`, `BrowseView`'s bar, `DuoLayout` |
| 235 | Rain on the Mac's creature, and a sound for an added task | `Services/Weather`, `CompanionDirector`, `Support/Delight`, `DelightSettingsSection` |
| 236 | A task on the Lock Screen, the refresh in the background, "On this iPhone" in Settings | `Services/LiveTask`, `WidgetRefresh`, `GeneralSettingsSection` |
| 237 | Speak a task, paste several | `Services/Speech`, quick add's pill and "+" menu, core `PastedTasks` |
| 238 | A task said to Siri in one breath | `Services/Intents` |
| 239 | Tests and the release's checks in a fraction of the time | `scripts/`, `.github/`, the tests that go |

## Decided by the supervisor (George's to reverse)

Each brief lists its own. The ones they will see first:

- The iPhone's corner holds three buttons everywhere, closer together: the page's own, Browse, Settings, always in this order.
- Today opens at today's tasks, with "12 overdue" in the day's header as the way up. A place up in Overdue is kept for five minutes.
- A task dragged in a sorted list flies back and a toast says why; the Inbox and a Group can be sorted by hand.
- Descriptions are stored as Markdown in the field they always had.

## What became of it

All twelve briefs are in 1.0.3. Each builder's report names its choices; the ones George may want back:

- **Add task on the Mac**: the room under the row (80 pt) is the last row's own, because room given to the list itself (`safeAreaPadding`) made the window's
  lowest 80 pt deaf to clicks. Tasks checked within 380 ms of each other leave together.
- **Rows under the mouse**: the whole row can be dragged, not only the handle. With a long title the two buttons stand on the second line. A click with a
  tremble says nothing. By hand exists for the Inbox and for each Group, not for Today, labels or filters.
- **Corner**: 52 pt between the glyphs (61 before) is as close as the system's toolbar group goes.
- **Descriptions**: Undo keeps whole states of its own; there is no button for a link (an address or `[words](address)` becomes one).
- **Speech**: the keyboard's transcriber is asked before the newer one: right in 60 of 60 sentences here against 43. The arrow rests 0.7 s after the microphone.
- **Lock Screen**: "Show on the Lock Screen first" is off until switched on. A repeating task moved by hand to the date its completion would give leaves the
  Lock Screen, as a completion does: the two can't be told apart.
- **Siri**: only the new shapes of iOS 27 and macOS 27 are in. The older road (SiriKit), which alone puts "Use with Siri Requests" on HITList's page in
  iPhone Settings, is finished and left out: Apple retired it in iOS 27, and it needs the Siri capability on the App ID, which nobody has tried to sign with.
  The commit is kept as a patch in the notes folder (`round-44/sirikit-use-with-siri-requests.patch`).
- **A switch typed into quick add is heard as a task is** (the supervisor's; its brief had left switches silent).

George asked late in the evening to wrap up without unnecessary reviews: 229, 231, 235, 237 and 239 were reviewed and mended; the reviews of 228, 234 and 236 were
ended with what they had proven, which is mended; 230, 232, 233 and 238 had their builder's proof and the merged tree's tests, and no reviewer.

Found by the review of 228 and mended for the whole app: **a view that draws itself in the middle of a change of an observable reads the old value and is told
nothing more** (`PopoutController.update`). "Add task", clicked again after an add at the foot of a list, opened a card in one of ten that nobody saw.

## Proof on the merged tree

- **Core and the Mac's suite, whole**, side by side: 1,833 and 3,856 tests, 0 failures, in 3 min 59 s, build included (more than twenty minutes before).
- **The iPhone's suite, whole**, on a simulator: 3,603 tests, 0 failures, 12 skipped, in seven minutes.
- **Screen tests** on an iPhone 16 simulator, on the merged app: places, the corner on all twelve screens, sorting by hand, speech and paste, a card on the Lock
  Screen from its menu to its check, Siri's shapes, toasts.
- **The card nobody saw** (above): lost in 5 of 10 rounds of add, Escape, click; in none of 10 after the mend. `PopoutTests` holds the rule itself.
- **The change of tab**, a store of 4,950 tasks on a simulator, medians of three: Inbox stands 346 ms after the tap (317 before), Upcoming 395 (402). During the fade
  the old one worked a dozen times over; the new one not at all.

Not proven: George's own iPhone and Mac by hand (a real mouse's drag, the live microphone, the system's paste question, Face ID with a card on the Lock Screen,
background refresh as iOS runs it, Siri by voice); iOS and macOS 26 and Xcode 26.6, which only a push tells; the new `release.sh` and `tests.yml` for real (95 cases
against a pretend Xcode pass).

## Left open

- The iPad's board: with the keyboard up, the card at the foot of a long day opens partly under it (older than this round).
- A task that arrives from another device while the Mac's card is open at the foot pushes the card down (as before).
- Something keeps the Flipboard from ever being idle for XCTest while a menu is open. Extras is wider than the screen at the largest accessibility text.
- `SharedTaskDraft` still writes the title it opened with over another member's newer one when only something else was typed.

## Owed: what George's wrap-up left out (theirs to start on Wednesday evening, 2026-12-30, when their usage resets)

George, 2026-12-29: "stash a note that includes any critical reviews or builds we left out from the previous turn, and I will permit you to run those reviews/builds/tests
on Wednesday evening". Nothing here starts before they say so. In this order; a reviewer each for the first four, the rest is the supervisor's own.

1. **Descriptions, the editor (232), never reviewed.** What can lose words: Undo's whole states, the save on the way to the background, an edit from another device
   while one writes, a shared task's description, 100,000 letters, dictation and Japanese input. With 231's last mends (`b179d9fe`, `83bc6c1f`), which it never ran with by itself.
2. **Sorting by hand and dragging (230), never reviewed.** It writes `sortOrder`, which syncs: two devices sorting at once, a sort during an import, Undo, the numbers of 4,000 tasks.
3. **What the supervisor mended alone**: `PopoutController.update` (told twice), `SpeechListener.leave`, `LiveTaskCenter.tidy` and `replaced`, the tip's cover in `HITHover`, `PhoneStack.browseStep`.
4. **Places (233) and Siri's shapes (238), never reviewed**; the reviews of 228, 234 and 236 were ended before they were through.
5. **Screen tests not run on the merged app**: `DescriptionEditorUITests` (last, or on a simulator of its own; its correction test has never passed as rewritten), `EditorSafetyUITests`,
   `EditorSteadyUITests`, `Review220UITests`, `CardInsetsUITests`, `QuickAddChipRowUITests`, `DuoColumnUITests`, `FlipboardPhoneUITests`, `SwitchboardUITests`, `UpcomingWeekUITests`, `HITListUITests`.
   Three failures seen on the overloaded Mac and never cleared: `CalendarEventsUITests.testAddToCalendarFromATasksMenu`, and in `FlipboardPhoneUITests`
   `testASwitchGroupedOntoABoardKeepsItsOwnTiming` and `testDuplicateOpensTheCardWithTheSwitchsSettings`.
6. **An iPad and a folded Duo** with the merged app: pictures of Today, quick add, a description being written, the corner; the board's card under the iPad's keyboard.
7. **`scripts/connector-e2e.sh`** (Claude reads and writes descriptions as Markdown now), and an update from 1.0.2 over a store with old descriptions.
8. **GitHub's first run of the new `tests.yml`** on macOS 26 and Xcode 26.6: it comes with the push and costs nothing; read it first.
9. **"Use with Siri Requests"**, if they want it: the patch in the notes folder, a click on the App ID, a rehearsed archive.
