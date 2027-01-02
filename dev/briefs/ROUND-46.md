# Round 46: George's notes on 1.0.4 (2027-01-02, night; for 1.0.5)

## What George asked

1.0.4 is released and on both their devices ("scrolling on Mac feels great now"). In their words:

> * There's now a noticeable delay when I complete task: it only registers like a full second after I press the empty circle. It may be related to today's fireworks
>   animation (which I love), but is still certainly a problem. The "Add task" button is also reacting slowly... Actually, after a moment of having the app open on both
>   devices, it became smooth and responsive again, but I don't like that it was so sluggish just moments earlier. Diagnose and solve this issue please.
> * @private is a bit too bold now, but I like the lock symbol, I just also liked when it was grey as a tag on the tasks, the blue is pretty but too bright for a tag
>   that's supposed to mark something as private, I mostly meant I wanted it to be highlighted with a different quickadd color so the user knows the tag was understood
>   when going from "@privat" to "@private". It might be an even better idea to just put the small grey (or other color of your choice) lock symbol on the outside of
>   tasks that are @private so the user knows instantly when something is private without having to actually see the full tag.
> * I'm still not sure what to do about the Flipboard button, but I don't like it being in the bottom left either; it conflicts with toast popups and is just awkward in
>   general. I'm still not sure where to put it, but that was a bad change. Having Browse as the fourth home bar option is great, though; we just need to figure out a
>   clever spot to hide the Flipboard.
> * The task complete sound doesn't sound good or like a satisfying gun firing sound, it should be satisfying, it feels the same as the old one, and too loud. The add
>   task sound sounds underwater, a bit too quiet, and the clacks are in the wrong order; reversing them would sound more like loading a gun. Both of these sounds are
>   disappointing.

Shown four spots for the Flipboard, drawn on the app as it is: "do both Behind Today via force touch as well as Top Left above Today so we don't hide it from users who
don't know about the force touch option." About the sounds: "I'll do sound checks when I'm awake. You may indeed download sounds/push to GitHub as needed." About the
slow taps: their Mac's sync log, and "I think it was around two days ago when tasks were sluggish."

George sleeps while this round runs, and another development session on this Mac has priority: heavy work waits for it (`slot`).

## What their sync log says (counts and times only; the log itself stays private)

The time from a save on the Mac to the sync engine's next word:

| | after adding a task | after changing one |
|---|---|---|
| 1.0.2 | 131 ms (146 at most) | 122 ms |
| 1.0.3 | 202 ms (215) | 118 ms |
| 1.0.4 | 520 ms (1,147) | 88 ms, and up to 562 |

The supervisor first took this for time the main thread was held, and told George so. It is not: brief 248 measured it, and the main thread is idle for most of it. It is the engine's own time, off the main thread: after an
added task it read and compared the whole store, because the save's hint could not name the new row. Mended in the same brief (116 to 180 ms in the lab).

Their store: 5,076 tasks in 8 Groups with 5 labels, about 4,800 of them completed. The stores measured before had 30 Groups and 40 labels.

## How the round is cut

| Brief | What | Owns |
|---|---|---|
| 248 | A tap answers at once: completing and adding | `Support/Delight`, `TaskListView`'s completion, `Views/TaskTable`, quick add's save, what runs after a save |
| 249 | The Flipboard at the top left and behind Today; the quiet lock | `Views/Tabs`, `HiddenFromClaude` and whoever draws it |
| 250 | The two gun sounds, from real recordings | `dev/sounds`, `Resources/Sounds`, the sounds' names |

One reviewer for 248. The supervisor's own: the merge, the suites, GitHub's macOS 26, pictures, the page George listens to.
