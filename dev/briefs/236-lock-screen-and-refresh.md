# 236. A task on the Lock Screen, the refresh in the background, and "On this iPhone" in Settings (round 44)

George's words: `ROUND-44.md`: "Some iPhone settings/permissions that HITList could benefit from from having as options: Live Activities; Background App Refresh (seems important!) …" iOS shows each of those rows only for
an app that has something behind it. The reports `ios-permissions-code` (its briefs 1 and 2) and `ios-permissions-research` are the design; what is decided here wins.

1. **The background refresh** is declared and runs already; mend it: the next one is asked for first and not last (a run iOS cuts short ended the chain until the app was opened), reminders and the badge are planned
   again even when nothing came, and the last run's end is kept (shown only behind the seven taps).
2. **Settings → General → "On this iPhone"** (iPhone and iPad): Background refresh (On, Off, Off in Low Power Mode, Not allowed), Live Activities (On, Off), Microphone and Siri (brief 237 and 238 fill them: leave
   `DevicePermissions` open for one more line each), and "HITList in iPhone Settings…", which opens iOS's page. Off reads as what it means ("Widgets, reminders and sync wait until you open HITList"), never as a fault.
   Nothing for building or mending.
3. **"Show on Lock Screen"** in a task's menus (a row's and the editor's …), "Remove from Lock Screen" when it is there: a Live Activity of that one task with a check button that completes it (the widgets' own road,
   `WidgetCompletionIntent`), its time and its Group. In the Dynamic Island too, and in StandBy. It follows an edit, ends when the task is completed, deleted or rolls on, and turns red at its time without the app. Not for
   completed or shared tasks and switches; at most what iOS allows, said in plain words when it refuses.
4. **By itself, off until switched on** (Settings → Reminders, "Show on the Lock Screen first"): a task with a time and a "!" reminder of its own appears an hour before. Tasks without a reminder never do (George, round 40).
5. Pictures of every form, by hosted tests as the widgets have them: Lock Screen, island compact, minimal and expanded, StandBy; late, done, untimed, a long title, the largest text.

`NSSupportsLiveActivities` is on the branch in `project.yml`. No push, no server, no entitlement. A test host never starts an activity (`ModelContainerFactory.ownsDeviceState`). The extension never opens the store: everything it
shows is in the activity's own state, under 4 KB. `Button`, never `Toggle`. Never submit a background task in `App.init` (it hung the launch). Nothing here runs on the Mac. Others change `TaskRow` (230, 231) and
`TaskPopout` (232): one menu line each, beside Add to Calendar.
