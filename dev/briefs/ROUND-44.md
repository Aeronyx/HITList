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
