# 189: Siri takes a task by the names the ring knows: "Task" and "Tars"

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then `HITList/Services/Intents/` whole (`HITListShortcuts.swift`, `AddTaskIntent.swift`,
`IntentStore.swift`), core's `SpokenTask.swift` and its tests, `HITList/Services/Inbox/` for how the Stream ring's
words become a task (read only), the `info` properties of the app target in `project.yml`, and
`dev/SUPERVISOR.md` section 7 for rounds 36 to 38 (the ring's wake words).

George, 2026-12-02:

> Siri should allow saying Task or Tars like the Stream ring in order to add tasks straight to HITList.

To his ring he says "Task, call the dentist tomorrow at four" (or "Tars, …"; the word is chosen in Settings → Stream
Ring) and a task appears a few seconds later. With Siri today he must say "Add a task in HITList", wait for "What's
the task?", and then say it. He wants the ring's words to work with Siri.

## What is true of Siri (check every line of this before building; it is from memory)

- An App Shortcut's phrase must contain the app's name (`\(.applicationName)`). Siri also knows an app by the names in
  the Info.plist's `INAlternativeAppNames` (each with an optional pronunciation hint), and App Shortcuts' phrases
  accept those names.
- A phrase may carry a parameter only of an entity or enum type whose values Siri has been given beforehand. Free
  words (a `String`) cannot be part of the phrase that starts a shortcut, so a task said in the same breath as the
  trigger is not something App Shortcuts could do as of iOS 18. Siri asks for the text next ("What's the task?").
- Siri itself is woken by its own words or the side button; no app registers a wake word.
- The older SiriKit "Lists and Notes" intents (`INAddTasksIntent`) let a person say a whole reminder in one breath
  with an app's name in it ("In Things, remind me to …"). They need the Siri entitlement, a usage sentence, a
  permission question, and an extension or an in-app handler.
- George's iPhone is on iOS 27.2.1 and this Mac has Xcode 27.2: **read what iOS 27 changed** before trusting any of
  the above. The SDK's own interface is on this Mac (`AppIntents.framework`'s `.swiftinterface` under
  `/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/…`; `Intents.framework`'s headers for
  what is deprecated), and Apple's documentation and release notes are public.

## Find out first (an hour at most), and write it down

In `round-39/189/FINDINGS.md` in the notes folder and at the top of your report, each with its source:

1. May a phrase be the app's name alone ("Tars")? If not, what is the shortest phrase that works?
2. `INAlternativeAppNames`: how many names, what Apple says a name may not be (a common word such as "Task"?), what
   the pronunciation hint does, whether it needs anything at App Review, and whether it works on the Mac.
3. Whether iOS 27 lets a trigger phrase carry free words, or hands an intent the whole sentence some other way.
4. What the one-breath road (`INAddTasksIntent`, or whatever replaced it) would need in iOS 27: the entitlement, the
   permission question, the target, the exact sentences Siri accepts with an alternative name, and what Siri hands
   over (does it keep "tomorrow at four" in the words, or take it out as a date of its own?).

## What to build

1. **Siri knows HITList as "Task" and as "Tars"**, through the road the documentation gives (the alternative names in
   the app's Info.plist by way of `project.yml`, with a pronunciation hint where one helps: Siri must hear "Tars" and
   not "tires", "stars" or "Mars"). The app's own name keeps working in every phrase exactly as now.
2. **The shortest phrase the system allows starts a task**: the name alone if that is allowed ("Hey Siri, Tars" →
   "What's the task?" → "Call the dentist tomorrow at four"), otherwise the shortest you can prove. Keep the four
   phrases there are. Add no phrase that a person would say meaning something else (a bare "Task" may belong to
   Reminders: find out what Siri does with it, and if it cannot be made dependable say so plainly rather than ship a
   phrase that works one time in three).
3. **What is said goes through the same reading as the ring's**: `SpokenTask` and the quick-add parser as now
   (`AddTaskIntent.perform`). If a person says the wake word again inside the task ("Tars, call the dentist"), it is
   not part of the title: a test.
4. **Siri's answer is short**: it already says "Added ‘Call the dentist’ for tomorrow 16:00". Read it for the ring's
   habit of mind: nobody is looking at the screen.
5. **The Mac**: App Shortcuts run on macOS too. Say whether the names work there and prove what you can.
6. **Do not add** an entitlement, an extension, a usage sentence or anything that makes iOS ask the person a
   permission question: 0.9.22 is the build George uses from this week and its signing must not change. The
   one-breath road of item 4 above is written up as a proposal with what it costs and the sentences it would give,
   for George to choose; it is not built.

## Proof

- XCUITest can speak to Siri as text: `XCUIDevice.shared.siriService.activate(voiceRecognitionText:)`. Write
  `SiriPhraseUITests`, **on demand only** (`TEST_RUNNER_HITLIST_SIRI=1`; skipped otherwise, since it leans on Apple's
  servers and on Siri being switched on), that says each phrase with each name, answers "What's the task?", and
  finds the task in the app with its date and time. Run it on your own simulator. Inside your own simulator you may
  switch Siri on in its Settings and answer Siri's own first-run question; nothing on the Mac itself. Siri in a
  simulator talks to Apple: that is allowed for this brief only, with made-up task words and no account signed in.
- If Siri cannot be reached from a simulator at all, say exactly what happened and what stays unproven. Either way
  the supervisor runs the class on George's iPhone at the end of the round: write it so it needs no demo data, makes
  one task with a title nobody would mistake for his own, and leaves nothing else behind.
- Failing tests first for whatever is logic (the wake word inside the task; anything you add to `SpokenTask`).

## What you may not change

- `TaskEntity.swift` and `TodayTasksIntent.swift` (brief 194 is in their order of tasks).
- `HITList/Services/Inbox/`, the relay, Settings → Stream Ring.
- Entitlements, targets, signing. In `project.yml` only the app target's `info` properties, for the names (then
  `xcodegen generate`).

## Ownership

`HITList/Services/Intents/HITListShortcuts.swift`, `AddTaskIntent.swift` and new files beside them; core's
`SpokenTask.swift` and `SpokenTaskTests` only if a word needs it; the `info` properties named above;
`HITListUITests/SiriPhraseUITests.swift`; the intents' unit tests. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Green: core, Mac and iPhone suites; the UI classes that touch quick add and the first run to their last test (a
  changed Info.plist is in every launch).
- Your report: FINDINGS first; **the exact words George says, for each way that works, as lines he can read once and
  try**; what Siri cannot do and why, in two sentences; the one-breath proposal with its costs; what was proven on
  the simulator and what waits for his voice; each choice of yours he might reverse; the table COMMON asks for.
