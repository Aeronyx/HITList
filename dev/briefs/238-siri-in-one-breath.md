# 238. A task said to Siri in one breath (round 44)

George's words: `ROUND-44.md`: "Use with Siri Requests" as an option HITList should have. The reports `ios-permissions-research` (section 6 and its Siri options) and `ios-permissions-code` (its brief 4) are the design. Today Siri needs two turns ("Add to
HITList." "What's the task?"), since App Shortcuts carry no free words.

1. **The Reminders schemas of iOS 27 and macOS 27** (`@AppIntent(schema: .reminders.createReminder)` and `.updateReminder`, with their entities), as new types with `isAssistantOnly`, whole file behind `#if compiler(>=6.4)` and `@available`:
   "Remind me to buy dog food in HITList", "Add milk to my Home list in HITList". They end in the one road by which spoken words become a task (`IntentActions.addSpokenTask`, or `TaskActions.create` when Siri gives the date itself). A repeat HITList
   cannot hold is refused in words, never dropped. No deleting. `TaskEntity` and today's intents and phrases stay as they are: saved shortcuts and Claude Duet use them.
2. **"Use with Siri Requests"** is SiriKit's row: `INAddTasksIntent` handled inside the app (`SyncAppDelegate.application(_:handlerFor:)`), `INIntentsSupported`, `NSSiriUsageDescription`, the Siri entitlement (iPhone and iPad only), and the question asked only
   from Settings (a line in brief 236's `DevicePermissions`; if it is not there yet, leave the line in your report). Apple has retired that road in iOS 27, and it may stand in the way of the first: **build it on a branch commit of its own, last**, so that it
   can be left out, and say what speaks for and against.
3. The words rule: HITList first, "Tars" unannounced, never "Task". No unlock is asked for.

Try both in a simulator from an empty build folder (an incremental build leaves the phrases out): `SiriPhraseUITests` before and after, the App Shortcuts must still answer. Say exactly what a simulator can and cannot show about the schemas. Do not touch the
developer portal and do not archive for the App Store: if signing for a simulator is not enough to try something, write down what George would have to do.
