# 249. The Flipboard at the top left and behind Today; the quiet lock (round 46)

## A. The Flipboard's two ways in

George does not want the round button at the bottom left ("it conflicts with toast popups and is just awkward in general"). Shown four drawings (`build.noindex/r46/flipboard-spots.png` in the main checkout, the first and the third phone from
the left and the Flipboard beside them), they chose: "do both Behind Today via force touch as well as Top Left above Today so we don't hide it from users who don't know about the force touch option."

1. **The round button at the bottom left goes**, and everything that made room for it: undo messages and toasts stand where they stood in 1.0.3, the folded Duo's place left of the "+" too.
2. **Top left**: a round glass button with the Flipboard's symbol in the free corner across from Filter and Settings, level with them, as large as their pill is tall, on Inbox, Today and Upcoming. It is part of the page's bar like
   Filter and Settings and stays there while the list scrolls. On the Flipboard's own page it stands at the same spot, lit, and leads back to the page one came from: there and back with the finger in one place. Browse has the person's
   name there and keeps its Flipboard row; a pushed screen has Back there.
3. **Behind Today**: hold Today in the home bar (from any page) and, with the haptic bump of a hold, its button turns over like a card: the Flipboard's symbol and name, lit, and the Flipboard opens. While the Flipboard is on show, however
   it was opened, the bar shows that side; a press on it turns back to Today; going to another tab turns it back unlit. A plain press on Today does what it always did, at once (no waiting to see whether it becomes a hold), and lifting
   the finger after a hold does not also press. Reduce Motion: a quiet change instead of the turn. VoiceOver: an action "Open Flipboard" on Today; a full keyboard as it is.
4. The start screen can still be the Flipboard; `hitlist://` addresses, Siri, widgets and Spotlight still arrive. The iPad's sidebar and the Mac do not change. Look at the folded and the open Duo.
5. The tip that pointed at the round button now says, once, where the Flipboard is: "The Flipboard is up here now. Holding Today opens it too." (or better). The guide, `docs/` and every text that says "bottom left" say what is true.
6. **The Flipboard's page itself does not change**: George has turned down every redesign of it.

## B. The lock

George: "@private is a bit too bold now, but I like the lock symbol, I just also liked when it was grey as a tag on the tasks, the blue is pretty but too bright for a tag that's supposed to mark something as private, I mostly meant I wanted it
to be highlighted with a different quickadd color so the user knows the tag was understood when going from '@privat' to '@private'. It might be an even better idea to just put the small grey (or other color of your choice) lock symbol on the
outside of tasks that are @private so the user knows instantly when something is private without having to actually see the full tag."

1. **In a list** the task's row carries a small gray lock (`HiddenFromClaude.symbol`, secondary gray, about the size of the row's small symbols) at the right end of its title's line, above the Group's dot, always in the same column so that the eye finds it while
   scrolling. The label is no longer written out in the row: a task whose only label it is has no second line for it. Other labels stay as they are. The title makes room for it and never runs under it; on the Mac the pencil and the calendar that come with
   the mouse do not lie on it. Hovering or VoiceOver says "Hidden from Claude". Everywhere a task's row is drawn: lists, Upcoming's list and board, search, Completed, Review Inbox, drag pictures, and on the Mac the row's picture and its height
   (`TaskRowPicture`, `TaskRowHeight`, `TaskRowFacts`: their tests compare to the pixel).
2. **In quick add and the editor's title** the finished "@private" gets a highlight of its own that differs clearly from an ordinary label's, so the step from "@privat" to "@private" is seen: a neutral, light gray with the lock in place of the "@", no blue. Try two or
   three tones on the real card beside date, Group, label and priority, and take the calmest one that is still noticed at once; keep a picture of them.
3. **Everywhere else** (the labels chip, the picker, filters, Review Inbox) the lock and the label in gray; the words "Hidden from Claude" only in the picker, small, and where a pointer or VoiceOver asks. The cyan goes from the app.
4. With Claude integration off, or another label chosen in Settings, the rules stay as they are (`HiddenFromClaude.hides`).

**Owns**: `Views/Tabs`, the pages' bars (`ScreenMenu` and who uses it), `PopoutHost`'s insets for toasts, `HiddenFromClaude` and every place that draws it, `TaskRow`'s labels. The completion in `TaskListView` and everything that happens after a tap is brief 248's.

**Proof**: pictures before and after on an iPhone 16 (each page, scrolled and not, with a toast, holding Today in three moments), an iPhone SE, the folded and open Duo, an iPad; rows with and without the lock on the iPhone and the Mac, long titles, large text; quick add at "@privat" and
"@private". Screen tests for the hold, the press after it, there and back at the top left, and the row's lock.
