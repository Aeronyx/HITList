# Round 37 (2026-11-30): what a review of round 36 found, and a Switchboard that folds

Supervisor: Fable (5.1 for the review, 5.2 from the round's start; George's usage had reset and he moved the session
back from Opus). Five read-only Opus 5.5 reviewers, then five Opus 5.5 agents with briefs 178 to 182 beside the
supervisor's own 177. Version 0.9.20. 0.9.18 and 0.9.19 (builds 33 and 34) were both released on 2026-11-23.

## What George asked

2026-11-30: "Welcome back, Fable. My usage limit is fully restored, and I want you to catch up on and review the work
that Opus did on the codebase last week, including Stream Ring integration and other fixes and tweaks. … Please
refresh your knowledge of where the app currently stands, review recent additions or changes, and get back to me with
your suggested next steps. (Sidenote: the only Switchboard you can minimize is the Ungrouped one, which is
annoying.)" Then, of the proposal below: "Start round 37".

## The review

`git diff v0.9.17..HEAD`: 76 commits of one day, 84 files, 12,371 lines added (round 36 and the wake words of
0.9.19). Five reviewers at effort high, one lens each, told what the others covered, asked for the failing input and
CERTAIN / LIKELY / UNSURE, and that a wrong finding costs as much as a missed one. The supervisor read each finding
in the code before counting it. The reports, each with what was verified, are in the notes folder under
`round-37/review/`.

| Lens | What held | What it found |
|---|---|---|
| The relay (`relay/stream-inbox`) | every route's authentication, the webhook's signature, OAuth, Apple's push handling, secrets out of command lines and out of the repository | a poll's id is made from Stream's raw words and time, so a change in the shape of Stream's answer brings a week of captures back as tasks; the words' hash is dropped after an hour, so an outage of Stream's MCP doubles what the webhook brought; an unclaimed capture gets one iPhone wake-up and no other; a capture deleted in Stream still becomes a task; a redeploy loses the minute before it; Stream's reply is stored though never read |
| The ring in the app | claim, parse, save, ack; the wake-up answered once; a failed save and a kill between save and ack | **a Development build launched with no store suffix shares the real app's settings** (the suite is named one line before the suffix is set) and its inbox then disconnects the real app from the relay; a restored device keeps the old one's id; a wake word's switch sends the whole list from a cache; a 60-second timer asks the relay for as long as a device is connected |
| Reminders in quick add, with a corpus of 512 titles at four times of day | 244 readings changed, 10 worse; the Mac's keys; the decided rules | the list narrows by the letters before the caret while a pick replaces the whole phrase; "tonight at 1" to "at 4" is the afternoon; "!at 5pm" lost the task's time; a colon inside a sentence is stripped; "Remind me tomorrow to …" keeps "Remind me to" (old) |
| What fires, and when | tasks from 0.9.17 keep their meaning; no question from the background; identifiers on both platforms | the one-banner rule records no ledger key for the moment it drops, so it rings at the next plan after the due time; a flipped switch can keep a reminder for a day it is not due |
| What the build says against what it does | the public tree holds nothing that identifies a person | 0.9.18's notes went out older than its code (a 30-minute hold that is an hour; "night" keeps the morning, which it no longer does; an iPhone woken "on each capture"); the handbook's sections 5 and 8, the roadmap and both READMEs stop before 0.9.19 |

Also found on the way: George had not pushed the "Release 0.9.19 (34)" commit or the tags `build-33`, `build-34`,
`v0.9.18`, `v0.9.19` (the app's permission check refuses a push from this session; the command is his); the worktree
of round 28's session 140 still holds history from before the rewrite of 2026-11-18, which must never be pushed.

## What was briefed

| Brief | Who | Effort | What |
|---|---|---|---|
| 177 settings-suite-order | the supervisor | | a Development build's settings follow its store, whoever asks first |
| 178 relay-hardening | agent | xhigh: it changes a thing live for a person, and its mistakes are duplicates or lost captures | the relay's seven findings, the upgrade from 0.9.19's database rehearsed, and the way back |
| 179 ring-client | agent | high | a device id of its own, wake words that do not undo each other, no timer at rest |
| 180 reminder-words | agent | high | the parser's five readings, proven by the corpus |
| 181 reminders-that-fire | agent | high | one banner once; no reminder for a switch that is not due |
| 182 switchboard-fold | agent | high | every Switchboard folds to its name and lights |

Decisions the supervisor took in the briefs, George's to reverse: "!at 5pm" with no other time sets the task's time,
as "remind me at 5pm" does and as 0.9.17 did; the minute's look at the relay stays only while a device's wake-ups are
not known to work; a wake word's switch asks the relay first (no new route); a board's fold is the device's, kept
like Ungrouped's, its name still opens its card and the chevron folds it.

(What was built, the reviews of it, the proof and what is left open are written at the round's end.)
