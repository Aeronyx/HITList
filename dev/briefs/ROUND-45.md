# Round 45: George's notes on 1.0.3, and what 1.0.3 still owed (2026-12-30, night; for 1.0.4)

## What George asked

1.0.3 is released and on both their devices. In their words:

> * Scrolling around lists on macOS is quite buggy; it stutters when moving upwards and downwards quickly, jumps around at times, causes lag, and makes it easy to
>   scroll too far past the bottom point where it quickly corrects itself after a second or two of being overextended. It needs extensive work.
> * I've encountered a sync error; my iPhone says "CKErrorDomain error 4" and cannot seem to reconnect. I'm glad the bolt notified me as such, but sync issues are
>   unacceptable.
> * The task edit menu for dates is quite awkward on both devices; on macOS (first screenshot) it partially blocks the task title, and on iOS (second screenshot) the
>   whole thing is a mess; many boxes are too close to the edge/don't have enough padding, the whole thing is a bit cramped, and simply changing the task to "Tomorrow"
>   requires the user to reach up and press a tiny button. Firstly, the calendar shouldn't even pop up initially when trying to edit the date of a task; it should
>   start with a quickset of options including Today, Tomorrow, Next Week, Weekend, and No Date, and then an option to pop out the calendar. Design this whole
>   implementation to be much sleeker and more user-friendly.
> * "Browse" simply has to be fourth home bar button on iOS; we can't hide things like Groups and Labels in a top right submenu. That being said, I also don't want
>   Flipboard to go far away, but we can't have more than four home bar buttons... Perhaps the Flipboard should live as a subpage within the Inbox or a popout section
>   on the left of the Inbox/viewable after a swipe; somewhere intelligent and unobtrusive to other features currently in the app. Perhaps provide three ideas for me
>   to pick from before it gets started with this one.
> * This also means we can make a fix for the top right menu where we don't need to put the magnifying glass there anymore as Browse will be its own home bar button
>   meaning we can go back to only having Filter and Settings in the top right and thus have parity between the two platforms.
> * Make the "Add task" noise a non-realistic gun-loading (like a satisfying cartoon gun "chk-chk" but subtle and modern) and then make the complete task noise a
>   gunshot/bullet whiz with the same level of quality. Given the app is HITList, it would be good to have our various sound effects match the brand. Keep the current
>   sound effects as an alternative settings option.
> * Stop using British spellings like "colour" and provide a color wheel for Group colors.
> * Add update release notifications in-app for both platforms (patch notes aren't important for users, just the fact that an update is out).
> * Sometimes my mouse cursor is an I-beam when it should be an arrow and won't revert.
> * The description editing/markup tools are great, but oddly placed far below the text box that they relate to.
> * Add a default (but toggleable) to have the number of tasks due that day show up as a red number badge on the app icon.
> * If they don't already, Flipboard tasks with "become task when overdue" checked should keep reassigning themselves to the next day at midnight when they're still
>   incomplete, as such they should never actually become "overdue tasks", just tasks that are always due "today" until you complete them/flip the switch.
> * Give the @private label a different highlight or some other distinguisher so the user knows it's understood when typed.
> * Finally, from the last release, it said: "Worth telling Claude: a test passed only on its second try."

George is asleep while this round runs. They allowed the simulators, window captures of our own test windows and Instruments beforehand.

## How the round is cut

| Brief | What | Owns |
|---|---|---|
| 240 | A dropped connection to iCloud heals itself | `Services/SyncEngine`, `Services/Sync`, `SyncState`, core `Sync/` |
| 241 | The Mac's lists scroll like a Mac app | the Mac side of `TaskListView`, `InboxView`, `ListChrome`, `Views/Places`, `TaskRow`'s cost |
| 242 | The date menu | `Views/Popouts/Pickers`, `PopoutPickers`, `Upcoming/TaskRescheduling` |
| 243 | Browse in the home bar, two controls at the top right, the Flipboard's new place | `Views/Tabs`, `Views/Flipboard`'s way in, `Views/Duo` |
| 244 | The description's tools at the description; the stuck I-beam; @private | `Popouts/NotesField`, `Popouts/HighlightText`, `HITHover` |
| 245 | Sounds, a color wheel, American spelling | `Support/Delight`, `Views/Delight`, `ProjectEditorView`, `HITColorDots`, every string a person reads |
| 246 | The badge, "an update is out", a switch that is never overdue | `Services/Notifications`, `Services/Update`, core `FlipboardSwitch` |
| 247 | The reviews 1.0.3 went out without | three reviewers who mend what they prove |

The supervisor's own: the tests GitHub fails, the screen tests 1.0.3 never ran, pictures on an iPad and a folded Duo, `connector-e2e.sh`, and an update from 1.0.3.

## What George said after the first draft (2026-12-30, before midnight)

- **The Flipboard page stays exactly as it is.** The three places offered (beside the Inbox, a strip on Today, a panel lifted from the bar) were all redesigns and turned down: "I just wanted it to be easily accessible
  from another place that isn't the home bar and is easy to click on the iPhone screen." Then, shown one round button at the bottom left, across from the "+": "Yes, bottom left is good for now."
- **The sync error** was seen on a network that carried nothing: every request of the iPhone's timed out for half an hour, the ring's relay and Claude's too. Their sync log showed a second thing, which is ours: a push
  that launches the app gave up after a second (14 times in three days; four times the phone then stayed behind, once for over two and a half hours). Both are in brief 240 now.
- **GitHub**: "Yes, push to test": the round's finished branch may be pushed so that macOS 26 is asked before the release. `master` and the release are theirs.

## Decided by the supervisor (George's to reverse)

Each brief lists its own.
