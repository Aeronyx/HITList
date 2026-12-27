# Round 41: 1.0 (2026-12-26, night)

## What George asked

2026-12-26, about 23:35, to a new Opus 5.6 chat, on 0.9.23, before going to bed:

> It's been a while since I've worked on this app, but as we near the end of the year I am almost ready to use HITList
> over Todoist as my primary notetaking app. … help me proceed with finalizing and releasing HITList 1.0 sometime
> tomorrow. I'm headed to bed, so ask for any permissions now if you need them to continue working tonight.
>
> * I like that the "Undo" toast was able to be swiped away, could you please add that back? A tap/click should trigger
>   the undo, but a swipe outwards should just send it away. Also, adding a task should pop up a small toast like the
>   one in the screenshot in case the user wants to edit it shortly after adding it. [Todoist's: "Task added to Inbox",
>   Open, ×]
> * Make sure that editing a task doesn't retrigger Quick Add dates that were already in the task text as it does in
>   Todoist, which I hate. Our app actually already seems to handle this properly, but that being said, editing a task
>   was a bit frustrating; the keyboard kept bobbing up and down based on the current focus, and selecting the text of
>   the task to edit kept selecting a word instead of initially placing my cursor somewhere that I wanted to edit.
> * There was talk of a fast typing fix amongst others; please implement it if needed.
> * Please ensure HITList works with Duet seamlessly and that @private or @claude tasks still work properly with Duet.
>
> There also were some lingering GitHub Actions errors from the last build; please resolve them as needed.
> Stop managing your builders based on my Mac's battery level or weekly usage. If my mac is truly about to die (sub 5%),
> you can pause or reach a stopping point, but otherwise just let me handle it, and if usage is a concern I will tell
> you to monitor it for that session only.
>
> When we're ready with this final build tomorrow after a few more turns and checks, I will officially migrate my tasks
> over for the final time and begin using HITList as my primary todolist app. Work freely.

## The briefs

| Brief | What | Who |
|---|---|---|
| 216 | Claude Duet reaches HITList through a Shortcut that keeps the @private / @claude rule | builder, reviewer |
| 217 | The sync engine is told which rows a save inserted, instead of "everything" | builder, two reviewers |
| 218 | His last import from Todoist, rehearsed: what a second import does to the first one's tasks | builder, reviewer |
| 219 | Toasts: every one can be swiped away, on the Mac with two fingers too; "Added to Inbox · Open" | supervisor, reviewer |
| 220 | The editor: the keyboard and the sheet keep still, a tap puts the caret where it lands, no key is lost, ⌘Q keeps typing | supervisor, reviewer |

## Found before the briefs (measured on 0.9.23 in an iPhone 16 simulator, iOS 27.2)

- **CI**: the 0.9.23 and hand-over runs fail on one expression, `ShowCompletedWindow.completedPredicate`'s Inbox query,
  which GitHub's Xcode 26.6 (Swift 6.3) gives up type-checking. Split in two (`ddb2af61`). The 0.9.21 run was no runner,
  not our code. Everything since 0.9.20 is still uncompiled there past that line until a push.
- **The toast**: a swipe left, right or down puts it away on the iPhone; up does not. On the Mac only a click-drag does:
  a two-finger swipe is a scroll and never reaches it. Add to Calendar's toast and Review Inbox's cannot be swiped.
- **The title takes the keyboard back**: with the title focused, a tap on Description gives it the caret for about
  0.1 s and the title takes it again. `textViewDidEndEditing` reports the caret first, which updates the owner while it
  still says "title focused"; the field reads that as an ask and calls `becomeFirstResponder`.
- **The sheet falls and climbs**: with the keyboard up the editor's title is at y 133; a chip's card drops the keyboard
  and the sheet with it to y 354, and the pick brings both back.
- **A tap puts the caret at the nearest word's edge** (UIKit's own rule), a second tap there opens Select / Select All.
- **Duet** (Claude Duet for Mac, Anthropic's): takes connectors only from the Claude account, not the local server
  HITList has for Claude Desktop and Claude Code. On a Mac it can run Shortcuts the person chose.

## What Duet's own app says (read from its English text and its script on this Mac, 2026-12-27; December's version)

- It lists and runs shortcuts through macOS's Shortcuts Events with a script of its own that the person installs (its
  Settings → This Mac → Shortcuts → Install), which needs "Use this Mac from your other devices" on and a chat limited
  to trusted devices. It asks before each run.
- It knows a shortcut's id, name, number of actions and whether it accepts input. **Any change to one of those after it
  was chosen and it must be chosen again** ("The shortcut has changed since the person chose it").
- It sends text only to a shortcut that accepts input, refuses an input that is long or looks like a key, waits 45 s, and
  takes text, numbers and true/false back. "Its text is hidden, as it may hold a code, a secret or a link, or is too long
  to check." So HITList's answers are short, plain and masked.
- `claude_desktop_config.json` is named in it only in a list of files that hold secrets, never as a place to find
  servers: HITList's local connector is not for Duet.

## Decided by the supervisor, his to reverse

- **The keyboard does not come back after a pick in the editor** (it does in quick add, whose title is still being typed).
- **The editor stands at full height from the first keystroke** until it is closed.
- **A tap puts the caret under the finger in every text of the iPhone app**, not only a task's title.
- **"Added to Inbox · Open" has no ×**: it is the app's own pill, the whole of it the button, sent away by a swipe or by
  five seconds. On the Mac it replaces the card's own "Added ‘…’" note, so one thing is said once.
- **The new task's toast goes as the next task is begun** (the Mac and iPad, whose card stays open): the first letter, or a
  chip's card. It lay over that card's Add at the foot of a long list, and its Open had to ask about the typing. Until then
  it stands above the card.
- **A swipe up sends a toast away too.** On the Mac a two-finger swipe that sets out up or down still scrolls the list.
- **Review Inbox's Undo is the whole pill now**, as every other toast's.
- **One tap on a word underlined in red puts the cursor in it; two taps offer its spelling.** iOS selects the whole word
  at the first tap to make its offer, which is what he complained of. The reviewer of 220 wanted iOS's way back.
- **"#Inbox" typed is the Inbox**, unless the person has a Group by that name.
- **Brief 217 is not in 1.0.** Its builder found that a task added by hand already costs almost nothing (the comparison
  runs once, on an idle moment) and that only an import costs, about 50 s once. It touches how the engine hears of every
  save, which wants two reviewers (the rule for the store). It waits, finished, on the branch
  `after-1.0/217-sync-told-inserts`.

## Reviews

One reviewer per brief, told to break it, resumed with the difference until it said "ship". What they found that a
person would have met:

- **219**: a toast replaced in the middle of a swipe took the swipe with it; Review Inbox's Undo could take back another
  delete than the one its toast named; "Open" lost typing in another card. At the second reading: the toast over the inline
  card's Add and ×; a scroll whose first report slipped a point sideways counted as a swipe (over Review Inbox's toast it made
  the delete for good); the question Open put to a card could not always be seen or answered (no question any more).
- **220**: the sub-task field slid under the keyboard from the third sub-task on; a caret dragged by the finger, the loupe
  and a double tap right after typing were undone by the new caret rule; a stored date woke after a slip or an Undo; the
  first letters of the next task or sub-task joined the one before. At the second reading: Undo in Review Inbox dated a
  task; a finger that only stopped a gliding text moved the caret; the editor jumped to its foot when the sheet was pulled a
  little; a sub-task's name from another device was put back by a field nobody had typed in; "#Work." made a second Group.
