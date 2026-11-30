# 177: a Development build's settings are its own, whatever runs first (the supervisor's own)

Read `dev/briefs/COMMON.md` (the Round 37 block), then `round-37/review/client.md` in the notes folder, finding 1.

## What is wrong

Every reader of the store's suffix asks the environment when it needs it (`ModelContainerFactory.storeName`, the sync
log, the widgets' snapshot, the share sheet's outbox), so each sees what `SyncStoreGuard.isolateDevelopmentStore()`
set at launch. One reader is asked once and kept: `AppGroup.defaults`, a `static let`. And the first thing to touch
it runs one line before the isolation: `SyncRecovery.waitForPreviousInstance()` takes `AppGroup.defaults` as a default
argument (on the iPhone too, where its body does nothing).

So a Development build launched with no `HITLIST_STORE_SUFFIX` (a plain Run from Xcode, on the Mac or on a phone) opens
`HITList-Development.store` and the **real app's settings**. It has done so since round 11 gave side stores a suite of
their own. Round 36 made that expensive: three seconds into such a launch the Stream ring's inbox finds no key under
the Development store's name and writes "not connected" into the suite it was handed, the real one. George's real app
then takes no capture, says "Connected" until its next launch, and after it no longer lists Settings → Stream Ring.
Nobody has met it (sessions and agents always name a store); George would, the first time he pressed Run.

The same sharing explains older surprises (round 34's "Debug builds share the real app's Documents and reminders",
round 35's test that read his store's preference): whatever a preference decides, an unsuffixed Development build
decided it from the real app's.

## What to do

1. **The suite follows the store, whoever asks first.** `AppGroup.settingsSuffix` answers from the launcher's
   suffix, else the tests' own, else the suffix the store guard would give this build
   (`SyncStoreGuard.isolationSuffix`), taken as a value and never by reading what `setenv` has or has not done yet.
   One rule, in one function, with the build passed in so every channel is a test: Debug and Xcode-signed builds get
   "Development"; TestFlight, the App Store and a build whose signature can't be read keep the app group's own suite,
   exactly as now. **A distribution build's suite must not change by a letter**: it holds the preference that says
   which sync a store is on.
2. **The launch says so in its order.** At the top of `HITListApp.init`: the baked side store (Debug), the Development
   isolation, then everything else. `SyncRecovery.waitForPreviousInstance()` after it.
3. **Proof that cannot hurt.** Never launch a build without a suffix on this Mac to see (a wrong fix would do the
   very damage). On a simulator of my own, which holds no real app: 0.9.19's tree launched with no suffix writes the
   app group's own preferences file; the mended tree writes only `…Development`'s. Both files' names from
   `simctl get_app_container <sim> com.trammells.hitlist groups`.
4. **A reviewer told to break it**, with one question above the rest: is there any build a friend could have, on
   any platform, whose settings suite or store name differs after this change?

## Ownership

`HITList/Support/AppGroup.swift`, `HITList/HITListApp.swift` (the order at the top of `init`),
`HITList/Services/Sync/SyncStoreGuard.swift`, `HITList/Services/Sync/SyncRecovery.swift`,
`HITListTests/AppGroupTests.swift`.

## Done

- A Development build with no suffix reads and writes `<app group>.Development`, on both platforms, and nothing it
  does at launch is written into the app group's own suite.
- TestFlight and App Store builds: the same suite and the same store as 0.9.19, pinned by tests for every channel.
- The three suites green; the simulator proof in the notes folder (`round-37/177/`).
