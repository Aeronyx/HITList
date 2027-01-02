# HITList supervisor handbook

For the Claude Code session that runs HITList rounds in this folder: reads George's feedback, writes
briefs, starts Opus 5.5 sessions in worktrees, merges and tests their branches, checks the result in the
iPhone simulator, writes the release notes and hands George the release command. Fable 5.1 did this for
rounds 1–8 (2026-10-26 to 2026-11-04), an Opus 5.5 session for rounds 9–12 and 15, Fable for 13–14; from round 16
(2026-11-10) a Fable 5.2 chat does it (round 36, 2026-11-23, was an Opus 5.5 session while George's Fable week was
spent); from 2026-12-26 an Opus 5.6 chat takes over, and `dev/HANDOFF.md` is its one-page way in (keep it in step
with section 8). Read this file first, then `dev/briefs/COMMON.md` (the facts every delegated session reads), then the newest
round's record, `dev/briefs/ROUND-41.md` (and `ROUND-40.md` before it), and for anything about sync `dev/SYNC-ENGINE.md`.
The memory folder under `~/.claude/projects/<the repo path, each / as ->/memory/` is loaded into every
session in this folder and holds the same rules in shorter form; keep both in step when something changes.

## 1. The app and the person

HITList ("Human-in-the-List") is George's personal Todoist-style task app: SwiftUI, SwiftData with
CloudKit (`iCloud.com.trammells.hitlist`, private database), iOS 26+ and macOS 26+ (since 0.9.22), dark slate theme only
(George never uses light mode), Inter typeface through `HITType` roles. `HITListCore` is a pure Swift
package (filter language, quick-add parser, dates, recurrence, ordering, snapshot JSON); `HITListTests` is
the app test bundle (in-memory container, hosted in the app, runs on the iPhone 17 simulator and the Mac).
George uses the app every day on an iPhone 16 and a Mac, both on TestFlight; a few friends use it too,
as internal TestFlight testers since 2026-11-10 (§6). `dev/ROADMAP.md` is the plan and the log of every round; `dev/DESIGN.md`
is the original design; `CHANGELOG.md` has a section per version; `HITList/Support/DesignSystem/README.md`
is the component guide (custom button, toggle, chip and field styles are mandatory; George calls default
SwiftUI controls "AI slop").

How George works with you:
- They read instructions only in chat. Every command, click path and checklist goes in your message,
  in full, with fenced `bash` blocks; files are records, not where George reads what to do.
- They give detailed UI feedback after each TestFlight build, with screenshots, and scrutinise spacing to
  the pixel (checkbox centred on the title line, icon 4 pt from its text, shared left edges). Expect
  "the kerning is slightly too much, by like a pixel" and treat it as a real item.
- Always state the effort level you chose for each session (High, xhigh, Max) and why.
- They run releases themselves. You prepare everything and hand over the command. Version numbers must be
  right first time (see §6).
- Ask before anything hard to reverse. Decisions they have already made are listed in §7; do not re-ask.
- **Battery and usage are George's to manage** (2026-12-26: "Stop managing your builders based on my Mac's battery
  level or weekly usage … If my mac is truly about to die (sub 5%), you can pause … if usage is a concern I will tell
  you to monitor it for that session only"). This replaces every older line here and in COMMON.md that stops work
  below 25% or counts his week. Still prefer one careful pass over repeated attempts, and read a report once, whole.

## 2. Environment (each of these cost hours to learn)

- Every `xcodebuild`, `swift`, `xcrun` and `xcodegen` command needs
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (xcode-select points at the command-line
  tools). Xcode 27.2 (SDK 27.2), macOS 26.7.1 on George's Mac. Every Mac look so far was checked on 26.7.1 only.
- The Xcode project is generated from `project.yml` with XcodeGen: edit `project.yml`, run
  `DEVELOPER_DIR=… xcodegen generate`; never hand-edit the xcodeproj. The `sources` lists are whitelists:
  a new file outside them does not compile. Run `xcodegen generate` after every merge that adds files.
- **A test never waits by the clock alone** (round 41: it failed the release of 1.0.0 in George's hands). One that hosts a window on
  the Mac waits with `EventLoop.wait` and hands events over with `EventLoop.turn` (`HITListTests/EventLoop.swift`): they count the
  app's own time. One about a timer gives whatever must outlast it a life longer than the test. To find the others, run them
  slowed: `xcodebuild build-for-testing`, then `test-without-building`, and as soon as its app is up `taskpolicy -b -p <pid of that
  HITList>` (macOS's background speed, three to five times slower, no load for the rest of the Mac); core whole with `taskpolicy
  -b swift test --skip-build --package-path HITListCore`. Several such runs go side by side when each has
  `TEST_RUNNER_HITLIST_STORE_SUFFIX=<a name>`; five tests want the plain name and fail then (`AppGroupTests` three, `SeedingTests`
  one, `SyncRecoveryTests` one): run those classes without it.
- **No Mac test sees the mouse of whoever runs it** (`HITListTests/MadeUpMouse.swift`, since 1.0.1): SwiftUI reports a mouse at rest over what appears
  under it, and George's lay in the corner where the tests open their windows. A test that needs a mouse begins
  with `try MadeUpMouse.needed()` and uses `MadeUpMouse.move(over:to:)`. Needed, because while somebody uses this Mac SwiftUI answers no made-up mouse in any app: such a test waits for its end, is
  skipped, or is excused if it lost the mouse halfway. George's text replacements, quotes and dashes are kept out in the same file (round 46).
- **The ten processes of the Mac's tests have the app's settings in common.** What a test writes into `UserDefaults.standard` is in all of them at once: it writes there with `UserDefaults.pretend(_:for:)`, which
  is for its own process alone. And a test "passed on a second try" has said something: read it (`build.noindex/logs/second-tries.log`) before calling a run green.
- **A failed app test gets a second try, alone** (`scripts/test.sh`, since 1.0.1): up to three, never after a crash or a failed build. The summary and
  `build.noindex/logs/second-tries.log` name them. Look at each one: 1.0.1's was the app's own fault.
- **A race that only GitHub shows** (round 45): start the test here with `-test-iterations 300 -run-tests-until-failure` and slow its host down, `taskpolicy -b -p <pid>`. What
  never failed here in a thousand runs did so within twenty.
- **macOS 26 answers a question in a minute** (round 43): this Mac has none, so push a branch `probe/<name>` that carries a workflow of its own
  (`on: push: branches: ['probe/**']`, `runs-on: macos-26`) and runs one program or a few test classes. Begin its script with `set +e`: GitHub's shell
  ends at the first error, before what you wanted printed. Delete the branch when it has answered.
- **Two simulators at a time.** Four, two of them new, took this Mac's load to 700, and tests failed because the app could not start. One that boots
  for the first time is busy for minutes by itself.
- **Tests, in tiers** (since round 44; `scripts/test.sh -h` has every form). Core and the Mac's suite run in processes side by side and prove by
  name that every test ran exactly once, so no split of your own is needed (round 42's left out 290 tests).
  - *While working*: `scripts/test.sh changed [branch]`, the classes a change touches (under a minute for most), or
    `scripts/mac-tests.sh SomeTests OtherTests/testThis`. Agents run these, not the suites. `changed` names the code it can't judge, because no
    test names it or too many do (`Theme`, `HITListMCP/main.swift`): the suites before the merge are for that.
  - *Before a merge*: `scripts/test.sh core macos`, two to three minutes on a busy Mac with the build (it was over twenty). With iPhone code in it, `ios`
    too (about ten) and the screen classes the brief names.
  - *Before a release*, once, on the merged tree: `scripts/test.sh --whole core macos`, then `ios`; the screen suite only when shared iPhone
    screens changed. George's preflight runs core and the Mac again by itself.
  - *Each night* on GitHub, when master moved: full depth, then the iPhone's suite. **Read a red night like a red push.**
- **Depth** (`TestDepth`): every rule is tested every time, what runs by chance or at scale to an everyday depth; `--whole` does all of it.
  `changed` and `release.sh` take the full depth by themselves when sync, Claude's tools, the import or `Services/Dates` changed. A new test of 600 rounds or 5,000 rows
  says `TestDepth.of(everyday, whole:)`; one that only draws or measures says `TestDepth.onlyWhole`.
- **`--unsigned` is GitHub's alone** (`scripts/mac-tests.sh` refuses it here): that app is outside the sandbox, and macOS asks on the screen whether it
  may read the Desktop folder, where this checkout lies. It asked George twice on 2026-12-28, the second time for the signed tests, whose
  standing answer the first had replaced.
- **A test host on a side store is not quite the app on the main one**: it shows the troubleshooting rows. A test that must have the main store's name
  skips with the words "this host runs on a side store", and the script gives its class that name.
- **A test that hangs is named**: after three minutes at the same one the run says which and where its log is, and Ctrl-C lists every test that was
  underway, the most silent first. Mostly macOS is asking something on the screen.
- **A second test target is refused** by both scripts until they run it: they know `HITListTests` and `HITListCoreTests` only.
- **The scripts have tests of their own**: `scripts/test.sh scripts` after any change to `test.sh`, `release.sh` or what they call (half a
  minute, a pretend Xcode; it stops a release in every way there is and looks that nothing was uploaded).
- Counts in round 44: core 1,734, Mac 3,592, and 330 screen tests, many of them on demand or for the Duo simulator only
  (`scripts/test.sh ui`; run it on the merged tree, not only per branch; pictures that assert nothing want `TEST_RUNNER_HITLIST_SHOTS_DIR=<folder>`; a long
  press that opens a menu on the Flipboard says `IdleWaits.offWhileAMenuIsOpen()` first, or XCTest waits a minute at each step; the Duo's own, `DuoColumnUITests`, `CompanionIslandUITests`, `DuoCardsUITests` and `ScreenInsetsUITests`' Browse check, run on an `iPhone Duo` simulator; `CardInsetsUITests` measures every card over a list on whatever it runs on). CI
  (`.github/workflows`) runs core + Mac on `macos-26`; its red runs are usually "no runner available"
  (GitHub's macOS capacity), which `gh run rerun <id>` fixes. The runner has Xcode 26.6 (Swift 6.3, the macOS 26
  SDK) against 27.2 here: after every merge look at the run, because only it shows a type-check timeout or a
  27-only symbol (read the job's log with `gh api repos/Aeronyx/HITList/actions/jobs/<job id>/logs`).
- **George's phone is an iPhone 16** (393 × 852 pt); the suites run on an iPhone 17 simulator (402 × 874). Do the
  screenshot pass on an iPhone 16 simulator (`xcrun simctl create HITList-sup16 "iPhone 16"`): a screen that "fits an
  iPhone 17" has 22 pt less room on his.
- **The iPhone Duo** (a friend's phone): `xcrun simctl create <name> "iPhone Duo"` boots folded, on the outer display
  (about 466 × 678 pt, the system's bar column down its trailing edge); `simctl io <udid> screenshot
  --display=primary` (it has two displays, so `--display` is required). The inner display (669 × 951 pt) needs Device
  Hub's fold (`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`; Xcode 27 has no Simulator app), which
  lists simulators through CoreDevice: in round 21 its per-user service was stuck on an old list and the inner display
  was never reached (`killall -u "$USER" CoreDeviceService` is George's to run; the procedure is
  `108-duo-inner/unfold.sh` in the notes folder). Until then `-duoStandIn YES -duoStandInSize inner` on an iPad mini
  draws the app at the inner display's size. Brief 93's walk (`QASweepUITests`, `TEST_RUNNER_HITLIST_QA=1`) photographs
  every screen of whatever it runs on.
- Simulator: iPhone 17, its UDID from `xcrun simctl list devices`. Build with
  `xcodebuild build -project HITList.xcodeproj -scheme HITList -configuration Debug -destination
  'platform=iOS Simulator,id=<its UDID>' -derivedDataPath build.noindex/sim
  -allowProvisioningUpdates -quiet` (about two minutes; run it in the background), then launch
  `<repo>/build.noindex/sim/Build/Products/Debug-iphonesimulator/HITList.app`
  (bundle id `com.trammells.hitlist`) with the iOS Simulator tool. Its screenshots lag one or two calls
  behind the screen: take two, trust the second. Typing lands before SwiftUI moves focus, so tap the field
  you mean, take a screenshot (as a delay), then type. The simulator's Debug store is throwaway test data.
- The Mac: since 2026-11-05 a session captures and clicks its own Debug Mac app with `scripts/window-shot.sh` and
  `scripts/window-drive.sh` (single windows only, never `/Applications/HITList.app`). Launch it with
  `HITLIST_STORE_SUFFIX=<name>` and `-disableCloudKit YES -ApplePersistenceIgnoreState YES`. Real-device feel
  (haptics, font smoothing on George's display) still needs George's eyes: list it.
- Logs: `/usr/bin/log show --info --last 5m --predicate 'subsystem == "com.trammells.hitlist"'` (plain
  `log` is a zsh builtin). Categories: sync, storage, dedupe, delight.
- Builds live in `build.noindex/`; Xcode's DerivedData in `~/Library/Developer/Xcode/DerivedData.noindex`.
- George's real Mac app runs from `/Applications/HITList.app`; `pgrep -x HITList` shows it. Never quit
  it, never open its store (`~/Library/Group Containers/UC8N98H3RT.com.trammells.hitlist/HITList.store`).
  Debug builds use their own `HITList-Development.store` (CloudKit Development environment); TestFlight
  builds use Production.
- GitHub: private repo `github.com/Aeronyx/HITList`, default branch `master`, `gh` logged in as Aeronyx.
  Commits end with `Co-Authored-By: <model name> <noreply@anthropic.com>`.

- **This Mac runs macOS 27.2.1 since 2026-12-03** (26 before; his friends are on 26 or 27, mostly 27; Xcode 27.2 as
  before). On 27 a window that is off every screen is never displayed: a hosted test's hidden window gets no
  tracking-area update and its toolbar's last placement is not final, so the test asks for what it reads
  (`MacScreenPillTests`, `HighlightFieldTests`). The toolbar places an item after the item's own layout: anything
  that measures its place in the window measures again when a view above it moves (`EdgeReader`). The first
  `scripts/window-shot.sh` after the upgrade raised macOS's question "Claude is requesting to bypass the system
  private window picker" on his screen: his to answer, and until he says he allowed it, read the Mac app by hosted
  tests and by Accessibility (the notes folder's `tools/ax.swift`: the toolbar's frames, a sidebar row selected, a
  button pressed, on an app under `build.noindex` only), not by captures.

## 3. Rules that must never break

- Production CloudKit schema is additive only, forever: never rename, delete or retype a field; new
  attributes optional or defaulted; new relationships optional; no `@Attribute(.unique)`. Every model
  change bumps `HITListSchemaV<n>` with a lightweight stage (rules in `HITList/Models/SchemaVersions.swift`'s
  header; V3 added `TaskItem.parent`/`subtasks` for 0.4.1), pins hashes in `SchemaTests`, reaches CloudKit
  Development through a Debug run (`-seedSampleData`), and must be deployed to Production in the CloudKit
  dashboard before the release that needs it (§6).
- Every optional model field goes into `-seedSampleData` the day it is added
  (`CloudKitSchemaTests.testSampleDataCarriesEveryOptionalField` fails otherwise), and the schema push run
  (`HITLIST_STORE_SUFFIX=schema`, sync on) happens before the release that needs it. Development learns a field only
  from a record that carries it, sessions run with sync off, and `release.sh`'s Development/Production diff cannot
  see a field missing from both: three `TaskItem` fields from 0.4.0 went undeployed for a week that way, and the
  first flip of a switch on a friend's Mac stopped his sync for good (2026-11-06). `release.sh` now also fails its
  preflight while Production lacks a field the models have (`CloudKitSchemaCheck`).
- **The bolt is filled only when the mirror has fetched and the records were found the same; and sync costs
  nothing at rest** (rounds 26 and 27). SwiftData's CloudKit mirror is the engine; HITList never pokes it. The marks
  are a pure function of the mirror's own events, the account, the network (`SyncState.derive` → `SyncSteadiness` →
  `SyncSessionGate`) and, since George's "the bolt should not be able to be filled while the three records differ",
  of a comparison of iCloud's records with this device's (`SyncRecordCheck`, `SyncAudit.compare`). What made 0.9.4
  to 0.9.9 fail stays out, each of which cost a release: **no read of iCloud on a timer** (a read follows something
  that happened: the session's first import, coming back after half an hour, trouble clearing, Check iCloud… or
  its repairs, an import or export while the two differ); **nothing about iCloud kept between launches or between
  reads** (a stale copy disagrees for good); **a difference believed only when two whole reads both find it**;
  **words that say what is known** ("1 label and 2 filters on this device aren't in iCloud", never "Sending");
  **no timer with nothing pending** (every timer is one `Task.sleep` to a known deadline, armed by an event);
  **no animation without an end**, and nothing endless in the Mac's toolbar at all (each frame lays the toolbar out
  again); **a way back** (when iCloud won't answer the read, the bolt follows the mirror's word again); and
  **nothing repaired by itself** (a record here and not in iCloud was never sent or was deleted elsewhere; what the
  mirror does with a record it thinks it sent is not known). Before a round ships anything that draws or
  schedules, the Mac app's idle CPU is measured (`round-26/sync26/cpu-run.sh`, `round-27/sync/e2e.sh`): between a
  companion's moves it is 0.0%.
- Never add `com.apple.developer.icloud-container-development-container-identifiers` to any entitlements.
  Never open the real store under the Development environment. Never call `ModelContainer.deleteAllData()`
  or delete objects as a "reset": deletions mirror to CloudKit and wipe every device.
- Secrets: the App Store Connect key (`AuthKey_<key id>.p8`) lives in `~/.appstoreconnect/private_keys/`; its
  Key ID and Issuer ID are in the untracked `Config/Local.xcconfig` (`ASC_KEY_ID`, `ASC_ISSUER_ID`, beside the
  feedback address; `scripts/release.sh` reads all three there and stops without them) and are written nowhere
  in the repository (round 33: it is public); the key's contents never, anywhere. `~/.config/hitlist/api.env` holds an API key that must never be printed or pasted (the
  $200 promotional credit behind it expires 2026-11-05 and is not used any more).
- **Clean up before the hand-over** (George, 2026-11-18: "there are still many background tasks running … Those
  should be cleaned up whenever you're done with a release (along with my desktop and temp files too as
  needed)"): archive every finished session you started and remove its worktree once it is clean and merged;
  remove agents' worktrees and merged branches; delete the round's simulators; quit any Debug Mac app and any
  `caffeinate`; clear the scratchpad's and `build.noindex`'s old build folders. His Desktop holds his own work
  beside `HITList/`: touch nothing there that this project did not make. Say in the hand-over what was removed
  and what could not be.
- **A unit test never uses the real app's settings.** On a Mac the Debug build that hosts the tests is in the real
  app's group and shares its preferences file. A process that hosts tests therefore has a suite of its own
  (`AppGroup.settingsSuffix`, "xctest"; round 35: the day George's Mac moved to the new sync a test read his
  store's preference and found "a move waiting"). Never open `UserDefaults(suiteName: AppGroup.id)` in a test to
  write, and give every test that sets a sync preference a suite of its own all the same.
- **A process that hosts tests owns none of the device's state** (round 38). On a Mac the unit-test host is the real
  app's bundle in the real app's container: its notification centre, its Dock badge, its backups folder and its
  Application Support are George's own. `ModelContainerFactory.ownsDeviceState` (the real store's launch, and not a
  test host) is what every default reads that decides "this launch owns those" (`LocalBackup`, `NotificationScheduler`,
  `AccountSwitch`, `DayAnchoring`, `SyncAudit`, `SyncEngineHost`, the Todoist import's backup). A test that means to
  exercise such a path says so and brings its own folder, centre or closure; anything new that writes a file or
  schedules something takes them as arguments with no default a test could reach (the Todoist import's model has
  none: a test that forgets one does not compile). `isMainStoreOpen` still answers "is this the real store's name".
- **No session reads a real Todoist account, asks for a token or sends a request to todoist.com.** The import is
  proved with fixtures written from Todoist's documentation and a stubbed `URLProtocol`; George's own first read
  is the first real one, and its preview is the rehearsal (nothing is written before Import).
- **The settings suite follows the store, and a build before 0.9.20 is never launched here without a suffix**
  (round 37, brief 177). `AppGroup.settingsSuffix` names the suite for the launcher's suffix, the tests' own, or the
  suffix `SyncStoreGuard` gives the build, taken from the build itself. Until 0.9.20 a Development build launched
  with no `HITLIST_STORE_SUFFIX` opened HITList-Development.store with the **real app's settings** (the suite, a
  `static let`, was named one line before the guard's `setenv`), and from 0.9.18 the Stream ring's inbox then wrote
  "not connected" into them: George's ring stopped reaching his real app without a word. So: anything read once and
  kept must not depend on what a later line of the launch does (derive it; a Debug launch checks itself,
  `AppGroup.suiteFollowsStore`); **a side worktree of 0.9.19 or earlier (the "before" of a comparison, an update
  rehearsal) is launched on this Mac or his phone only with a suffix, or on a simulator**; and a suffix is letters,
  digits and "-" (`SyncStoreGuard.validSuffix`: before, "s_1" kept the guard off while the store's name fell back to
  HITList.store). What a plain Run from Xcode on a Mac still shares with the real app: `.standard` (one bundle id,
  one sandbox container: window and UI state) and the extensions (its widgets read the real snapshot; its share
  extension writes the real outbox). Reminders, the badge, Spotlight and backups are gated by
  `ModelContainerFactory.isMainStoreOpen`; the Keychain's items are named for the store.
- **The Stream ring's relay is George's own, and live** (round 36). `relay/stream-inbox/` is deployed by him with
  `setup.sh` on his Cloudflare account; his Mac and iPhone take captures from it every day. A session never
  deploys it, signs in anywhere, or sends a request to it, and its address (a `workers.dev` subdomain), his account
  id and its keys appear in no tracked file and no commit message. Its key is in his login keychain: round 36's
  supervisor read the relay's status with it during a live test, with him there; ask before doing so again.
  Everything is proved on this Mac (`test.sh`: a pretend Stream, a pretend Apple). A change to the relay is live for
  him the minute he redeploys, on the database the deployed version wrote: rehearse that upgrade and keep a way
  back (round 37, brief 178).
- **The same relay is HITList's connector for his Claude account** (round 42), and so open to the whole internet: `connector.js`. Nothing of
  it may be changed without `test/connector.sh`, `scripts/connector-e2e.sh` and a reviewer told to break in. Its address is as private as
  before. HITList's side and the tools go out with a release, the relay with his `setup.sh`; each must work with the other's last version.
- **On the engine the bolt shows a session, not every status** (`SyncEngineSteadiness`, round 35; George's rule in
  section 7). Only what is shown is steadied: whatever decides anything reads the engine's status or
  `CloudSyncMonitor.rawState`, and a report quotes `stateForReports`. A change to these rules goes to a reviewer
  told to break it before it is believed (two did, fourteen times, with every test green).
- **Settings → iCloud & data is a friend's page** (round 35, brief 174): sync, backups, export and import, Check
  iCloud…, Send sync log…, and the two that throw something away. Whatever is there for building or mending the
  sync goes in the group "For troubleshooting", shown after seven taps on Settings → About → Version
  (`SyncEngineSwitch.revealedKey`; About has the row that hides it again). Nothing a person can reach without the
  gesture says CloudKit, environment, Production, engine, zone or mirror (`TroubleshootingTests` reads the
  strings). `-settingsAsFriend YES` shows a Debug side store's page as a friend's. **From round 39 this is every
  page's rule** (George: no "easily visible dev features or globs of text/debug outputs in Settings" outside the
  seven taps): a new row for building or mending goes behind `Troubleshooting.isShown`, and
  `SettingsTidyUITests.testPicturesOfEveryPageAsAFriend` photographs every page as a friend's device shows it
  (the Mac's pages: the supervisor's own Debug app with `scripts/window-drive.sh`, which scrolls since that round).
- **The history was rewritten on 2026-11-18** (round 34, on his word): every commit is authored "Aeronyx" with a
  GitHub no-reply address, and the address, surname, home folder, App Store Connect ids and an old tracked build
  folder are out of all of it. This checkout's git identity is set the same way (`git config --local`): never
  change it, and never push a branch cut before that day (none is left here). A local backup of the old history
  sits in the notes folder as a bundle; it holds the old strings and never goes anywhere.
- **The repository is public: nothing that identifies a person goes into a tracked file or a commit message**
  (George, 2026-11-18): no e-mail address, surname, home folder (`~/…`, never `/Users/<name>`), device id (write
  "its id from `xcrun devicectl list devices`"), tester's name, App Store Connect id, or a real task's title. The
  feedback address and the App Store Connect key's ids live in the untracked `Config/Local.xcconfig`, which
  `scripts/release.sh` needs: **a new checkout cannot release until that file is copied into it**. What stays on
  purpose: the bundle, App Group and container identifiers, the team id, the first name. The history was
  rewritten the same day (the rule above).
- HITList's own sync engine: **a store syncs on it only when it was moved** (from 0.9.14: every build may run it,
  `SyncEngineSwitch.isAvailable`; the store's own preference decides, only the move writes it, and the group that
  moves a store by hand is hidden behind seven taps on Settings → About → Version; from 0.9.16 every device
  moves by itself once George's `HLRollout` record says so, and he has not made it). **Apple's engine runs with its own scheduling off** (`automaticallySync: false`): switched on, a fetch
  after a relaunch asks iCloud nothing, and what another device changed while the app was closed is missed until a
  later push (round 32, found only with George's phone beside the Mac). Never switch it on; the app's engine asks
  for each sync itself (`SyncEngine.pumpAfter`) and keeps its own push subscription. **Prove the mode that
  ships**: the probe had only ever run the manual mode while the app ran the automatic one. **Its CloudKit schema
  is the file** `dev/cloudkit/sync-engine.ckdb`: Production gets it by reset, import, deploy
  (`scripts/release.sh` prints the three steps), never from whatever Development holds, and the transport's probe
  is never run between the import and a deploy (it writes a field of its own into Development). **The way back
  has an order**: the first device back sends, every other downloads a fresh copy, and no build from before
  0.9.16 is installed on a moved device (0.9.14 and 0.9.15 held the switch and were not released). **The move
  made by the app itself is on from 0.9.16** (`SyncEngineSwitch.movesByItself`; George, 2026-11-18: "I also want
  it to force everyone to move over to the new sync engine") **and starts no account until his word**: one
  record, type `HLRollout`, in the public database of the engine's container (`SyncEngineRollout`,
  `dev/SYNC-ENGINE.md` section 14, stage 6). He makes it in the CloudKit Console; no released code writes it; a
  session never makes it in Production. A device whose account has already moved follows whatever the word
  says; the move always merges and never takes a fresh copy; the app finishes a written move itself
  (`SyncEngineMoveFinish`) and checks itself afterwards (`SyncEngineMoveCheck`). **Before any release that
  changes how a store moves, a reviewer whose only job is to lose a tester's data reads it** (round 34's brief
  171 overturned a rule of round 33 and found seven other ways), **and a second reviewer reads the code that came
  out of the first line by line** (brief 172 found eleven more, three of them losses, one of them in the fix made
  for 171). **On the mirror, rows of a task that share an `id` are never merged**: two devices cannot be made to
  keep the same one of two equal rows, and each deleting "the other" deletes the item everywhere. **A Debug
  build runs the move by itself only where asked** (`-syncEngineAutoMove YES` on a side store). **The rows that
  move a store show only where the group was revealed by the seven taps**; a device the app moved shows what
  happened and nothing to tap. **On the engine a sign-out removes nothing**
  (round 33); only a sign-in to a different
  account does, after a backup. **George is told ahead of anything that could wipe, hide or fail to carry
  over a friend's data**, so they can export first (his word, 2026-11-16). **The engine never reads absence as a deletion**: a deletion is known only from the store's own note of
  it (`SyncDeletionLog`, taken at `willSave`), and an item that is merely not on a device comes back from iCloud.
  Never add a rule, a repair or a "tidy up" that deletes in iCloud what no person deleted, and never a batch delete
  (`context.delete(model:)`) of a synced model: it bypasses the note. **The engine's records live in a container of
  their own**, `iCloud.com.trammells.hitlist.sync` (round 30, registered 2026-11-16, permanent): never point the
  mirror or any other reader at it, never write an engine record into the tasks' container again, and keep the
  tasks' container first in the entitlements.
- **Which clock a Flipboard switch keeps is one question with one answer**: `TaskItem.resetBoard` (core:
  `SwitchboardSchedule.resets`, through `filterSwitchboard`). A switch on a Switchboard keeps the board's clock only
  when its repeat is the board's cadence; any other keeps its own days (George, 2026-11-16: a board's reset is "a
  default", switches "shouldn't be locked to that reset time"). Never judge a switch's side, day or caption from
  `task.switchboard`, which only says where it is shown, and never rewrite a switch's repeat or due date because it
  was grouped.
- Crash reports and tester feedback hold names and addresses: `crashreports/` is ignored by git; never commit one,
  and never put a tester's name or address in a brief, a note or a commit.
- Delegated sessions never push, open PRs, merge, switch branches, run `scripts/release.sh`, use `sudo`,
  or `rm -rf`. The supervisor pushes `master` only. George runs `scripts/release.sh` (the permission
  classifier denies it to sessions anyway).
- The home-server backup prototype (`server/`, `BackupService.swift`, `Keychain.swift`) was never wired in and was
  removed on 2026-11-05; it is in history before `v0.7.1` and described in `dev/DESIGN.md` §5.

## 4. A round, step by step

1. **Read the feedback** and split it into sessions by file ownership, not by topic size: two sessions
   must never edit the same region of a file. Three parallel sessions is the sweet spot; the fourth
   waits. A session gets one coherent area (a parser, a screen, a data-model change plus its UI).
2. **Write one brief per session** in `dev/briefs/NN-slug.md` (next number after the highest; 33 was the
   last of round 8). Each brief has: George's words quoted verbatim; numbered items ("one commit each,
   failing test first where there is logic"); an **Ownership** list of files; a **Done** section (what
   must be visible in the simulator and which suites must be green); which files it must not touch
   because a sibling owns them. Update `dev/briefs/COMMON.md`'s "Round N ownership" block and "How sessions
   run" paragraph (build numbers, pending schema deploy). Commit the briefs to master first: worktrees
   are cut from master and must contain them.
3. **Start the sessions** with the app's session tool (`mcp__ccd_session__start_session`): `initiation`
   "user_asked", `context` "fresh", `model` "claude-opus-5-5", `effort` high (xhigh for a data-model or
   multi-screen brief), `use_worktree` true, `branch_name` the slug, `wake_when_done` true, a `background`
   of a few sentences (what the app is, that siblings run in parallel, that COMMON.md has the rules) and a
   `prompt` that says: read COMMON.md, then the brief, do it in this worktree on its branch, commit per
   item, `scripts/test.sh changed` green, verify in the iPhone 17 simulator, touch only the Ownership list, never
   push, and end with the report COMMON.md asks for (changes per commit, test counts before and after,
   how it was verified running, branch name, changelog lines, anything George must do, decisions George
   might reverse). The app puts each worktree under `.claude/worktrees/<slug>-<hash>` on branch
   `claude/<slug>-<hash>`. Write the brief file first and keep the prompt short; the brief is the contract.
4. **Wait.** The app continues you when a session ends its turn, with the first 400 characters of its
   report. Read the whole report with `mcp__ccd_session_mgmt__list_events` (`limit` 5). Do not poll.
   A session that asks for the simulator panel and gets no answer works from screenshots only; its report
   says what it could not tap, and that is your simulator checklist.
5. **Merge** into master in order: core/parser branches first, then UI, then the data-model branch last
   (`git merge --no-edit <branch>`). Conflicts are usually `dev/ROADMAP.md` (keep both rows), a doc comment
   (keep both paragraphs), and a shared view file where one side removed code the other kept. Read every
   conflict region before resolving. Then `xcodegen generate`.
6. **Apply the cross-session follow-ups** the reports name ("session 32 should call session 31's
   helper"), stale comments and README lines, and anything a report says it edited outside its list.
7. **Run the suites** (`scripts/test.sh --whole core macos`, then `scripts/test.sh ios`, in the background). Fix, do not skip.
8. **Check in the simulator** what no session could tap: the flows George will use first. Fix what you
   find, commit, rebuild, re-check. Then, before the hand-over, screenshot every main screen on both platforms
   (Inbox, Today, Upcoming, Flipboard, Browse, a Group, Settings; the Mac's equivalents) with demo data
   (`-seedDemoData`) and look at each as George would: a name shown twice, two controls that look alike, two fonts in
   one header, a control nobody asked for. Send the screenshots with the hand-over. 0.8.0 shipped an Inbox with all
   four of those because the supervisor looked at Today and the Flipboard and never opened the Inbox. A session's
   report that says two things look alike, or that it could not check something, names an item for you to fix.
9. **Write the notes** (§6): CHANGELOG section, What's New entry, `SettingsTests` pin. Record the round in
   `dev/briefs/COMMON.md`. Add a memory line if a rule changed.
10. **Push master** (`git push origin master`) and send George the hand-over message: whether a CloudKit
    schema deploy is needed, the release commands, what to check on real devices (haptics, the Mac), the
    decisions sessions made that George might reverse, and session effort levels.

Lessons from round 19 (twelve sessions overnight): **session notes do not wake you while any session you started
is still working**: the notes arrive with your next turn, so keep a background `sleep 420` as a wake-up timer and
read `list_sessions {"linked": true}` on each wake (ninety minutes were lost waiting for a UI suite). A message to a
working session waits until its turn ends: `stop_session` first when it cannot wait (the stop needs its call
repeated once with the input the tool prints). Twelve sessions saturate this Mac (load 800, swap full: the UI suite
took 95 minutes instead of 30): six that build is the ceiling; tell drawing sessions to draw first and build once,
late. Merge a session's first coherent commit early when others depend on it (the companion engine, twice). When two
or more sessions will hit the same test, fix it once on master and tell them.

Lessons from round 20 (eight sessions, an afternoon): **ask a drawing session for concepts first and look at them
at real size yourself**; three creatures made at the highest effort overnight had been called "not cute", and of the
first concept sheets two of three needed sending back (then look again at the stills in the app: what reads at 8x
does not read at 1x). Deliver such a note with `stop_session`, or it waits until the session's work is over. Eight
sessions still saturate the Mac once they all reach their suites. Before merging a session's early commit, build
both platforms' test bundles (a Mac-only view in a test broke the iOS bundle for three siblings). Put a newcomer's
swatch seat and any shared format flag on master yourself, early, so siblings never edit the same table.

Lessons from round 21 (six sessions, overnight): **six sessions that each boot a fresh simulator at once are too
many for the first half hour** (load 900, 15 GB of swap, SpringBoards crashing, crash dialogs left on George's
screen): start the drawing sessions first and the simulator-heavy ones twenty minutes later, and tell each to boot
one simulator at a time. Look at a device nobody has looked at for a week yourself before briefing it (brief 93's
walk on a Duo simulator took sixteen minutes and turned "poorly designed for his phone" into six named defects). A
drawing session's own pick can trade George's standard (a face that looks at you) for the brief's idea (reads as a
gargoyle): send it back at the concept sheet, with a stop. Relay one session's finding to the sibling it concerns
with a stop as well. `scripts/test.sh` builds into Xcode's default derived data: build the Debug Mac app with
`-derivedDataPath build.noindex/…` before you look at it, or you are looking at an old one. What's New must name at
least one real `Settings → Page → Row` path (`testWhatsNewPathsNameRealHomes`). **Run brief 93's walk on the merged
tree and read its notes as well as its pictures**: on the Duo it found that a second quick add in a row did not open
(a control switched off and on in place with `allowsHitTesting` and `accessibilityHidden`; take it out and put it
back new instead), which every session's own tests had passed.

Lessons from round 22 (seven sessions, done in eighty-five minutes before dawn): **George judges the hand-over's
pictures first, and may not release.** 0.9.5 went back from its pictures: text 6 pt from a card's border, a chip row
cut through a word at a card's edge and labels that filled their chips were all in the supervisor's own sheets. Before
a picture is sent, look at it for the floors (12 pt from text or a control to its card's border, 8 pt from a label to
its chip's border, 6 pt between controls, nothing cut at an edge); `CardInsetsUITests` measures every card and
`115-screen-insets/tool/measure.swift` in the notes folder reads a screenshot. A redraw that makes a creature
"sweeter" can lose what made it itself (Button): when George calls a creature large or creepy, change its moves and
its seat and show him before redrawing it; pin a drawing he likes to its tag with a test, so going back is cheap.
Put a round's shared inks on master before the sessions start, and when two sessions meet the same shared line (the
colour count, the snow count), fix it on master in the first one's own words and hand the others the hash to
cherry-pick, with a stop. **A clock in the brief works** ("report due 07:05 Eastern", items in order, stop starting
things fifteen minutes before): drawing sessions took 35 to 55 minutes, the spacing sessions 85. Ask for a concept
sheet within half an hour and look at it at 1x beside Hush: Phase went back twice, fifteen minutes each (a body that
read as a little figure, then a face that did not read at real size). The cast photographed in the real app, the
last build beside the new one, shows a creature round at a glance (`-companion`, `-pref.theme`, `-companionHour`,
`-companionSky`, `-companionSnowDepth` on a simulator; build the previous release in a side worktree for the "before"
row). A walk picture taken while three suites run can catch a card mid-animation (its lower half blurred): rerun the
step on a quiet machine before calling it a bug; the walk's corner tap is inside the status bar on an iPhone with a
Dynamic Island.

Lessons from round 23 (five drawing sessions, a morning; the creatures' third send-back): **a creature George has
seen is his.** He wants it kept, and a good rework barely shows at real size ("you kept his vibe without changing
much"); a free redraw is "so much worse" however well drawn. So a drawing brief names the drawing he likes, starts
from its pixels, changes the least that answers his exact words, and is judged at 1x beside that drawing. Pin what he
praises with a test the same day (`CompanionKeptTests` for Hush, the digests in Button's, Gargle's and Glim's
tests). **The supervisor's own rule was wrong twice** ("a face must look at you" sent Gargle's side-on profile back
in two rounds; the profile is the sprite George adores): when a session's pick and a rule of yours disagree, look
for what George has actually praised. **Send every concept sheet to George the moment it arrives**, with the pick,
and carry on: he was awake and would rather see a sketch than a build. **Draw it yourself when words fail**: three
passes of text about Tuck's sleeping eyes produced hooks and bunny ears; twenty minutes with a small renderer
(`round-23/draw/kit.py` and `view.py` in the shared notes folder: rows of ink letters to a picture at 10x and on
a "+" at 3x, 2x and 1x, in any theme, straight from a worktree's Swift file) found the frame and showed every session's current stills without
waiting for their sheets. Give exact rows, not coordinates in prose. Drawing sessions with a narrow brief finish in
25 to 45 minutes; a stop delivers a note at once, and a message to an idle session starts a new turn by itself (do
not stop it after).

Lessons from round 24 (six sessions in an afternoon; the creatures' fourth send-back, and the Flipboard): **when
George names a piece of a past build, start from those pixels.** He had liked 0.9.6's little canopy over Nod and
asked for it to be held; round 23 drew a new umbrella instead (an outlined dome with a hooked wire, which the
supervisor had pushed a session toward) and he called it "terrible". The answer was 0.9.6's canopy pixel for pixel
with a four-pixel handle. A long one-pixel line beside a creature reads as a wire at real size, whatever it is meant
to be. **Asleep is not limp**: eyes hanging straight down at cheek level read as "extremely depressed"; what read as
resting was the daytime drawing with the lids shut and the stalks a little shorter, leaning apart. **Every drawing
session at xhigh**: the one run at high in round 23 made the umbrella. **Shared engine pieces go on master before
any session starts** (the three water inks, as the snow inks in round 22), and exactly one session owns the engine
when it must change (121: glow, fade, thinning), with a test that every other creature draws as before. **A recipe
in COMMON makes five sessions' work one thing**: the water recipe (beads, a drop that runs off, a puddle, asleep
too, blue only) came back consistent from five sessions in under forty minutes each; where it broke was the
puddle's place, because the "+" is flat only in its middle (the seat tests caught every case; tell a session to
look at the profile before it picks a place). **Sketch in the sessions' first ten minutes and send rows with a
stop**: the sheet that comes back is already built on them. **A design brief can contradict itself**: 126's asked
for row tiles at the grid's size and for the next tile to show a quarter of itself; on an iPhone the result was a
tile cut at nine-tenths. Say which rule wins. And a session runs only its own UI classes: a test elsewhere that
pins the old behaviour (`testFlipboardLightsStayOnTheirSwitches` asked for one tile width on the whole screen) fails
only in the merged run, and is the supervisor's to rewrite. **Run the long UI suite on an integration checkout**
(`git worktree add -b integ-24 build.noindex/integ24 master`, merge the unfinished branch there, run
`scripts/test.sh ui` in a subshell) while the last session finishes: when its tip is what you merged, the run
counts for the final tree (`git diff integ-24 master` is empty). **A `cd` inside a compound command moves this
session's working directory**: run things in another checkout in a subshell. **George may ask for a stop** ("Come to
a stopping point … we'll pick up in a bit"): finish what is in flight, shut the simulators down, write the state
where the next context finds it (`round-24/STATE.md` in the notes folder), leave the sessions working unless he
says otherwise, and merge nothing until he is back.

Lessons from round 25 (five sessions, done in fifty minutes; the creatures' fifth send-back, and a friend's bug):
**read a bug's picture before its words.** George guessed a cause the code had handled two rounds ago; the friend's
screenshot (one quick-add line as the title, the caret at its end, nothing lit) said the phrase was stored text from
before the task had a time. Brief the session to reproduce in the running app first, and look yourself: the session
found the true mechanism and still filed the friend's own case as "a choice for George". When George's words
cover a case ("they must also work when editing a task that already has a time"), rule on it; do not pass it up.
**A new creature is judged in the line-up.** Ask for each candidate once in the row of all eight at 1x: Flint was
picked, cleaned and drawn (61 frames) in 47 minutes on four notes, each a picture and rows. What made Gargle not
fit was profile, a small eye and texture; what fits is a big head facing you, eyes of several pixels, flat tones
and one idea. Stray single pixels are texture; a symmetric shape on a one-pixel stalk reads as a star on a wand; a
flat ten-pixel roof reads as a crate. **Rename on master before the round** so every session branches from it.
**Briefs that name exact pixels finish in twenty minutes** (Phase's eyes by script from a named commit, Nod's
handle, Tuck's rows). **An early commit a sibling needs** can go to master when its only failures are in its own
session's old tests: say which test fails until the rest lands, and allow the sibling one `git merge master` in
words. Never chain a merge after reading a test log (`tail … && git merge` merged on a red run): read the result,
then merge. **Walk the fix as George will before ruling on its manners**: the supervisor asked for a stored
reminder to light up and wait for Confirm with a quiet ×; in the app, picking a time and swiping the sheet away
(what anyone does after a pick) saved nothing. What is found from the past and can count is applied at once, like a
pick. **George's left and right can be loose** ("up left" in rain, where every build had up right): follow
the words, show both, and say so in the hand-over. `pgrep -f HITList` prints every session's whole command line:
`pgrep -x HITList`. `stop_session` takes its `session` field exactly as its hook prints it, and a second tool call
in the same message is refused with it. **Run UI tests on a simulator made for them**: the one used for
`simctl launch` photographs showed no on-screen keyboard and failed two tests that pass everywhere else; before
blaming new code for a UI failure, run the test on a fresh simulator and on the last round's tree (ten minutes,
and both answers were "not this round"). Every Debug Mac build, test host and archive registers the app's widget
and share extensions: at the end list them all (`pluginkit -m -A -D -v -i com.trammells.hitlist.widgets`, and
`.share`) and `pluginkit -r` every path that is not under `/Applications/HITList.app` (there were sixteen).

Lessons from round 26 (no sessions; the supervisor alone, on the app George had running):
**look at the running app before reading a line of code.** George's Mac was still in the state he described, so
`sample <pid> 8` and `/usr/bin/log show` on it came first: the sample, symbolicated with the release archive's dSYM
(`atos -o build.noindex/archives/HITList-macos.xcarchive/dSYMs/HITList.app.dSYM/Contents/Resources/DWARF/HITList -l
<load address>`; `dwarfdump --uuid` proves the archive is the running build), named the toolbar's layout and the
bolt's animation within ten minutes, and the log said every import and export had succeeded. Neither opens, stops
or changes his app. **When the person says "it isn't syncing", check whether the engine or our words failed**:
here the engine had not failed once; the words had. **A status the engine can't back needs machinery, and the
machinery becomes the bug.** George's "filled only within 30 seconds of a confirmation" (round 20) could only be
kept by a second CloudKit client, a copy of iCloud's index and a comparison, 6,800 lines in all with the watchdog
and the steadiness; three old records then held the bolt hollow for good. When a rule can't be met from what the
platform reports, say so in the round it is asked for, and offer the nearest rule that can. **Measure idle CPU of
every build that draws**: an endless `phaseAnimator` on an 11-point glyph cost a fifth of a core because it sat in
an `NSToolbar` item. Compare two Debug builds on the same `-syncReplay YES` script (`cpu-run.sh`): 0.9.9 read 16 to
21% each second the bolt was hollow, the fix 0%. **A side checkout for the old build** (`git worktree add --detach
build.noindex/<round>/wt-<version> <commit>`, its own `-derivedDataPath`) takes five minutes and makes "before" a
number.

Lessons from round 29 (no sessions: the supervisor alone; a crash from a friend's two reports, then George's
"finalize and critically review your new CloudSync engine as if you were a lead Apple developer with a focus on
efficient simplicity"):
**A guard is a sign that the rule under it is wrong.** The engine read an item that was not on the device as
deleted there, so a store that read empty looked like everything deleted, and round 28 answered with a guard of
numbers, a hold that asked the person, a vouch the app had to remember before every bulk delete and a third way
out, each added by a finding. The review removed the cause: a deletion is known only when the store wrote it down
as it was saved (`willSave`, where a row can still say its `id`), and absence means missing. When a design needs a
heuristic to be safe, look for the fact it should have asked for.
**One sentence of George's did what four agents' findings had not.** The agents were asked for bugs and found
twenty; "efficient simplicity" asked what should not be there. Review your own design once with that question
before anyone is asked to test it.
**The rig is what makes a bold change cheap.** The brain's central rule was replaced in an afternoon because
1,040 tests and 1,000 random histories said within a minute whether it still held, and each failure named a seed
and a step: records pointing at a deleted item were no longer looked at once a save named only its own rows; a
transport reset forgot the pending list; a rig "sync" needed to be the app coming forward. Add a fault for the
new rule (`rowsLost`) the same hour.
**Compare on the same seed before calling a simulation failure new**: `git worktree add --detach <dir> <commit
before>`, the same command, then remove it. Account seed 362 looked new and was not.
**The `async` form of an Objective-C delegate method with a completion handler calls that handler on any thread.**
UIKit's handler for a notification response must run on the main thread and iOS 26 aborts the app otherwise (two
reports, every tapped reminder since the delegate was written). Use the completion-handler form for
`UNUserNotificationCenterDelegate` and `UIApplicationDelegate` and call it on main by hand; the frame to look for
in a crash log is `@objc closure #1 in <Type>.<method>` under `_performBlockAfterCATransactionCommitSynchronizes`.
**A crash on a friend's iOS could not be reproduced here**: the simulators are iOS 27 and a Debug build stands down
from reminders (it opens a side store). Say so in the notes instead of implying a reproduction.
**Crash reports and feedback files hold a tester's name and address**: `crashreports/` is in `.gitignore`.
**Code that only tests use belongs behind `#if DEBUG`** when it lives in the shipping library (the rig, the
in-memory store): 3,000 lines were being compiled into every release. The long simulation runs add `-Xswiftc
-DDEBUG`.

Lessons from round 30 (no sessions: the supervisor alone; grouped switches keep their timing, and the engine's own
container):
**Ask first whether a new behaviour needs a new stored fact.** "A board's reset is a default, not a lock" reads
like a flag on each switch: schema V7, a field in both CloudKit environments and the engine's schema, and a deploy
that is forbidden until Development is reset. Every switch on a board already carried its board's cadence as its
repeat, so the repeat itself says which clock a switch keeps, old data means what it meant, and the release needs
no schema change. Name the one case a derived rule cannot express (here: a rolling week on a weekly board) and
what would lift it, in the notes and to George.
**Route one question through one function before changing its answer.** The Flipboard asked "which clock" in ten
places by way of `filterSwitchboard`; changing that one property moved every list, widget, reminder and caption
at once, and the tests of the old behaviour said where the remaining three direct reads were.
**A new iCloud container is not usable in its first minutes.** A send answered "Not Authenticated", then "Bad
Container: couldn't get container configuration", while `cktool export-schema` already answered; five minutes
later everything passed. Check with `cktool` that it exists and wait, before suspecting the code.
**A step that tests a danger should be re-read when the danger is designed out.** The probe waited for the mirror
to import after the engine's save and failed when no import came; across containers none can come, which was the
purpose of the change. A failing check may be the proof.
**Why no push ever reached a Debug Mac app on the engine**: on a Mac only Core Data's mirror registered for pushes,
and the engine turns the mirror off (it registers itself now); and two apps on one Mac are one device, which iCloud
does not notify of its own change. Do not spend another run on it here: it needs a Debug build on a second device.
**Driving a menu in my own Mac app**: a click that opens a menu leaves the window looking inactive in a
single-window capture (the menu is another window); arrow keys sent before the menu is open move the list's
selection instead. Open it, capture once to see the inactive title bar, then send the keys.

Lessons from round 34 (the move made fit for everyone; four agents and the supervisor's own engine work; 0.9.16):
**Brief a reviewer to make the promise false before making it.** George asked to be told plainly whether testers
keep their data; brief 171 was told to lose it, walked twelve kinds of person through the move with the code
open, and came back with a proof that round 33's "fresh copy" rule was both unnecessary and the one way to hide
everything, that "caught up" as first drawn left records behind, and that a pause split one person's devices.
Each became a rule with a test; its own tests went into core. **A design that needs a person to type an exact
name in a console the supervisor cannot see is not finished**: the word was first one record named `everyone`
under a custom security role; `cktool` cannot name a record, Chrome was not connected, so the app now reads any
record of the type and the file keeps its standard grants. **Rehearse each rule on the real service as soon as
it compiles**: the word (six states), the wait, the move, the Mac's own relaunch and the device's own check all
ran against iCloud's test side within the hour, and the first real run showed a path nobody had written a test
for (a store with differences only on its own side, which the rule counts as caught up). **Debug builds share
the real app's Documents and reminders on a device**: a side store's account "switch" (Development's account id
is not Production's) had set George's real daily backups aside on his Mac; every writer of that folder now
checks it runs on the real store. **`archive_session` wants the app's own label** or each call takes two, and
one unlabelled call in a batch voids the rest; archiving only detaches a worktree, `git worktree remove` frees
it. **`rm` with a shell variable in its path is refused** by the harness: literal paths. **A fix made for a
review needs a review**: the merge added for 171's A5 (rows that share an id, merged on the mirror after a way
back) was the worst finding of 172, which read the finished code line by line with tests it wrote, ran and
deleted: two devices each keeping "its own" of two equal rows and the mirror taking both deletions everywhere.
It was taken out rather than tuned; doubles are an eyesore and a deletion nobody made is a loss. The same
reading found the three moments nobody had walked: Reset local cache while a move waits, a process the system
started in the background ending itself, and patience running out in the first second of a launch. **Ask the
reviewer for a table of "would a test fail if this rule were broken?"**: seven rows said no, and two of those
rules were broken. **A constant that is true for every build is true for every agent's Debug store too**: with
`movesByItself` on, every side store on the mirror would have followed the zones the rehearsals left in
Development. **CI's runner is slower than this Mac by more than twice on a bad day**: a test that bounds CPU
time at twice the local figure fails a push that changed nothing (the simulation's bound is now for a rig grown
several times dearer, not for a runner). **Measure the phone with iCloud on and with a store that has grown**:
brief 168 measured the demo week with iCloud off, as it was told to for safety, and found nothing slow; the
supervisor's own run on a synced side store with forty switches found the overdue lights eating half the main
thread, and one with 1,500 tasks found tab switches of 0.4 to 0.7 s. `ResponseAutopilot` in a Release build
(`-D RESPONSE_PROBE`) is the tool; `sample` on a simulator's app process says whose code the time is in
(`xctrace list` shows the phone offline, and attaching by pid works all the same). **A faster number on the Mac
is not a faster phone**: two changes in core cut a step from 51 ms to 10 in a Mac test and changed nothing the
phone could measure, because the phone's time was SwiftUI's. Say which was measured where. **Know what he is
running before reading his complaint**: nothing had been released since 0.9.13, so "still slow" was 0.9.13, not
the round's work. **Count, do not read**: the size of his store came from his newest daily backup's counts
(59 tasks, 6 open, 5 switches), and it changed what the measurements meant. **A simulator made fresh slides its
keyboard away and back while XCUITest types**: taps aimed meanwhile miss (`waitUntilStill`), and Command-A
never arrives; two "failures on the base too" were this, read from the test's own screen recording
(`xcresulttool export attachments`, then frames with AVFoundation).

Lessons from the night before 0.9.16 went out (2026-11-20; George: "Most of my friends' devices auto-update …
Refresh your confidence and then tell me to deploy"; `ROUND-34.md`, "Before release"):
**Auto-update means friends run the build before George does, so the question is the first day, not the round.**
Three things answered it that the round's own proof had not. **Run the update for real, from the last tag
friends have**: `git worktree add --detach build.noindex/<r>/wt-<tag> v<tag>`, `xcodegen generate` there, build
it for a simulator of your own, seed a side store (`SIMCTL_CHILD_HITLIST_STORE_SUFFIX=… simctl launch …
-seedDemoData YES -disableCloudKit YES`), copy that store's three files over `HITList-Development.store` in the
app group's folder (`simctl get_app_container <sim> com.trammells.hitlist groups`), open it once in the old
build, write every `Z…` table out with `sqlite3` (the join table has no `Z_PK`: `ORDER BY 1,2`), install the new
build over it, open it with no arguments, write the tables out again and `diff`. First `git diff <tag>..HEAD --
HITList/Models`: if the models did not change there is nothing to migrate, and say so. **Three read-only Opus
reviewers, one lens each, on the diff since the last build friends have (three rounds, here), found six real
things in six minutes each after every suite had passed**: day one with nothing asked for; what the build says
about itself against what the code does; whether the faster screens can show something old. Tell each what the
others cover and that a wrong finding costs as much as a missed one; ask for the failing input and CERTAIN /
LIKELY / UNSURE. Verify each finding yourself and run its new test once against the old code (four of five
card tests failed there, as they should). **A reviewer's "unsure, worth one tap" is a test to write**: Show
completed is passed to the lists only as a binding, nothing had switched it on since round 32 moved it, and it
took a UI test to learn that it works. **A thing done "on the way to the background" is done to half-typed
words**: the card's full Confirm there reads "at 1" as one o'clock (still so; see above). **A fix made the night before a release is new code the night before a release.** For the half-typed word the
supervisor replaced the card's save-on-leaving with one that stored the words unread; every suite was green; its
own second reading an hour later found it wrote an unedited title back over another device's edit (round 28's
finding 5, named in the comments of the code around it), and a reviewer given only that function found a whole
"tomorrow" left as plain undated words after ×. It was taken back and the smallest thing kept (the last space
put back in the field). So: the night before, mend what is small and certain, name the rest as known, and give
any change to how typing is saved to a reviewer who did not write it before believing it. **A count taken out of a view's body no longer puts itself right on a redraw**: give it the lists'
clock (`ListClock.next`). **The version in `project.yml` is the last release's until `scripts/release.sh` bumps
it**, and nothing in the app acts on a change of version, so a build of master stands in for the update.
**`simctl openurl` stops at "Open in HITList?"**; the Simulator tool needs George's grant for each new
simulator and he may not be there: drive with XCUITest. **His phone runs XCUITest once Enable UI Automation is
on** (it has been since round 34): `xcodebuild test -scheme HITListUITests -destination "platform=iOS,id=$(cat
build.noindex/round-33/phone.udid)" -derivedDataPath build.noindex/<r>/dd-phone -only-testing:…` while it is
unlocked (`devicectl device info lockState`: `passcodeRequired: false`), on side stores with iCloud off; leave
out the classes that meet a system question (location, calendar), the Duo's, the companions', widgets and the
share sheet, **and `SweepPolishUITests`**: its summary test switches on Settings → Reminders → Morning summary,
and iOS then asked his phone whether HITList may send notifications (he had never been asked). Nobody may answer
a system question, so it stayed on his screen and every test after it failed (the log says "Interrupting element
Alert … springboard"); he was told it is there and that his answer is the real app's too (one bundle id). Before
a phone run, grep the chosen classes for anything that asks the system (`requestPermission`, a summary or
reminder switch, a calendar or location row). The Flipboard's tests take a minute for every step there ("App
animations complete notification not received": the overdue lights never rest), so give them a run of their
own or leave them to the simulator. Three failures on the phone are the phone's, not the app's: a tap aimed at
the middle of a row that lies under the screen's bottom edge does nothing on the device and works on a simulator
of the same size (About, the last row of Settings' first screen on a 6.1-inch phone; the Move row on a Debug
side store); and a side store's settings start from what a build before the app group left in `.standard` on
that phone ("the default filters are seeded"), so `testBrowseTakesFiltersInTheSearchField` finds no chips.
Next round: do not carry `.standard` into a side store's suite; scroll a row clear of the edge before a tap; and
make Settings' first screen fit a 6.1-inch phone, as brief 86 meant. It replaces the app on his phone with a test
build: tell him, and that TestFlight puts his back.

Lessons from round 41 (2026-12-27: one night, four reviewers and three builders beside the supervisor, who built two briefs
alone; `ROUND-41.md`, "Lessons", has the rest): **a night's reviews find more at the second reading than one expects**, because
the mends are new code: three of the four briefs' worst faults of the second reading were in the first reading's mends. Keep the
reviewer who knows the code, give it the difference alone, and stop when what it finds is old or needs a machine's speed.
**Start the whole UI suite on an early tree, from a build of its own** (`-derivedDataPath build.noindex/ui`), while the
reviews run: two hours of simulator time cost the round nothing. **Never `cd` into an agent's worktree**: the session took it
for its own folder; `git -C` and absolute paths. **Merge a brief before its last reading when the mends will be small** and
nothing is pushed: the whole suites then run on the merged tree while the reviewer reads. **The three readers of everything since
the last tag, one question each, found in twenty minutes what eleven readings of the briefs had not** (an old fault in the
switch editor that was George's own complaint word for word, two new ones from that night's last mends, three untrue lines of
What's New): never skip them, and give them the night's last code. **Rehearse the release on a detached copy with the new version
number in it** (`project.yml` changed as `release.sh` changes it; the Mac's suite, both archives, the script's own checks): a test
that knows the version fails there and not in George's hands. **Run the iPhone's suite once on the app compiled as a release is** (`-configuration Release ENABLE_TESTABILITY=YES
SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) DEBUG'`, ten minutes, only ever in a simulator: on the Mac such a build could open the
real store): objects live shorter there, and it told of a slow path every released build had been on since 0.9.22. **Random edits
find what readers do not** (`TypingFuzzTests`): whatever runs on every key gets such a test.
**Try the update for real and look at the first screen**: two tips
lay on each other there, in a picture nobody had asked for.

Lessons from round 40 (2026-12-03: 0.9.22's release failed at its preflight on a Mac updated that morning; four
builders and four reviewers for 0.9.23, resumed until each reviewer said ship): **an operating system update is a
release event.** The Mac went from macOS 26 to 27 between the hand-over and his release, and two tests that had
passed 2,982 strong the night before failed: ask what his machines run before saying "release", and run the
release's own preflight again on the day if anything under it moved. **A test that fails on a new system may be
telling the truth about the app**: the pill's test was "flaky" from run to run because the app was (the toolbar's
last item measured before 27 had placed it); read the running app before mending the test, and when captures are
not to be had, read it through Accessibility (frames of the toolbar's items, a sidebar row selected with AXSelected:
no synthetic input, no capture, only on an app under `build.noindex`). **A window off every screen is not displayed
on macOS 27**: no tracking-area update, no final toolbar placement; a hosted test asks for what it reads. **A
system dialog raised by the supervisor's own tool is still George's**: the first window capture after the upgrade
put macOS's screen-capture question on his screen; it was read (its own window only), reported once, never
answered, and the round went without Mac pictures. **The reviewer finds what the supervisor's own ruling broke.**
Three times a fix asked for in the supervisor's words was wrong: "only Completed's view tree may change" as an
if/else threw away every list's state on the Mac, where one view is reused; a reminder carried over at completion
could not tell a typed clock from "In 1 hour"; an Undo-only toast went against George's own rule that the toast is
entirely clickable. Each cost a builder's pass and a reviewer's reading: **before sending a ruling, check it against
section 7 and against how the code holds the view or the field, and say the intent rather than the mechanism**.
**The same reviewer, resumed with the diff alone, converges**: 215 in three readings, 214 in four, 213 in three,
212 in three, each later reading shorter than the last; a reviewer's failing tests go to the builder by commit and
come back passing unweakened, and the one expectation a ruling overturns is named. **Count the week before a wave
and after it**: a "small fixes" round of four briefs cost a quarter of his week, most of it in the fix loops and in
the supervisor's own turns at half a million tokens of context each. Keep closing notes to a line while agents run,
batch what a turn does, start from a compacted context where he offers one, and say the cost to him while it can
still change a decision.

Lessons from round 39 (2026-12-02 and 03: his notes on 0.9.21 and thirteen one-lens reviews of it; fifteen builders,
their reviewers; 0.9.22; `ROUND-39.md` has the round's own list: "iterate" on a creature, three readings, a ruling
can be wrong, one scratchpad, the Mac's load, battery). From the night before the release, alone with the Mac on
power and his iPhone on the wire: **Measure before capping.** The supervisor gave every UI test five minutes after a
simulator hung for thirty-six, and the next run "failed" a test that has taken fifteen minutes in every round
(`testFlipboardSwitchesStayOnTheBoardUnlessTheyOptIn`: a minute's wait for idle at each step with a menu open on the
Flipboard); read the last round's log for the slowest tests first (now 1,200 s, 1,800 at most). **Read a failing
test's picture before its code, and run the released tag beside it.** On his phone a reminder-phrase test failed
with every simulator green: the screenshot showed the typed "!30mb" arriving as "0mb", a slow-typing copy of the
test passed, and 0.9.21 built from its tag failed the same way on the phone, all inside twenty minutes. An old race
at machine typing speed is a line in the hand-over; a regression would have held the release. (A side checkout of
the tag builds for his phone in two minutes; put the round's own build back afterwards and say when the phone is
his again.) **When he says a page shows too much, look at it as his device shows it, then as a friend's.** A
friend's Settings were clean; his own Mac had held the reveal key since before the seven taps existed, so what he
saw was the troubleshooting group and the Sync log. The mend was one launch-time line (`Troubleshooting.hideOnce`),
and three rows of the Mac's that were everyone's. **A foreground wait is an `until` loop of at most ten minutes**
(`until grep -q … ; do sleep 20; done`); a longer one moves itself to the background and notifies. **The clock
moves slowly beside the work**: a dozen steps fit in a minute, so start the long runs first and do everything
else under them (the unit suites, two UI lanes and the phone's run overlapped without a single flaky failure once
no agent was building). **Uncommitted tests in reviewers' worktrees are work**: save every worktree's diff before
the clean-up; one was a passing test nobody had run.

Lessons from round 38 (2026-12-01 and 02: George's six notes on 0.9.20 and his whole Todoist account; five agents,
six reviewers each resumed for a second and third reading; 0.9.21; `ROUND-38.md`): **Ask what the platform already
does before building around it.** A swipe carried three quarters across a row already ran its action in 0.9.20 (the
builder's first test found it), so the change was the question asked, not the gesture; macOS never installs an update
under a running app (this Mac's own log of three TestFlight installs and `appstoreagent`'s strings said so before a
line was written), so the dot's usual state is "is out", not "restart". **"Did you try keeping the system's own?" is
worth a round**: the pill went from a capsule drawn by the app (thinner glyphs, lost taps, no Bold Text, a soft gear
on the iPad) to the system's group with each symbol's alignment widened: fewer lines and every behaviour back. Put
the question in the brief: what does the system give here for free, and what would keeping it cost? **A guess about a
finger is not a rule**: telling a carried-through swipe from a tap by watching touches had a hole within one review
(drag the red button itself across); "a swipe's Delete always asks" has none. **For a thing nobody can run for real,
one reviewer stands in for reality and another hunts loss**: the import's API reviewer read the vendor's
documentation from the source, wrote a fixture of its example objects verbatim and a table of 225 real repeat words
with the dates each should give (now a test); the data reviewer followed Undo, doubling and what a test touches. They
found different things at every reading. **The supervisor's rulings need the reviewer too**: three of mine were
wrong (a failed update check "is silence" made it forget what it knew; a threshold made the second-device warning
quiet in the worst case; a plural guard swallowed "tomorrow at four drinks with Sam"), each caught because the fix
went back to the same reviewer. **Write a fix list to a file** (`round-NN/<brief>/ROUND-n.md` in the notes folder)
and send a short message pointing at it: it survives a compaction and a sleep, and the reviewer reads the same
words the builder did. **Save an agent's report from its transcript by script** (the last hand-back, or the last long
message to main), never by retyping, and look at the saved file's size: the first version of the script saved the
agent's closing chat line, 70 bytes, and a reviewer read that. **Power**: `pmset -g batt` said AC at the start; he
unplugged twice in the night and the Mac ran flat once (two and a half hours asleep, agents frozen mid-run and
resumed). A background `until pmset -g batt | grep -q "AC Power"` wakes the supervisor when power returns; hold new
heavy work while on battery; tell him once. **Five builders and six reviewers saturate this Mac** (load 600 to 800):
a simulator would not boot in a minute for the supervisor's suite (boot it first: `simctl bootstatus -b`), UI tests
typed into nothing, a keyboard-driven Mac test flaked. Run the merged tree's proof after the agents are done.
**The merged tree's UI suite found what three readings of a branch had not**: the first-run tip on the
magnifying glass no longer showed (a bar button whose label is a `Label` takes no popover tip), and neither the
builder nor its reviewer had run `FirstRunUITests`. Name in a brief the classes that exercise what a change's
neighbours hang on it (tips, tests that tap the control), not only the classes about the change. **A slow UI test is a finding**: two took 25 minutes because every drag walked every row's properties; by known
titles and with the probe on demand they take three and a half. **A `cd` into an agent's worktree in a compound
command moved this session there** (again): `git -C`, or `cd` back as the first thing. **When he offers his phone
late and is going to sleep, say no**: a device run needs it unlocked for half an hour and leaves a test build on it
overnight; the simulators' proof stands and the hand-over says the phone was not part of it.

Lessons from round 37 (2026-11-30: a review of round 36 a week on, then its fixes; five reviewers, five agents, a
Fable supervisor; 0.9.20; `ROUND-37.md`): **A second set of eyes a week later, one lens each, found what four
reviews on the day had not**: a trap that would have unplugged George's ring the first time he pressed Run, two ways
the relay made one capture two tasks, a banner that rang twice. Verify each finding in the code before counting it,
and save every report with what was verified (the notes folder, `round-37/review/`). **Every fix went back to the
reviewer that found the fault, and every first reading of a fix found a new fault in it** (a Disconnect that forgot
an unsent ack; a key of the words alone that dropped every repeat for a month; a "!" in front of date words that no
longer opened the list; folds erased by an emptied store). The second readings found one-liners; the third rounds
were those. Budget three rounds for anything that matters, and resume the same reviewer (`SendMessage`): it keeps
what it learnt. **A reviewer that may run the thing writes failing checks**: the relay's reviewer, given a scratch
copy and ports of its own, proved four findings with scripts the agent then took into its suites, and on its second
pass undid each fix in turn to see which check failed (a fix no check holds is a finding). **An agent that changes
an older test's example to make its change pass has undone a rule**: have the reviewer read what earlier rounds
settled. **Ask for a measurement, not an impression**: the supervisor looked at a picture of a wrapped board name
and called it fine; the reviewer measured 13 pt against 44. **Prove a dangerous fault where it cannot hurt**: a
simulator of one's own holds no real app, so "this build writes the real app's settings" was shown there, before
and after, and never on his Mac. **The app's permission check refuses `git push` and a read of CloudKit's public
database from this session**, even in a round George started: hand him the push; agents' worktrees are cut from
`origin/master`, so their first line is `git merge --ff-only master` and later rounds begin with `git merge
master`. **A test host that crashes while an agent writes a test leaves "HITList quit unexpectedly" on George's
screen**, which stops `window-drive.sh` for every agent after it; the reports
(`~/Library/Logs/DiagnosticReports/HITList-*.ips`) name the test; nobody dismisses the notice: tell him it is there
and that Ignore is the button. **Each time the supervisor is woken it reads its whole context again**: one
background command for a whole proof, not five; short closing messages; no wake-up to poll.

Lessons from round 36 (2026-11-23: reminders in quick add and the Stream ring; two agents, four reviewers, an Opus
supervisor; 0.9.18; `ROUND-36.md`): **Read a vendor's own help pages before designing around its product**:
support.sandbar.com refuses automated fetches, the app's built-in browser read it, and one line ("What you need: An
active Upstream subscription") turned a webhook-only design into a webhook and a free poller; a third-party bridge's
code had the signature right and said nothing of the tier. **The Agent tool's worktrees are cut from
`origin/master`**, not from local master: push the briefs first, or tell the agents (both read theirs with `git
show`). **Send a review's findings back to the agent that built the thing** (`SendMessage` resumes it with its whole
context) after fast-forwarding its branch to master (`git -C <its worktree> merge --ff-only master`): three rounds
each, and the generated project file was the only conflict. **Review a parser change with a corpus**: a few hundred
realistic titles through the old and the new code (`git archive` of each tree into a throwaway package that depends
on each `HITListCore` by path) at several times of day; after two rounds of green tests it still found five titles
that read worse. **Decide a reviewer's design question yourself, and say why in the next message** (no task ids
derived from capture ids: sync identity; an explicit 0 for "remind me at 5": asked for that time). **A feature for
one person is listed only where it is in use** (`StreamRingListing`): a friend's Settings stays as it was.
**George's Fable week can run out**: he switches the session to Opus, whose use draws on the all-models week; read
`get_usage` before each wave of agents (this round went from 68% to the mid-80s).

Lessons from round 35 (2026-11-20: the day George's own devices moved; one agent, two reviewers; 0.9.17;
`ROUND-35.md`): **His Mac's own system log answers what his message leaves out**, and may be read:
`/usr/bin/log show --last 30m --info --predicate 'process == "HITList" AND subsystem == "com.trammells.hitlist"'`
has every line of the sync log and the move's own notices ("it failed" was a row he had misread; the log showed
the move had never begun). **A row that reports on other people must say so**: "Everyone's move: Not released"
read to him as his own move failing, and a warning to "wait for the bolt" was shown on a Mac whose bolt could not
fill. Say what is known, about whom. **The first use of anything by a person is its real test**: the Mac's hand
move had only ever been driven from a terminal and from tests; nobody had read its question in the state his Mac
was in. **A change that passes its tests and a live run is a draft**: the bolt's steadiness went to a reviewer
told to break it, who found eight things, was mended, and went to a second who confirmed those and found six
more (time the process spent suspended, the Mac asleep, a strike left armed). Send the mended version back; stop
when a reviewer finds only what is by design. Ask each for the sequence with times, and whether the tests would
fail if a rule were broken. **A state the engine remembers across launches is not a state of this launch**:
`firstFetchDone` made the first status of every launch read "synced" before anything was asked of iCloud.
**Prove a sync change on iCloud's Development side with the Debug Mac build on a side store**: `open -g -n --env
HITLIST_STORE_SUFFIX=<name> --stdout <file> <the Debug app under build.noindex> --args
-ApplePersistenceIgnoreState YES -syncEngine own -rehearsalEdits <seed>`, then read "Marks show" for that pid in
the system log: what the bolt showed, line by line, while real records went and came back. **The Mac test host
shares the real app's group** (the rule above): when a hosted test fails only on his Mac, suspect his real
settings before the code. **A Mac app left for another keeps its scene "active"**: what must happen when a person
comes back to a Mac app hangs on `NSApplication`'s activation and on wake from sleep, not on the scene's phase.
**Keep the Mac awake and on power before a long run, and look**: `pmset -g batt` said "discharging" twice this
round while builds ran (he had unplugged to move about); a closed lid the night before cost a hundred minutes.
Tell him in the message when you see it. **An agent's own pictures are the hand-over's pictures**: brief 174's
before and after, read by the agent and again by the supervisor, were enough to judge the page; ask for them in
the notes folder in every brief that changes a screen. **The Debug Mac app may open no window for an agent**
("No windows open yet" on every launch but the first): `ImageRenderer` in a hosted test draws the Mac's page
instead (`MacICloudPicturesTests`, on demand).

Lessons from round 33 (seven agents at once in the two hours before a usage limit reset; 0.9.15):
**Seven agents on one Mac finish, but their own proof thins out**: builds were slow, a Flipboard UI test ran past
ten minutes on two agents' simulators, two agents' Debug Mac apps opened no window (a third's did), and three of
them stopped UI runs to make the clock. Their hosted suites were whole; **the UI suite on the merged tree is the
supervisor's, and it is where the round's regressions show**. **Read the usage before and during**
(`get_usage`): 9% of a week carried seven Opus agents for 75 minutes and the supervisor, with extra usage switched
on, so running past the limit would have been billed; keep your own steps few while they run. **"Commit each item
the moment it is whole"** in the shared block meant every agent could have been stopped at any minute with nothing
lost. **Merge an agent as it reports**, the one that edits `dev/` first; the generated project file is the only
conflict, and `xcodegen generate` settles it. **An agent told to find identifying strings found two the
supervisor had not thought of** (the App Store Connect key's ids in the release script): a brief that says "if you
find a credential, stop and put it first" earns its line. **George's phone can be installed on and launched without
his help, but not driven**: XCUITest and `xctrace` need Settings → Developer → Enable UI Automation on the phone,
his to switch on; ask for it in the message that asks for the phone. **A slow app measured on a side store with
iCloud off is not the app he has**: what runs only with the real store and the mirror (reminders after each save,
the export, the comparison) was in none of the numbers; say so, and measure it next. **Do not edit a compiled
file while a suite builds**: notes and documents first, `WhatsNew.swift` and its pin after. **An agent's "my test
could not scroll it" is a finding until someone has dragged the thing**: the Week layout's pictures showed the grid
where it had opened, and it took the supervisor's own test (a drag, a flick and a swipe by screen coordinates) to
learn that the grid scrolled and XCUITest's `app.swipeDown()` had begun above it. On the way the same pictures
showed what no test asserted: three tasks at one time drawn as rings with no words and running out of their
column, and an hour's name half under the present time. **Look at every picture an agent could not take.** Three
XCUITest traps met that hour: an `accessibilityIdentifier` on a container lands on each of its parts, so "the
first match" is the header; `app.swipeDown()` starts where XCUITest likes, so drag by `app.coordinate(…)`;
`TEST_RUNNER_…` variables must be in `xcodebuild`'s environment, not after it as arguments (a whole suite ran
without saving a picture). **Two simulators running UI tests at once share the Mac's keyboard**: a test that types
Command-A failed in the full run and passed alone. The Flipboard's breathing light keeps XCUITest from ever seeing
the app idle: `testFlipboardSwitchesStayOnTheBoardUnlessTheyOptIn` takes fifteen minutes, in round 32 too.

Lessons from round 32 (fourteen agents with the Agent tool; the engine made ready, the whole app reviewed):
**A rehearsal with the real second device found what three reviews, a simulation of thousands of histories and an
18-step probe had not.** The fault (Apple's engine not catching up after a relaunch) lived in the one mode nothing
had run: the app ran the engine scheduling itself, every proof ran it by hand. Before anything goes live, list
what differs between the rig and the product (a mode, a build setting, an environment, the number of devices) and
run the product's side of each.
**An audit that shares nothing with the thing it audits is worth a day.** Check iCloud… on the engine reads the zone
by a second road; it named the six missing records while the bolt was filled. Build the independent check before
the rehearsal, not after.
**The same symptom can have two causes.** Two stores on one Mac did not fetch each other's changes because iCloud's
change feed does not come back to the device a change was made on; the phone did not for another reason
altogether. When a known limit explains a symptom, still run the case the limit does not cover.
**Ask CloudKit directly when the engine's answer is in doubt** (`-rehearsalRawChanges`, `HITLIST_SYNC_TRACE=1`): one
raw request beside the engine settled in a minute what an hour of reasoning had not.
**Agents as reviewers and fixers**: six read-only reviews in parallel (each with a severity scale, "a finding is a
sequence of steps", and "no padding") gave some sixty findings in fifteen minutes to an hour; five fixers followed,
each with a list of files that were its own and a list that were not, and every merge was clean. The harness
refuses an agent's report file: the report is its final message, and the supervisor saves it. Cut worktree agents
from a commit that holds their brief, and tell them to fast-forward if they find they were cut earlier. An
interrupted tool call means stop: say where things stand and wait for George, whatever notices arrive meanwhile.
**Run the whole UI suite on the merged tree even when every agent ran its own.** Two agents each saw
`testSharedTasksAreOneGroup` pass on their branch; merged, a shared task reopened by Undo no longer came back (the
lists' new cache did not hear the shared store). A cache is only as good as the list of things it watches: for
every source a view reads that is not a query or a model, say in the key that it is compared.
**A reset of a CloudKit Development side takes the push subscription with it**, and Apple's engine does not save
its own again while it is not scheduling itself: the engine keeps its own now.
**A test that passes on the Mac can crash on the iPhone suite**: a detached task that outlives its test reached a
context whose container was gone. Anything a save triggers later must not run under the hosted tests, or must
not touch the store.

Lessons from round 31 (no sessions; the engine on George's iPhone, a push proven, the road written):
**George's phone can run a Debug build, on his word, and nothing of his is at risk from it**: a Development build
opens only its own side store and settings suite, and stands down from reminders, Spotlight and backups (read
`SyncStoreGuard`, `AppGroup.suiteName`, `SpotlightSync.isAllowed`, `LocalBackup` again before the next time rather
than trusting this line). It does replace the TestFlight app until he installs that over it again, so tell him
the moment it is installed, keep it short (forty minutes this time), and tell him the moment he can take the phone
back. `dev/briefs/ROUND-31.md` has the `devicectl` commands: build, install, launch with an environment and
arguments and the console to a file, the lock state, and Settings launched to put the app in the background, so
the whole run needs him only to unlock the phone once.
**A phone that is locked cannot be launched into**: check `devicectl device info lockState` first and ask him
before building, not after installing.
**A second device was the whole difference for the push.** Three rounds of "no push reached a Debug build" were one
missing call on the Mac and one Mac. When a thing cannot be shown with what is on the desk, say what it needs and
ask for it, as soon as that is known.
**A timer with a threshold can hide the total**: the first main-thread timer spoke only of a slow write and said
nothing of 5,005 records written 200 at a time. Report what adds up, not only what spikes.
**77 worktrees held 113 GB.** Every branch was merged and every tree clean. Agent worktrees are removed when their
branch is merged; the older sessions' need George's word (he has now been asked with the number in front of him).

Lessons from round 28 (the Theme menu put right; HITList's own sync engine begun: a design, a contract in code,
five sessions, then four agents):
**"Position him properly" means move the sprite.** Round 27's session answered "Quill is misplaced" by drawing a
frame bent round the box; George: "I simply wanted you to position Quill properly, not change his Theme menu
sprite". A brief for a placement says in those words that no drawing changes, and its test pins the frame's rows.
**A picture of a screen he has not seen reads as a change**: the hand-over showed the Mac's Theme page (creatures
at the iPhone's size on bigger boxes, as always) and he asked why they had got so small. Say which platform a
picture is, and look at each platform's version of a screen before sending either.
**For a system that must not lose data, the first wave's job is to prove the design wrong.** The supervisor wrote
the design, the contract (types and protocols, compiled, on master) and the merge rules before any session
started, then gave one session nothing to do but prove them (95 tests, 21,700 generated cases: six holes), one a
pretend iCloud with a rig and invariants (it found the design losing labels, and a ledger outliving its
bookmark), one a probe against the real service (it found the mirror importing the engine's records), one the
SwiftData side (it found the main context never takes in another context's save). Nine corrections to the design
in ninety minutes, each from evidence, each written into `dev/SYNC-ENGINE.md` and pushed within minutes so the
others could read it. Build the instruments in the first wave and the product in the second.
**A contract in code beats a contract in words**: sessions that never spoke built parts that compiled together at
the first merge. Its owner must answer findings in minutes, or everyone works round a flaw differently.
**Sessions start only on George's own turn.** A turn begun by a background task or another session's message
cannot start one (the app refuses, rightly). The second wave ran as agents of this session instead (the Agent
tool: its own worktree each, Opus 5.5 at the brief's effort, a self-contained prompt that names the brief): they
commit on their worktree's branch and report where it is; `SendMessage` to an agent's id reaches it at its next
tool round and it can write to "main"; give them a file in the notes folder to append findings to as well.
**Stopping a session to hand it a note has a price**: a queued message waits for the session's turn to end, and
`stop_session` delivers it at once, but a session stopped in the middle of a run against iCloud then had its
permission check refuse to run it again ("the user stopped it"). Stop a session only between commands that do
not matter, never during a probe; otherwise let the note wait.
**A probe against CloudKit Development leaves its record types in Development's schema**, and `release.sh`'s plain
diff then refused every release. The check now compares only the record types a release syncs through. Until
Development is reset, nobody presses Deploy Schema Changes for the tasks' container: a deploy carries everything.
**Reports saved as files are the next wave's interfaces** (`NNN-…/REPORT.md` with signatures in a code block).

Lessons from round 27 (six sessions in an hour, the supervisor's own sync work beside them):
**a fingerprint in the log settled what a week of guessing had not.** The log names a record by a short hash that
is the same on every device and in both CloudKit environments; a Debug run against Development showed one of
George's three stranded records there, hash and October timestamps alike, which said where they came from (Debug
builds on the real store in the app's first days). Read old logs beside new ones before theorising. **Test what the
engine already does before designing a repair**: a task made with sync off was sent by the mirror at the next
synced launch, so that was never the cause, and the planned automatic re-send (written, tested, removed within the
hour) would have acted on a guess. **A state that can't be made on purpose needs a harmless stand-in**:
`-syncCheckHide N` reads iCloud as if it lacked N records, which showed the bolt, the words, the two minutes and
Check iCloud… end to end on CloudKit Development with nothing damaged. **The supervisor can do one piece itself
while six sessions run**, if its files are its own and it merges as each session ends; an integration checkout
(`git worktree add -b integ-27 build.noindex/integ27 master`) merged the unfinished tips early and built them
together, so no conflict was a surprise. **The clock runs slower than it feels**: twenty minutes of work felt like
fifty; run `date` before writing a time into a brief (the sessions' clocks were set half an hour late, then moved).
**Session notes do not arrive while the supervisor's own turn runs**: read `list_sessions {"linked": true}` on a
background `sleep`, and look in the notes folder, where sheets appear minutes before any message. **A new row on a
measured screen is a decision** (the Calendar page made Settings' first screen 48 pt too tall; each session passed
alone): say in the brief which rule wins, and expect the test that pins the old rule to fail only in the merged
run. **A UI test that passes on the session's iPhone 17 can fail on an iPhone 16 or a busy Mac**: rerun on a quiet
machine before judging. **The simulator tool needs George's yes per device**: without it, `simctl` launches and
screenshots plus XCUITest do the same work. **A system alert over the test window stops the click driver** (it
refuses, rightly): click a row it doesn't cover, never the alert, and tell George it is there. And again: **a `cd`
inside a compound command moves this session's directory** (twice this round); use `git -C` and subshells.

Lessons that cost time: sessions sometimes leave a Debug Mac app running or a spare simulator
("HITList-33"); check `pgrep -x HITList` and `xcrun simctl list devices` and tell George. A session that
stops early with coherent commits is finished best by you on master. A brief that says "touch only these
files" is obeyed; one that does not produces merge conflicts.

## 5. Brief ownership map (where things live)

- Quick add: `HITListCore/.../QuickAddParser.swift` (+ `+Disabled.swift`, `+Reminders.swift` = reminders said in
  words and the hour rule's cues), `+SpokenTimes.swift` = hours and counts said in words, swapped for their digits before the words are read (round 38;
  its header states the whole rule), `DateExpression.swift`, `RecurrenceRule.swift`, `ReminderSuggestions.swift` (the
  rows of the "!" list, how typing narrows them, which word the caret is in), `SpokenTask.swift` (a dictated line
  from Siri or the ring: "Task, …"); `HITList/Views/Popouts/ReminderList.swift` (the list itself),
  `HITList/Views/Popouts/QuickAddPopout.swift` (card), `QuickAddDraft.swift`
  (draft + sticky store), `QuickAddContext.swift`, `TokenHighlightField.swift` (highlights and tap targets),
  `QuickAddEntry.swift` (the "+" buttons), `PopoutHost.swift` (iPhone card placement, Discard bubble,
  toasts, sheets), `PopoutController.swift`.
- Task editor: `Views/Popouts/TaskPopout.swift` + `Views/Popouts/Editor/*` (cards, checklist, line field).
- Lists: `TaskListView.swift`, `Inbox/`, `Upcoming/`, `Tabs/` (iPhone shell: `MobileShell`, `MobileTabBar`,
  `BrowseView`, `FlipboardButton` = the button at the top left, `TabCard` = the Flipboard behind Today's button, `ScreenMenu` = the top-right controls (the page's own and Settings, on every
  device; `PillGlyph.spacing` is the one number, and 52 pt is as close as the system's toolbar group goes), `PillGlyph` = each control's symbol with its alignment widened so
  the system's own group is one size everywhere), `TaskRow.swift` (the row, `taskRowSwipes`), `ListChrome.swift` (`ListMetrics`),
  `TaskTable/` (the Mac's lists: a table of our own since round 45; the iPhone's and iPad's are the system's),
  `Popouts/Pickers/` (the date menu, everywhere a date is picked: `DatePickerCard`, `DateMenuRows`, and `PickerSheet` for the iPhone),
  `Flipboard/`, `SidebarView.swift` + `ContentView.swift` (Mac).
- Sync: `Services/Sync/*` (`SyncSessionGate` = the mirror has fetched this session, `SyncRecordCheck` = the records
  were found the same, `SyncSteadiness`, `SyncWatchdog`, `SyncLog`, `SyncEnvironment`, `SyncAppDelegate`,
  `SyncRecovery`, `SyncStoreGuard`; `SyncAudit` (`compare` for the bolt, `run` for Check iCloud…), `ICloudZoneReader`,
  `SyncComparison`, `StoreInventory`), `CloudSyncMonitor.swift`, `ModelContainerFactory.swift`, `Deduplicator.swift`.
  `ROUND-26.md` says what was taken out and why, `ROUND-27.md` what came back and how.
- Flipboard's rules: `Views/Flipboard/FlipboardRules.swift` (a switch: sides, flips, charging, captions),
  `SwitchboardRules.swift` (boards; `move`, `land`, `takeOffClock`, `update`), `SwitchDraft.swift` and
  `SwitchboardDraft.swift` (the cards as values), core `FlipboardSwitch` and `SwitchboardSchedule` (the board's
  clock, and `resets`: which switches keep it). `dev/briefs/ROUND-30.md` says how a board's reset became a default.
- Claude (briefs 43, 200, 216, round 42): the relay's `connector.js` and `test/connector.sh`; core `ConnectorProtocol`, `ClaudeTools`,
  `ClaudeTaskFields`, `ClaudeListFields`, `ClaudeDates`, `ClaudeAnswer`, `ClaudeAccess`; app `Services/Claude/` (`ClaudeAccountConnector` = the
  socket, the wake-up, the copy; `ClaudeToolHandler` and its `+` files = the tools; `ClaudeConnector` = the Mac's own door for Claude Desktop
  and Claude Code; `ClaudeAsk` = the Ask HITList shortcut) and `Views/Settings/ClaudeAccountGroups`, `ClaudeSettingsSection`.
  `scripts/connector-e2e.sh` runs the relay, HITList and a pretend Claude together.
- The Stream ring (round 36; hardened in round 37): `relay/stream-inbox/` is George's own relay on Cloudflare
  (`worker.js` = one Worker with one SQLite Durable Object: Stream's signed webhook, the poll of Stream's MCP, claims
  and acks, wake-up pushes; `setup.sh` = his to run, it deploys; `test.sh` and `test/` = everything proved on this
  Mac against a pretend Stream and a pretend Apple; `README.md`). In the app: `HITList/Services/Inbox/`
  (`StreamInbox` = claims, reads each capture as quick add does as of when it was said, saves, acks;
  `StreamInboxClient`; `StreamInboxStore` = its settings and the key in the Keychain, named for the store),
  `Views/Settings/StreamRingSettingsSection.swift` (listed only where in use: `StreamRingListing`), core
  `InboxProtocol.swift` and `InboxLink.swift`, the push token and the wake-up's route in `SyncAppDelegate`, and
  `NotificationPlan.Arrival` (a late capture's reminder).
- HITList's own sync engine (rounds 28 to 35; live for George's own devices in iCloud's Production side since
  0.9.16, on any other device only once the app has moved it; its own container since round 30; design
  `dev/SYNC-ENGINE.md`, what the review of round 29 changed and why in `dev/briefs/ROUND-29.md`): core
  `HITListCore/Sources/HITListCore/Sync/` (the contract: `SyncRecord`, `SyncSchema`, `SyncTransport`, `SyncStorage`,
  `SyncMemory`; `RecordMerge` = how one record is settled; `SyncCore*.swift` = the brain; `SyncStatus`, `SyncHost`;
  `Testing/` = `FakeCloud`, `FakeTransport`, `SyncSimulation`, `SyncInvariants`, compiled into Debug builds only,
  as `SyncMemory` is), app `Services/SyncEngine/`
  (`SwiftDataSyncStore`, `SyncRecordMapping`, `SyncLedgerStore`, `SyncSaveHints` = the observer of every save,
  `SyncDeletionLog` = each deletion taken down before its save commits, `CloudKitTransport`,
  `CloudRecordCodec`, `SyncTransportProbe`, `SyncEngine*.swift` = the facade, the switch, the host, the move, the
  pretend run; `SyncEngineBoard` = what the bolt's side reads), `Views/Settings/SyncEngineSettings.swift`, and the
  engine's branch in `CloudSyncMonitor` and `SyncState.engine`. A model that gains a stored property must gain a
  field in `SyncSchema` (a test fails until it does).
- Calendar: `Services/Calendar/*` (the source protocol, EventKit, the demo, `CalendarAdds`), `Views/Calendar/*` (rows,
  the event's card, Add to Calendar's toast, the settings page, the tip), core `CalendarDay`.
- Import: core `Todoist*.swift` (files: `TodoistReader`, `TodoistMapping`, `TodoistDates`; the account, round 38:
  `TodoistAccount` = the sync answer read leniently, `TodoistDue`, `TodoistAccountMapping`, `TodoistFilterTranslation`,
  `TodoistColors`, `TodoistPreviewWords`), `Services/Import/*` (ZIP, `TodoistAPIClient`, importer, receipts as a list,
  `TodoistImportLedger` = Todoist id to HITList id, `TodoistImportBackup`), `Views/Import/*` (the token's card, the
  preview); the rows are in `DataSettingsGroups.swift`. `ROUND-38.md` and the notes folder's `round-38/187/` hold the
  two reviewers' three readings.
- The Mac's update dot (round 38): `Services/Update/*` (`AppUpdate` and its rules, the fetch, the watch of the
  bundle, `OpenInlineCards`), `Views/Update/*`, the dot on `SidebarSettingsButton`, the row in About;
  `scripts/release.sh` writes `docs/version.json`.
- Model: `Models/Models.swift`, `SchemaVersions.swift`, frozen `SchemaV1Models.swift`, `SchemaV2Models.swift`.
- Settings: `SettingsView.swift`, `Views/Settings/*` (+ `Mac/`), `WhatsNew.swift`, `Support/Preferences.swift`.
- Design system: `Support/DesignSystem/*` (`HITTokens.swift` = fonts/spacing/colours; README).
- Companions: `Support/Companions/*` (the engine: `CompanionCharacter` holds frames, modes and inks, with snow's
  `s b c` and water's `p h u` the same in every theme, `glow:` for inks that give light (only Glim's lantern since
  round 25), `Frame(fade:, light:)`, a see-through body thinning down its rows; `CompanionDirector`,
  `CompanionSchedule`, `CompanionClock`, `CompanionCheers` = what each plays when a task is completed),
  `Support/Companions/Characters/*.swift` (one file a creature), `Views/Companions/*` (`CompanionSprite` draws,
  `CompanionPerch` seats), `Views/Settings/ThemeCompanion.swift` (the swatches' seats: `onCard`, `alongTop`,
  `peeking`, `asleepOnDot`, `onTop`, `onFloor`, `overCorner`, `inAir`, `onFloorRight`). Graphite's creature is
  Flint (`Characters/Flint.swift`; Gargle until round 25).
- Delight: `Support/Delight/*` (sounds, haptics `TapHaptic`), `Views/Delight/*` (completion motion, toast).
- Notifications: `Services/NotificationScheduler.swift`, `Services/Notifications/*`.
- Nobody but the supervisor: `scripts/`, `dev/briefs/`, `CHANGELOG.md`, `WhatsNew.swift`, `project.yml`
  (sessions may add files to it), `dev/ROADMAP.md`, this file.

## 6. Releases and notes

- **Each release bumps the version by 0.0.1** (George, 2026-11-10, after 0.9.0 (21): "we should still bump numbers for
  versions by 0.0.1 just for our own visual clarity"; builds 20 and 21 sharing 0.9.0 was a one-off). So 0.9.1 next:
  `scripts/release.sh --version 0.9.1 --quick`, then `git push origin master --tags`. The friends are internal
  testers and get every build at once. The public-link (external) group's first build of each new version still goes
  through Beta App Review; nobody waits for it. Do not jump the minor or major number unless George asks.
- **`scripts/release.sh` writes `docs/version.json`** (round 38) in the release's own commit, after a real upload:
  the version, the build and the time, which the Mac's update dot reads from the project's site once George has
  pushed. Nothing else publishes it; a release that is not pushed lights no dot. Since round 39 it is written
  only when the Mac's build was among the uploads (an iPhone-only release used to announce itself to every Mac).
  **The push is the announcement: he pushes once App Store Connect → TestFlight shows the macOS build as Ready to
  Test** (a good upload can still fail Apple's processing, and every Mac that checks that day would show a dot for
  a build nobody can install). **To withdraw a release**: put `docs/version.json` back to the build before
  (`git checkout <the release before's tag> -- docs/version.json`), commit, push; a Mac that already heard keeps
  its dot until its next day's check. Say both in the hand-over's release steps.
- **`release.sh` checks that Xcode can sign for the App Store before anything slow** (since 1.0.1): it exports the last run's iPhone archive once more, to
  nowhere. Xcode drops George's developer account when a build starts while the keychain is locked, as right after the Mac wakes from hibernation (2026-12-27,
  18:30, after the round's own load had drained the Mac); only George can sign in again (Xcode → Settings… → Accounts).
- **`release.sh` builds both archives at once** (round 44), each from an empty folder of its own (in `build.noindex/archive-build`), and stops when the iPhone
  app carries no Siri phrase data (`Metadata.appintents/nlu`, round 39): an incremental build after any Swift edit leaves it
  out (Xcode's doing), and Siri then knows none of the app's phrases. Any build put on George's phone to try Siri is built
  from a clean derived-data folder for the same reason. Prove the package before a hand-over with
  `scripts/release.sh --no-upload --no-bump --skip-tests --skip-schema-check` (both platforms, nothing uploaded).
- **How long a release takes** is said after each step and listed at its end. An archive that stops with no error of the compiler's while the other
  is being built is made once more, alone: if the end of a run says so, look why.
- **A build-only release** (two builds of one version, as 0.9.0 (20) and (21)) is still possible with
  `scripts/release.sh --quick`: it needs a `## X.Y.Z (N)` section in `CHANGELOG.md` (unstamped; the script stamps the
  date), an `Entry(version:build:items:)` in `WhatsNew.swift` and the pin `current.label == "X.Y.Z (N)"`; the
  preflight fails when the running build is newer than the newest entry (`WhatsNew.isBehind`).
- Versions: `## X.Y.Z` section in `CHANGELOG.md` (unreleased sections have no stamp; the release script
  stamps "— build N, date"), an `Entry(version: "X.Y.Z")` at the top of `WhatsNew.swift`, and the pin in
  `SettingsTests` (`XCTAssertEqual(current.version, "X.Y.Z", "this round's list")`). All three or the
  preflight fails.
- **Frozen once released.** George releases between rounds. Before touching the notes run
  `git log --oneline -5` and look for a "Release X.Y.Z (N)" commit: that version's section and entry are
  frozen; new work goes under the next version. Getting this wrong twice is why this rule exists.
- The command George runs (from the HITList folder):
  `scripts/release.sh --version X.Y.Z --quick` then `git push origin master --tags`. `--quick` runs
  core + Mac tests as preflight (you ran iOS already). The script checks CloudKit schema drift first,
  bumps the build, regenerates, tests, archives and uploads both platforms, commits "Release X.Y.Z (N)"
  and tags. A run that stops before the upload, by whatever failed or by Ctrl-C, says where and takes the bump back by itself (round 44), so it
  can be started again. Only one that was killed outright (the Mac went down) can't: `git checkout -- project.yml HITList.xcodeproj
  HITList/Info.plist`. After an upload the number is used up: if the second upload fails, the tree stays changed on purpose.
- **Schema deploy.** If any model changed, or a Debug run exercised a field Production lacks, George must
  first open the CloudKit Console → iCloud.com.trammells.hitlist → Development → Deploy Schema Changes… →
  Deploy to Production. Say so in bold in the hand-over message. The script refuses to upload while the
  environments differ.
  **Two containers since 0.7.1:** `iCloud.com.trammells.hitlist` (tasks) and `iCloud.com.trammells.hitlist.shared`
  (Shared Tasks, its record types reach Development through `-sharedTasksSchemaPush YES` runs). Each is deployed on its
  own in the console: pick the container in the menu at the top first. `release.sh` checks both; 0.7.0's release
  stopped because only the first had been deployed. **A third since round 30:** `iCloud.com.trammells.hitlist.sync`,
  the sync engine's own, opened by every build from 0.9.14 (`release.sh`'s `SYNC_ENGINE_LIVE` is 1). Its
  Production schema is the file `dev/cloudkit/sync-engine.ckdb` (63 fields); `release.sh` compares fields only,
  not grants or indexes (making the `HLRollout` record by a Console name relies on that type's `recordName` index
  in Production, and any signed-in person may create one until George narrows the type's CREATE role).
  The tasks' container's Development still holds round 28's `HL` types: **no Deploy Schema Changes there until
  George has reset it.** Check any of them yourself, read-only:
  `xcrun cktool export-schema --team-id UC8N98H3RT --container-id <container> --environment production --output-file x.ckdb`.
- TestFlight: George's own devices get builds at once, and so do the friends since 2026-11-10: they are internal
  testers (App Store Connect users on George's team, limited to HITList), with no Beta App Review. They may also still be
  in the public-link external group, which is harmless. For external testers the first build of each version goes
  through Beta App Review (up to a day), needs App Store Connect's Test Information filled
  in (description, feedback email, a privacy policy URL), and "Sign-in required" stays unchecked while the
  app has no login of its own. The group's "Test iPhone and iPad apps on Macs with Apple silicon" setting stays
  off: with it on, TestFlight on a Mac offers the iPad build beside the Mac app, and the first friend on a Mac
  installed that one (2026-11-06). The iOS build opts out of Macs since 0.7.2 (`SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD:
  NO`); a "check on the Mac" always means the macOS build.

## 7. Decisions George has made (do not re-ask)

Theme dark only. No light mode, no right sidebar, no collaboration, comments or boards. Quick-add times
are 24-hour unless am/pm is typed ("tom 13" = 13:00; "tom 4" = 04:00, kept on purpose). Monthly repeats
keep their original day; a repeating task typed after its time starts at the next occurrence; repeat
rules store their time of day. `tom` stays a shortcut; tapping a highlight disables that token; highlights
are rounded like buttons. No fast-tap undo: undo only via the toast or the Completed list. "Sticky drafts"
means only that an open card with text survives app switches and a kill (one card per list, cleared on
close), never a reopenable draft system; tapping away asks Discard whenever the card has any content. A
popout on a task deleted elsewhere closes itself. Sub-tasks are one level, a checklist: never rows of
their own, no date/priority/labels of their own, completing the parent completes them, completing the last
one does not complete the parent. "next mon" on a Sunday means tomorrow. Completion: one staccato haptic
(rigid impact), toast is one big button beside the "+" on iPhone. The Mac window hides on close and comes
back on Dock click or ⌘Tab. iPhone list titles 16 pt with −0.3 tracking, card title 19 pt, Mac rows 15 pt
(14 was too small). The iPhone keeps a four-tab shell with the "+" oval above the tab bar; the Mac keeps
the sidebar; settings open in-window on the Mac (`MacSettingsPage`), as a sheet on iPhone.
From 2026-11-04/05: tabs Inbox · Today · Upcoming · Flipboard, Browse behind the top-right magnifying glass and
Settings behind Browse's gear; the profile sits top-left (Mac sidebar, iPhone Browse); no login system ever (the
Apple account is the identity, profiles serve Shared Tasks); the Claude integration is off and hidden by default,
its privacy choices shown only once switched on; "Delight" is called "Extras"; a quick-add highlight goes away by a
click/tap or by Backspace right after it; "!" reminders light up only once complete (after a space); `!15m` = 15
minutes from now, `!15mb` = before the due time; a Discard question sits inside the card it concerns; overridden
quick-add phrases stay in the title as plain text; the Mac board always opens on today. From 0.7.1: no Mac button
hands you off to Mail (copy the address and say so); the bolt's lightning strike is a rare "you're good to go" (launch,
back after a minute away, recovered after a minute of trouble), never a per-sync animation. Follow Apple's HIG
(`dev/briefs/HIG-NOTES.md`); George's explicit choices win where they differ (pointing hand over highlights).
From 2026-11-07 (after 0.8.0): a screen's name appears once, as its title; iPhone titles are large and never
buttons; beside the magnifying glass a list has one control, the view options; the Inbox sorts by Priority (flat,
priority then date) by default, Group ("Ungrouped" last) and Date are the other sorts, Today by Priority or Group;
saved filters live in Browse's search field on iPhone, the Inbox has no filter control; one section-header style; Groups
first in Browse, above Shared Tasks; switching tabs returns the other tab to its first screen; shared tasks are rows in
your lists, the Shared Tasks screen is for the lists themselves.
From 2026-11-08 (round 15, superseding the last clause): shared tasks are one forced Group, Shared Tasks, last in every
list of Groups; a shared task looks like yours with the people's pictures where labels go and opens in the same editor;
Sharing… sits in that Group's view options. The editor's title reads quick-add phrases typed in it (words already in
the title stay plain). Every accent-filled control (the "+", Confirm) has the theme's dark `onAccent` glyph, the same
in a background window; the Mac toolbar's "+" is one capsule. The Mac sidebar from the top: profile, Search (⌘F),
Inbox …; Groups (Shared Tasks last), Filters, Labels; a filter's query in the toolbar reads "Search: …". Rows: Inter
14/12 on the Mac, drawn without font smoothing, 17/13 on every iPhone. Tips never push the layout and close on a tap
anywhere on them. The bolt has two styles in Extras (Slam by default) under the same rare gate. Adding or editing a
Flipboard switch is a small card, never a sheet; every switch tile on a screen is the same size.
From 2026-11-10 (round 16): the version stays 0.9.0 until George says otherwise; each release is a new build of it.
Switches are routines first: by default a switch never appears as a task anywhere (this replaces round 13's "a red one
is in Today"); "Overdue becomes task", on a switch or on its Switchboard, opts it in from the moment it is due.
Switchboards group switches, Daily or Weekly, each with a reset time (04:00 for a new one; loose switches keep
midnight); a switch belongs to at most one, and existing switches stay loose. A switch's time is when the step is due
and reminds then. The Flipboard is a calm status check, not a second to-do list. The bolt's twirl is a spin about the
vertical axis (edge-on on the way round); the slam is kept as it is. On the Mac, anything the system decides by macOS
version or by which view holds the keyboard is drawn or pinned by us (the sidebar's rows and selection, the toolbar's
band, pill and toggle); nothing takes the keyboard at launch. The four Switchboard choices were the supervisor's
(George: "work freely"), so George may still reverse them: see `dev/briefs/ROUND-16.md`.
From 2026-11-10 (round 17): each release bumps the version by 0.0.1. Widgets read a snapshot the app writes into the
App Group; an extension never opens the store. Calendar events are read-only, on the device and off by default.
Companions (pixel creatures in quiet corners) are original characters only: nothing that is, or could be mistaken
for, a character someone else owns ships in the app or sits in the repository (the supervisor's call, as with the
Claude logo in round 12; a user's own sprite on their own device is the roadmap's answer). `dev/ROADMAP.md` is the
supervisor's file; sessions do not add rows.
From 2026-11-11 (round 18): data resilience over speed ("slow is fine, wrong is not"): a task checked on a widget
stays there, checked, until its completion has reached iCloud. Whatever moves by itself is rare: a companion is
still by default, makes a small gesture now and then, and its flourish is something you might miss for a day; a tap
may play it, with a long refresh. One companion per colour theme, never two on a screen; on the Mac it lives on the
search field, on iPhone and iPad by the "+"; asleep at night, dressed for the weather; no points or unlocks, ever.

From 2026-11-11 (round 19): a companion comes alive now and then, a few seconds of a routine of its own every
several minutes (as a game character does when left alone), between long stillness; the weather shows on the
creature (a drip, a shake-off, snow that piles up, tired in the heat) and never as effects in the air around it;
Weather is on by default and the location is asked once, at first launch; every theme has a companion of its own
(Nod, Smudge, Quill, Tuck, Hush, Glim, Mallow, Posy; Pip retired), each on its theme's swatch in Settings; Settings
is one short screen with Appearance second and a page per topic. Overnight review and hardening is welcome when
George's usage allows it. The supervisor's own choices that night, which George may reverse: the location question
speaks of the companion's local time (tasks follow the device's zone; a guessed zone must never move a due time);
a stored day is rewritten only when the device can vouch for it; the second row of swatches sits low so the
iPhone's first screen fits.

From 2026-11-11 (round 20, after 0.9.3): **a companion idles.** George watched one for a minute, saw nothing move
and called them dead: a small gesture or a little loop of two to four moves every 6 to 36 seconds of showing time,
the first within a few seconds of coming on screen, breathing at the same pace asleep; the longer routines every few
minutes and the flourish stay rare. (This replaces round 18's "still by default" and round 19's long stillness.) A
companion must be cute, by George's eye: Hush is the standard (one soft shape, large eyes with a glint; "soulless" is
his word for eyes without one), and it must sit on the "+", never float above it or lie on its face. Rosé has a
mushroom (Button), Mocha a see-through ghost named Phase, Graphite a gargoyle pup (Gargle); Posy, Mallow and Smudge
retired. (Round 20's rule, "the bolt is filled only while a sync was confirmed in the last 30 seconds of real
time", with the app asking iCloud every 15 s to keep it, was retired in round 26: see the end of this section.)
The Mac's toolbar "…" is the Settings button. Quick add leaves
"starting" out of a title and reads several weekdays as a weekly repeat. The Add a Switch toggle reads "Become a
task when Overdue". About findings lists: George answers the few he cares about and expects the obvious ones done
without asking ("if they really don't [have obvious answers] ask me directly in the chat"). When asked for files he
saves them into the project folder and may say nothing in chat: look there. The supervisor's own choices that round,
which George may reverse: the bolt's pace (15 s) and its red after two minutes apart; Check iCloud… repairs nothing by
itself; day headers read "Nov 11 · Today · Wednesday"; the repeat menu keeps its seven choices before Custom…; the
guide is a row in Browse, not a "?" beside the gear; Gargle rather than a redrawn Smudge.

From 2026-11-12 (round 21, after 0.9.4): **a companion's moves and its seat are that creature's own.** No idle
because a creature happens to have the limb for it ("don't be lazy and just have every creature with feet swing
their feet"): Nod is sleepy, Quill is a cat, Tuck is slow, Hush listens, Glim tends a lantern, Phase is sudden,
Button is a mushroom (it stands on top, bobs, puffs, rolls, lets go of spores), Gargle is a stone pup (he perches,
his tail behind the bar, and plays statue). Hush and Nod still hang down over the front; a creature may be in front
of or behind what it sits on ("great, but no need to overdo it"). Each creature's name is shown under its theme in
Settings. On the iPhone Duo George gave leave to move and reorganise ("having the confidence to move/reorganize
certain buttons or features"), and lighter testing per device ("don't feel the need to rerun rigorous tests for
every version unless required") beside "ensure this is a solid build". "Create build 0.9.5 when ready" was read as
every round before it: the build is prepared and proven, and George runs the release. The supervisor's own choices
that round, which George may reverse: on the Duo's outer display a screen's controls sit beside its title and the
title no longer scrolls away; the island hides while typing and its labels do not grow with the text size; a
crowded row's labels shorten to "@first +N" before its Group moves to a line of its own (on every iPhone); picker
cards open above or below their chip by the room; the editor opens at full height on a short screen; "Pick a
Group" in Review Inbox; search in the sidebar and one gear on the open Duo; a companion on top of the Duo's tab
island; Gargle's face toward you with the profile as his statue; Button's face in the cap's own rose; the first
screen of Settings has its groups 20 pt apart to make room for the creatures' names.

From 2026-11-12 (round 22, on 0.9.5's pictures, which George did not release: "I haven't deployed 0.9.5 as I'm not
quite satisfied with it yet"): **Button is 0.9.4's** ("completely revert … I actually kind of liked his
creepy-but-slightly-endearing big-eyed smile and rosy cheeks. His sleeping sprite was also great"). The large black
eye with a glint is his alone ("they fit best on the mushroom"); every other creature has eyes of its own. Phase is
a cloth ghost (George pointed at a character someone else owns "to be inspired by"; ours stays original), never
"behind" the button, and rain and snow leave it be. Gargle is "a bit more of a dragon with a different eye and mouth
style"; his night sprite and his side-on poses are liked. Hush and Quill get small improvements only. Snow is
"powdery, pixelated fallen snow" with "some blue hues", never a hat. Glim hides his tail from rain and snow. Text
right next to a border "looks lazy and unprofessional". The supervisor's own choices that round, which George may
reverse: Button stands on the bar and no boot of his moves (the plain 0.9.4 file is the other reading of "completely
revert"); Phase's iris in its own mauve; Quill's eyes in his theme's colour; quick add's chips wrap onto more lines,
on the Mac too; "Later…" and no note about notifications in the reminder card's narrow layout; the Mac's date card
344 pt wide; a row's Group ends where its section header does (12 pt further right); "Pick a Group" on two lines on
the Duo's narrower tiles; the words of the switch card's quick choices a few per cent narrower on a narrow card.

From 2026-11-12 (round 23, on 0.9.6, which George released that morning): **keep what he has seen.** "Hush is
actually the perfect example of a good rework; you kept his vibe without changing much, just slight improvements to
coloration and design. Keep the new Hush": Hush is 0.9.6's, every frame. Glim is 0.9.5's drawing ("scrap him
entirely … so much worse") with "largely imperceptible" touches. Quill keeps 0.9.6's tabby with 0.9.5's "derpy
cat-mouse" face ("no major redesigns, only slight changes if anything"). Gargle's night sprite, a side-on profile,
is the one he adores; awake he is that sprite with his eye open ("a tad too big and not cute enough" of the larger
head). Tuck's eyes "droop down far at night" and he never smiles asleep ("that's creepy"). Phase is "a wavy body
that almost looks like a floating sheet", with no hands and no horn. "Snow and rain need to be slightly more
obvious": each creature does something about the weather that reads at a glance (Nod holds an umbrella up, Gargle
hides under a wing, Button pulls his cap down). The supervisor's own choices that round, which George may reverse:
Tuck asleep has his eyes hanging at cheek level as shut grey balls on folded stalks, with no mouth (two alternates
were shown); Phase's eyes are dark holes (glowing ovals are one line in its workshop); Gargle's eye has a warm
glint under its light; Nod's umbrella is drawn over the top-left of his cap; Glim's touches are the nine-pixel "B";
while a creature holds its umbrella or its cap a few idles do not play.

From 2026-11-12 (round 24, on 0.9.7, which he did not release): **rain is water, on the creature and at its feet.**
"The rain is both not blue enough to be clear that it's rain and also many of the characters don't even get rain on
them to begin with. During rain, they should have little droplets bead off of them every once in a while, and have
some droplets stick around or tiny puddles pool around their feet": three water inks (`p` `h` `u`), the same blues
in every theme. "Glim: done." "Hush: done for now." "Button: done for now", standing on the floor of his swatch in
Settings "for variety's sake". "Gargle: much better. Can be largely left alone", and recognisable under deep snow.
Phase is "a cool, slightly-transparent ghost creature": see-through, opacity "shifting" in his moves, "tiny
adjustments to his body (not his face!)", "I really do like him so don't ruin him", one mound of snow, eyes that
glow; "Can you also make Glim's tail glow": yes, the engine draws real light. Tuck asleep must look "relaxed … his
eyes slightly bowed apart" (0.9.7's hanging eyes were "extremely depressed"), and in the rain sits "in a little
puddle" with "water pool[ed] up in his pot". Quill has 0.9.6's face ("a tad more friendly … but be careful"). Nod:
"I love his character and he's essentially done apart from his eyes"; **no creature has a single pixel for an open
eye** ("an art style where none of the characters have just single-pixel dots for eyes"); his rain is 0.9.6's
canopy, held ("the new umbrella in 0.9.7 is terrible"). The Flipboard: "Switchboards should grow/scroll
horizontally, not vertically", the Add switch outline "at the right end of each Switchboard scroll", the ungrouped
switches two across at the top and "collapsible", "some kind of mild background UI" per board that shows "at all
times when the board is fully green/which switches in the order are red … small red and green dots in a row", with
"a backup UI plan" for many switches. The supervisor's own choices that round, which George may reverse: Nod's
handle is four pixels with his hand on its end (without it: one line in `123-quill-nod/workshop/nbuild.py`); Tuck
asleep keeps his daytime head with his shut eyes one row lower (the alternate shown was a taller V); Quill's three
friendlier pixels; Phase's tail thins to a wisp, his crown is 72% there and his hem a quarter, the halo is a pixel
wide; water is #4CA6FF, #DDF1FF and #1F6FE0; a row's tiles are narrower than the ungrouped grid's so that a part of
the next shows (two whole and a fifth on an iPhone 16), which sets aside his 2026-11-08 "all switches should be
the same width" between the grid and the rows (one height everywhere, one width in each); the switch card opens
under a row on the Mac and iPad; the loose switches' header says "Ungrouped"; five idles each that Nod and Quill do
not play in the rain.

From 2026-11-12 (round 25, on 0.9.8, which he did not release): **a typed phrase must work on a task that already
holds what it leans on.** "When editing a task, typing !0mb wouldn't register a reminder even though that task
already had a time … they must also work when editing a task that already has a time associated with it. This same
edge case could cause issues with other interactions as well; please scan for and fix any problems." **Gargle is
gone**: "he's the only creature that doesn't fit the theme. He needs to have more cartoonish eyes and appearance
(not necessarily sillier, just less real), and perhaps make him a Gryffin or something more fantastical instead of
a straight dragon … (Also, please rename him; Gargle is a bad name)". **Phase's eyes are black**: "Please put
Phase's black eyes back! The new white eyes you added for him ruin his entire vibe. Please make them majority
black with a white pupil again and have him once again looking down to the right by default/day and also have him
looking at the snow pile with mild concern instead of away from it during deep snow (looking away/up left during
rain is still good). The other opacity and design changes you made for him are great." Nod: "just restore his
0.9.6 canopy. It'll just be a little floating canopy over his head." Tuck: "I just said the smile was weird, not
to remove the mouth entirely! Please put back a little line mouth to show when he's resting. His eyes can also
droop a bit more … I just want him to look at peace." "Hush, Quill, Glim, and Button are all looking good along
with the new weather effects." The theme boxes in Settings: Quill "asleep and almost falling/slumping off the top
right corner"; Tuck "in the bottom left similar to Button, but perhaps center one of them"; Glim "in the bottom
right, having his tail almost hanging over the 'Tokyo Night' text"; Graphite's creature "flying in the middle left
slightly extended outside of his box … definitely not behind his box; only Hush should be hiding like that". The
supervisor's own choices that round, which George may reverse: the name **Flint** (alternates offered: Perch,
Kite); Flint sits three-quarters on with his face to you, eyes a 2 × 2 pupil in a ring of light, a short tail with
a soft tuft, his beak showing asleep; **a reminder-before-due phrase left in a stored title is set at once in the
editor** when the task is given a time there or a task that has one is opened, and leaves the title, with no
Confirm (brief 65's rule that stored words stay text holds for every other phrase); the pills preview a typed
phrase before its space is typed while the highlight still waits for it; **"tonight" is today**,
a day with no hour; "!0mb" and its family mean at the due time; Review Inbox reads only what is typed in the
review; removing a task's date removes its reminder before the due time everywhere; Phase's rain pupil is at the
upper left as he wrote (0.9.7 and 0.9.8 had upper right: one line in `129-phase-eyes/workshop/mine.py`), his glow
is off, his phase ends at a faint crown instead of eyes alone, his worry is the outer top corner of each eye
rounded off; Nod's canopy keeps 0.9.8's water (the dry 0.9.6 still is in `130-nod-tuck/workshop`); Tuck's mouth is
three pixels and his eyes one row lower; **Tuck is centred on his box's floor and Button stays at the left** (the
other way round is two numbers in `ThemeCompanion.seats`); Quill's swatch uses his own `drape` frame, 7 pt past
the corner; Glim's lantern crosses the selection ring's corner when Tokyo Night is selected.

Round 26 (2026-11-13, on 0.9.9, the day after its release; `ROUND-26.md` has his message whole): "HITList is
idling at over 24% CPU usage on my Mac, and it's not even able to sync while doing so. It's been stuck on the hollow
bolt with no error for 5 minutes now, and just says 'Sending 3 changes to iCloud...'" "Did we overcomplicate
something or misimplement something?" "I need you to act like a professional Apple App Developer and write a
robust, lightweight cloud sync foundation for HITList." What that asks for from now on: **sync must cost nothing at
rest and must never say more than is known.** The supervisor's own choices that round, which George may reverse:
**his 30-second rule of round 20 is retired** (it could only be kept by asking iCloud over and over; the bolt is
now hollow from a launch until the mirror's first import, filled after it while nothing fails, and its words name
the last import or export); **the hollow bolt stands still**; **nothing compares this device with iCloud unless he
asks** (Check iCloud…), so a bolt can be filled while old records differ, as his Mac's two filters and a label do;
a minute without the launch's import reads "iCloud isn't answering, HITList will keep trying" rather than an
error; "Last change" names both directions at once; SwiftData's mirror stays the engine (a `CKSyncEngine` rewrite
was weighed and not begun: new record types in Production and a migration of every tester's data need his word).

Round 27 (2026-11-14, on 0.9.10's notes; its release had stopped at Apple's agreement; `ROUND-27.md` has his
message whole): **"the bolt should not be able to be filled while the three records differ; doesn't that defeat the
purpose of the bolt?"** So a filled bolt means the records were compared and found the same (this reverses the
supervisor's round 26 choice, and stands). "I feel like eventually we do need to write our own engine, no?": yes,
`CKSyncEngine`, as a project of its own on his word (proposed in the hand-over). Creatures: "animations do have to
happen more often; we made them too sparse … at least once every like 12 seconds and at most once every 4-7 seconds
with some randomness … It's still okay to have creatures skip most of their idle animations during weather effects
… Perhaps they should also have task completion animations" (this replaces round 20's 6 to 36 seconds in the
default states). Flint: "My friend overall likes Flint though so don't change his actual character too much yet,
just his animations and non-Day sprites." Phase: "looking down left for rain instead". "Please add calendar/GCal
integration" (round 17's "calendar events are read-only" now reads: HITList adds an event only when the person
chooses Add to Calendar, and never changes one afterwards). "Make it clear once somewhere in the intro/title menus
that the app is actually named 'Human-In-The-List' just for fun." "Is there an easy way to allow importing my
tasks from Todoist?" The supervisor's own choices that round, which George may reverse: **nothing is repaired by
itself** when records differ (Check iCloud… offers Send and Remove); a difference is drawn hollow for two minutes
and red after; re-reads only on coming back after half an hour; **when iCloud won't answer the read after two
retries the bolt follows the mirror's word again**; the pace's floor of 4 to 7 s and the half second between
waits; one cheer in six seconds, a sleepy peek asleep, the usual reply in weather, none with Reduce Effects or Low
Power Mode; Flint's wing as a flat roof with his ears under it ("G4") and his glad eyes as arcs; **Calendar is a
page on Settings' first screen, so About sits below the fold on an iPhone** (the other ways: Reduce effects moved
to Extras, or Calendar inside General); Google Calendar through the device's accounts and no Google sign-in in
HITList; an added event is 30 minutes and a copy; the long name at the head of About rather than the first
screen's foot; in the import, sections become labels, sub-tasks with a date of their own become tasks, a task with
the same title in the same Group is skipped, an empty priority is none, and Undo removes imported tasks even if
edited since.

Round 28 (2026-11-15). George's words: Quill's theme-box sprite is not to be changed, only placed ("I simply wanted
you to position Quill properly"); and HITList gets its own sync engine, "professionally built". My choices in it,
which he can reverse (`dev/SYNC-ENGINE.md` section 12 has the ones that are his to make before Production holds a
record: a container of its own, plain or encrypted fields, what sign-out removes, a purge asks, when devices move):
the Mac's theme boxes are the iPhone's times 1.5 (66 pt), creatures with them; a deleted item leaves a marker for
400 days; two devices changing one field keep the later record's value and a tie goes to whoever reached iCloud
first; a deletion and an edit are ordered by time and a tie goes to the deletion; a reference to an item this
device lacks is never cleared; the engine stops and asks when a device holds none of what iCloud holds, or when at
least 10 items that are more than half of it are gone (the app vouches for Undo last import and for a Switchboard
deleted with its switches); a seeded filter is stamped 2001 on the engine so it loses to the person's own copy or
deletion; the editors save only the fields the person changed; released builds stay on the mirror and the switch
is shown only in Debug builds on a side store.

Round 29 (2026-11-15, afternoon). George's words: before releasing 0.9.12, "clean up, ensure that my friends won't
lose data (or instruct them to export it before they do), and fix some crashing bugs", and "finalize and critically
review your new CloudSync engine as if you were a lead Apple developer with a focus on efficient simplicity". My
choices in it, which he can reverse: the engine no longer stops and asks when many items are gone, because it no
longer reads absence as deletion at all (an item not on a device with no deletion taken down comes back from
iCloud; round 28's ten-and-a-half rule, its question and the app's vouch are deleted, superseding that line above);
a released build cannot run the engine whatever a preference says; a deletion made in the instant before the app
is killed, if even its note was not written, brings the item back rather than risk the opposite; an item deleted
before the device and iCloud ever agreed on it is deleted in iCloud too; the app compares everything when it comes
forward (a few thousand rows read off the main thread), not after every fetch. He has been asked about the 72
merged session worktrees (about 105 GB) and, again, about a container of its own for the engine.

Round 30 (2026-11-16). George's words: "Please continue freely on the separate container for the iCloud engine if
you think that's the best approach for a professional and robust (yet not overengineered) iCloud sync setup", and
on the Flipboard: "when you group switches that already exist … they maintain their old timing … it's okay to have
default reset times for a Switchboard but they shouldn't be locked to that reset time." **The container is decided
and registered** (`iCloud.com.trammells.hitlist.sync`; do not re-ask). My choices in the rest, which he can
reverse: which clock a grouped switch keeps is read from its repeat, with nothing new stored (the board's own
cadence resets with the board, every other repeat keeps its own days), so every week on a Weekly board means the
board's week and a rolling week there is "7 days"; a new switch on a board starts on the board's cadence; the card
on a board shows the interval's choices and dial, and says "with Before Bed" only when the switch resets with the
board; a switch on its own days on a board reads and behaves exactly as a loose one (midnight, "Flip to start",
flipped early with the question); changing a board's clock moves only the switches that reset with it; the
engine's records keep their `HL` types in the new container; the Mac registers for pushes when the engine starts.
He did not answer about the 72 merged session worktrees: they are still there, and still his to say.

Round 31 (2026-11-16, evening). George's words: "Please do plan the engine's next steps. You may indeed use my
iPhone for a debug build if you wish; I've connected it via wire to this laptop." **His phone may carry a Debug
build for a test when he has said so for that test** (not a standing permission: ask each time, and say when it is
installed and when he can have it back). The plan is section 14 of the design; my recommendations in it, his to
overrule: plain fields for the first live release; the engine goes live for him alone first, behind a gesture
friends do not see, for a week; then everyone at their first launch after updating; the mirror's code goes only
after that.

Round 32 (2026-11-16, night). George's words: "we don't need encryption right now; this is not something I plan to
put on the App Store, only to share with friends" (**plain fields: decided**); "Remember to always tell me if any
of my friend's data is gonna be wiped if ever so they can export it beforehand" (**a standing rule**, section 3);
"Please work freely and complete the sync engine"; "let's shift into review and hardening mode so we can prepare
for a real launch, but I also won't feel comfortable launching until we have at least a few days of experience
with the new sync system"; "Don't be afraid to make feature changes as well if you notice/think of glaring issues
or objective upgrades during your review, just be sure to make me aware of them"; "using Opus 5.5 subagents as
often as possible"; "continue using my connected iPhone for development as needed" (taken as his word for that
round's tests; still asked for each later round). He ran the reset of the tasks' container's Development side
himself. My choices, his to reverse: the engine goes to his devices through a hidden group (seven taps), not a
visible setting; Apple's engine runs with its own scheduling off; the way back asks which device this is; the
engine's Development side was reset by me (my own test records) and its schema imported from the file, so that
what he deploys is exactly the file; no merge by name on the engine and the editors refuse a used name;
notifications are asked for at the first task with a reminder; a label on tasks asks before it is deleted and
Flipboard's own cannot be; a move to Shared Tasks asks when it would drop something; Import JSON asks before
bringing back what was deleted; Claude needs `clear_description` to erase a description. Left for him: whether a
sign-out should keep the tasks on the device (I recommend it, before everyone moves); the location question at a
first launch (the screens review would move it); the repository is public and holds his address in Send Beta
Feedback and in `dev/` (his to keep or change); the 72 merged session worktrees (still unanswered, not asked
again).

Round 33 (2026-11-18). George's words: "definitely keep tasks on the device after sign-out if possible, and remove
any identifying information from the repository"; of the move, "I'd even rather the update just automatically move
their tasks after we've confirmed the new engine is working. The less technical stuff my friends have to deal with,
the better"; "The tagging options in the 'Add task' popout should be a horizontally scrolling bar, not one that
wraps" (this reverses round 22's wrapping row; the row now fades at an edge instead of cutting a chip); "The
Upcoming page should have a Task-based layout (the current layout) and also a new Week view"; external testers now
use the app and each build takes a while to reach them, so "this next one" must be "incredibly solid". My own, told
to him: the version is 0.9.15 with 0.9.14 folded in; the Week layout is a choice and the list stays the default;
tips lost their `#` and `@` lessons for shorter words; the App Store Connect key's ids left the repository with the
address; a store set aside is kept thirty days. Left for him: the history (rewrite or private); the first name in
`dev/`; Enable UI Automation on his phone so its slowness can be measured.

Round 34 (2026-11-18, evening). George's words: "there are still many background tasks running … Those should be
cleaned up whenever you're done with a release (along with my desktop and temp files too as needed)" (**a
standing rule**, section 3); "I haven't released 0.9.15 yet because I want to be very confident in the next build
we release and I also want it to force everyone to move over to the new sync engine so we can settle this once
and for all" (**the move is on from 0.9.16, behind his word**); "Before release, tell me clearly that both
internal and external testers will safely retain their task data after the move, or if I should tell them to
download everything first" (**answered in the hand-over, and to be answered again before any later change to how
a store moves**); "The iPhone is still a bit slow, I notice it mostly when switching between home tabs and when
browsing/swiping around the Settings menu. Take another look using my connected iPhone if needed" (his word for
the phone that round); "Yes, please rewrite the repository if it's relatively easy to scrub my personal
information" (**done**); "Please take more time to prepare a build that is truly worthy of both the new sync
engine and to be sent to a wider group of friends" (no clock on the agents; two reviews of the move; a sweep of
every screen in pictures). My own, told to him: the version is 0.9.16 with 0.9.14 and 0.9.15 folded in; his word
is a record he makes in the CloudKit Console, so one build reaches everyone and he still sees the engine on his
own devices first; a device follows its account whatever the word says; the move always merges; the app ends or
relaunches itself to finish a move; a moved device's group shows what happened and the row that moves it back
needs the seven taps; "3 days ago" and "last monday" are dates in the past; the Week layout shows three days in a
narrow window; dense controls stop growing at the first accessibility text size.

Round 35 (2026-11-20, the day he released 0.9.16 and moved his own Mac and iPhone to the new sync). His words
after it worked: "My only issue is that the bolt still goes hollow for a moment whenever a task is added on either
device; remember, the bolt is supposed to indicate to the user only when there's a pending problem or when there's
a successful resync after a long period away/outside of the standard sync window. For instance, if HITList is
currently syncing regularly and has been during that session, there's no need for the bolt to change. It should
then turn hollow and show the resync animation if the user closes the app/goes away for longer than a moment and
resync as needed. Let's run some tests to confirm everything landed how we expected and then start cleaning up
all these dev sync settings and logs so they won't be as easily visible to other users going forward." Decided by
that: **the bolt keeps still in a session** on the new sync as on the earlier one (section 3); **developer rows
in Settings are hidden, not removed**. Earlier the same day: he wants his friends' move automatic ("I want their
migration to be automatic if possible once we test that mine works"): it is, on his word, which he has not yet
given; and he asked whether a task added offline waits and syncs (it does; from 0.9.17 it goes the moment the
network returns). He does not mind his own tasks being at risk ("I don't have any important tasks in HITList
yet") but "my friends might and I want to make sure whatever issues affect me do not affect them": every fault
met on his devices is asked that question in the hand-over.

Round 36 (2026-11-23). After showing HITList to a friend: "I typed `!0mb` and it didn't register that I wanted a
reminder, nor did spelling out anything about a reminder … Todoist handles this better … it shouldn't take me typing
out the whole "!0mb" phrase and hitting space for it to register." Decided by that: **typing "!" opens a list of
reminders, as Todoist's does, and a pick is written in words** ("!At time of task"); reminders and times are read as
people say them (the hour rule in `ROUND-36.md`, the supervisor's, reviewed twice). The same day, his Sandbar Stream
ring: "I want to be able to add tasks to my todo list without even pulling out my phone", and then **he pays for
Stream's Upstream** ("$10 a month (as I'm a beta adopter) and I also got 3 months free. If it will vastly improve
functionality, let's do that. I really want this to work flawlessly; it would be a massive upgrade to my
productivity"). Decided by that: **a relay of his own** (Cloudflare, free plan) takes the ring's captures from
Stream's webhook and from Stream's MCP, and wakes his devices with Apple pushes; **the Stream Ring page is listed only
where it is in use**. He said 1.0 work resumes after his weekly usage resets (Wednesday 2026-11-25), when the
session goes back to Fable.

Round 37 (2026-11-30). George's words, back on Fable after a week on Opus: "catch up on and review the work that
Opus did on the codebase last week, including Stream Ring integration and other fixes and tweaks … get back to me
with your suggested next steps. (Sidenote: the only Switchboard you can minimize is the Ungrouped one, which is
annoying.)", then "Start round 37". Decided by that: **every Switchboard folds, as Ungrouped does**. My choices in
the round, his to reverse: "!at 5pm" with no other time sets the task's time (as "remind me at 5pm" does, and as
0.9.17 did); "tonight at 12" is midnight and "tonight at 1" to "at 4" the night to come; a tap on a typed reminder's
own row lights it; "Sam, remind me friday" is "Sam", due Friday; the minute's look at the relay stays only while a
device's wake-ups are not known to work, and a check that got no answer is tried again at 1, 5 and then every 15
minutes; a device's id for the relay lives in the Keychain and survives Disconnect; the relay's margin is ten minutes
and its reach over an older relay's database one hour (a capture twice is an eyesore, a capture lost is a loss);
two banners for one task under a minute apart are one; a board's fold is the device's, its name still opens its
card, its whole header folds otherwise, and board names stay 12 pt further in than "Ungrouped" (each header sits
on its own tiles' edge).

Round 38 (2026-12-01). George's words on 0.9.20, the day after releasing it: "Swiping far enough left on a task
should move it without an extra button press, and same thing for far enough right to delete (except a confirmation
prompt/box should pop up to confirm deletions)"; "The Upcoming page should not have two hamburger menus next to each
other, I also made a rule that the top right button box on iOS should be a consistent width. Put List vs Week mode as
an option inside the Filters menu and standardize that widget's width on all pages"; 'I said "tomorrow at four" to my
Stream ring and it got the "Tomorrow" part but it didn't give the task a time'; of Todoist's Mac app, "an orange dot
on the Settings menu indicating when it's ready to be updated, which is a good system … Perhaps even make the small
orange dot clickable as an "Update and Restart" option"; "Put Settings below the Quick Add guide on iOS"; of the row's
menu, "instead of "Remove Date" it should simply have a calendar option/popout"; "I want to import my Todoist tasks
over into HITList before we release 1.0 later this week so I can really start using the app … Try to capture as much
as my Todoist as possible while also piping it correctly into HITList"; "Work freely on 0.9.21, the version I will
hopefully begin using myself for real." Decided by that: **every control in the top-right pill is one size on every
screen and Upcoming's layout lives in its menu**; **Browse ends Completed, Quick add guide, Settings**; **Reschedule
ends in a calendar and Remove Date is not in a menu**; **the Mac shows an orange dot on Settings when an update is
out or ready**; **Todoist comes in through the person's own token**; **1.0 is meant for the first week of
December**. My choices in the round, his to reverse: a swipe's sides stay (left deletes, right moves to tomorrow)
and the system's own swipe with its distance is kept; a swipe's Delete always asks, a tap on the revealed button
too, while a menu's and a card's follow Confirm before deleting (off by default); the dot's words say only what is
known ("is out … a new build can take a day to appear there"), the check is at most daily with no setting, and no
dot on the toolbar's gear; a time said in words is read only where it cannot be a name or a count, and a wrong time
is worse than a missed one; one device imports from Todoist, completed tasks and archived projects stay there, team
projects come in as Groups after his own, "every weekend" is refused, a task deleted here is not brought again, and
Undo takes back one import at a time, keeping a task that holds a checklist line he added.

Round 39 (2026-12-02). George's words on 0.9.21, the day he released it and imported his Todoist ("I am quite happy
with the import and am ready to officially start using HITList for myself"): "I would also like to import all of
my completed tasks for bookkeeping's sake"; "Siri should allow saying Task or Tars like the Stream ring"; "Please
iterate on Quill to make him cuter and more unique … I like Phase (although he could perhaps use a bit more
detail), and although I love the vibe of Hush, something about his colorway and sprites feels a bit unfinished";
"The Mac app lags for a moment on close/when I press the red X"; "Timed tasks should have slight list priority over
untimed tasks … Same goes for tasks within other priority groups." Of the creatures, twice that afternoon: "Do not
heavily modify the creatures! I asked for new iterations, not complete redesigns", then "I don't really like any of
the new options for Quill. Revert them all please, we'll save his spritework for a separate one." Of Siri: "Tars
and HITList are both acceptable … Tars can be like an easter egg, with HITList being the primary name. You can
remove Task if it conflicts with iOS." And to what the reviews of 0.9.21 raised: "Yes, please do Todoist's way of
putting the repeating task on the next future date"; "I'll wait on telling my friends to move until we're ready";
"Yes, shipping only for the latest/later OSs is okay"; "I'm not planning to post on the App Store yet, if ever; this
will remain an app for friends for now"; "Shared Tasks should work, but aren't essential. I'm sure we'll find some
bugs in using them after release, and that's okay"; "Location indeed should be asked after the first task or at
least after a moment." Decided by that: **"iterate" on a creature means the same creature in the same poses, and
Quill's next round begins with a question to him**; **Siri: HITList first, Tars unannounced, never "Task"**; **inside
a day and a priority, timed before untimed, in every list**; **an overdue repeat completed lands on its next future
date**; **HITList needs iOS 26 or macOS 26**; **no App Store for now: TestFlight's wording and the seven taps stay**;
**the friends' move waits until every device of every friend has 0.9.22, and for his word**; **the location question
comes after the first task**. My choices in the round, his to reverse (`dev/briefs/ROUND-39.md` has each): Show
completed shows a list's 100 most recently completed tasks with a row to Completed; Siri asks for no unlock before
it reads or completes (asked once, unanswered; the patch waits in the notes folder); connecting again to Todoist
for completed tasks writes completed tasks only, a deleted Group's tasks come to the Inbox, and an open task that
was already in Todoist when 0.9.21 last imported stays there; a spoken date the parser refuses leaves the
sentence's time and repeat as words too; a green switch cannot be moved from its row; a no on a restored phone
switches Reminders off; what is copied for Claude reaches his other devices; the wait at the engine's start for a
changed Apple Account stays out, and the runbook's line stands in for it. Not answered, ask once more: whether a
timed task should remind by default; a repeating reminder that rings once; Delete from the Mac's right-click menu
with no question; that a move has no undo.

The night before 0.9.22's release (2026-12-03), two more notes: "The named text is horizontally off-level for the
'Today/Tomorrow/Next Week' etc. buttons when editing a task" (a tile's symbols are not as tall as each other: every
symbol gets one height, `DatePresetTile.symbolHeight`) and "Ensure there aren't a bunch of easily visible dev
features or globs of text/debug outputs in Settings (you can leave them in for Dev Mode activated by the 7 taps)."
Decided by that: **nothing for building or mending shows on any page of Settings without the seven taps.** The
Mac's build date, the store's size and Show store in Finder joined the troubleshooting rows, and a device that held
the reveal key from before the gesture existed starts hidden, once (`Troubleshooting.hideOnce`: his Mac had shown
the troubleshooting group, the Sync log and the Stream Ring's relay rows since round 34). Kept for everyone, his to
reverse: Copy diagnostics, Send sync log…, Check iCloud…, Reminders' "If reminders don't arrive".

**Round 40 (2026-12-03), his answers to 0.9.22's open questions, each quoted in `dev/briefs/ROUND-40.md`**: "Completed
tasks should only be visible when sought out by the user" (search shows at most three and a row to Completed's own
search; he looks things up in completed tasks by searching, and rarely opens the Completed page); "No unlocks needed
for Siri"; a repeating task left overdue need not remind every time; "normal tasks should not trigger reminders, only
tasks with actual "!" reminders attached", and reminders are "on by default if accepted"; "always ask/confirm before
outright deleting a task"; "a small undo popup/button for task moves/completions would be good"; his friends are all
on iOS and macOS 26 or 27, mostly 27; and he wants the friends' move forced rather than walked through ("I want to
make it as easy as possible for my friends, and I'd prefer not to have them break anything while migrating").
Decided by that: **only a task's own reminder notifies; "Tasks with a time" is a switch, off for anyone new**;
**every Delete of a task asks, once, and there is no setting for it**; **a move made outside a task's card shows the
toast with Undo**; **the toast is entirely clickable** (his rule from build 13, applied again when an Undo-only pill
was tried and taken back). The supervisor's choices in the round, his to reverse: friends who already got a
notification for every timed task keep it (the switch starts on where notifications were on); a timed Flipboard
switch reminds at its time whatever that switch says; search lists the open matches before the three completed ones;
an ordinal in digits before "day" keeps Todoist's meaning ("every 15th day" is the 15th) while "every third day" in
words is every 3 days; a count of days from a weekday stays words ("PTO 3 days from Monday"); a clock reminder typed
on a timed repeat is stored as an offset so it repeats.

**Round 41 (2026-12-26 to 27), quoted in `dev/briefs/ROUND-41.md`**: "A tap/click should trigger the undo, but a swipe
outwards should just send it away"; adding a task "should pop up a small toast … in case the user wants to edit it shortly
after adding it"; editing must not "retrigger Quick Add dates that were already in the task text", the keyboard must not
bob "based on the current focus", and a tap places the cursor "somewhere that I wanted to edit"; @private and @claude hold
for Duet; and "Stop managing your builders based on my Mac's battery level or weekly usage" (only under 5% battery, and
usage only when he says so for that session). Decided by that: **a date in a stored title is a word until somebody types
it**; **every toast goes with a swipe and does nothing by it**; **a tap puts the caret under the finger in every text**; **the
editor's keyboard goes for a chip's card and stays away until the text is tapped**. The supervisor's choices, his to reverse:
the new task's toast goes as the next task is begun, and has no ×; one tap on a misspelled word places the caret, two offer
its spelling; @private wins over @claude in both modes; "#Inbox" is the Inbox; brief 217 waits for after 1.0.

**Round 42 (2026-12-27), quoted in `dev/briefs/ROUND-42.md`**: "I was hoping for a more official Connector/Integration like Todoist or Gmail has if
possible, allowing it to create, manage, and move tasks around as needed (I've given my Duet it's own rules about how and when it is
allowed to do this). […] It should have full capabilities inside HITList." Decided by that: **HITList is a connector of the Claude account,
through his own relay, and Claude can do there what he can**. The supervisor's choices, his to reverse: deleting and organizing are a second
switch, off until switched on, on each device; Shared Tasks stay out of Claude's reach; the relay keeps a copy of the open tasks only if he asks for
one; a change that finds no device waits three days.

## 8. Where things stand (2027-01-02, noon: 1.0.5 released)

**1.0.5 (build 43) is released** (2027-01-02, 12:35) and pushed with its tags, "without issue" in George's words; HITList is their main app, and Claude Duet works with it.

**What it is** (round 46, `dev/briefs/ROUND-46.md`; briefs 248 to 250, three builders and one reviewer in one night): their four notes on 1.0.4. A tap is answered before the work it asks for; the Flipboard at the top left and behind Today;
a quiet gray lock for @private; cartoon sounds. **No model and no record changed since 0.9.21**: nothing to migrate, no schema to deploy.

**Proven**: `ROUND-46.md`, "Proof on the merged tree", which also says what is not.

**The next release**: before handing it over, the release's own preflight twice at full depth with the version raised (`as-the-release.sh` in the notes folder `round-46/tools`), at least once while George is at the Mac. The release itself took thirteen minutes.

**Open with them**: how taps, the hold on Today and the fireworks feel on their iPhone; the sounds, which they go on thinking about ("headed in the right direction"); what the round chose for them (`ROUND-46.md`); "Move it to 5 PM" said to Siri about an
overdue task; the App Store, theirs to decide; the word for their friends (the rehearsal first). The next brief number is 251, the next round 47.

## 8-45. Round 45's state (2026-12-31, noon: 1.0.4 released; kept for the record)

**1.0.4 (build 42) is released** (2026-12-31), pushed, and working on George's Mac and iPhone by their own word; it is their main app, and Claude Duet works with it.

**What it is** (round 45, `dev/briefs/ROUND-45.md`; briefs 240 to 247, built side by side in one night): their notes on 1.0.3, and the reviews 1.0.3
went out without. Sync that heals itself, a table of our own for the Mac's lists, the date menu, Browse in the home bar with the Flipboard's round button, new
sounds, a color wheel, the badge, "an update is out". **No model and no record changed since 0.9.21**: nothing to migrate, no schema to deploy.

**Proven**: `ROUND-45.md`, "Proof on the merged tree", which also says what is not.

**Open with them**: whether the Mac's lists feel right under their own trackpad; the sounds, which nobody has heard; what the round chose for them
(`ROUND-45.md`); "Move it to 5 PM" said to Siri about an overdue task; the App Store, theirs to decide; the word for their friends (the rehearsal first). The
next brief number is 248, the next round 46, the next release 1.0.5.

## 8-44. Round 44's state (2026-12-29, night: 1.0.2 released; 1.0.3 on master, not released; kept for the record)

**1.0.2 (build 40) is released** and on George's Mac and iPhone; it is their main app, the last import is done and Claude Duet works with it.

**1.0.3 is on master** (round 44, `dev/briefs/ROUND-44.md`; briefs 228 to 239, built side by side): their notes from the first day with HITList as the main
app. **No model and no record changed since 0.9.21**: nothing to migrate, no schema to deploy.

**Proven**: `ROUND-44.md`, "Proof on the merged tree", which also says what is not. George asked late that evening to wrap up without unnecessary reviews: four
briefs had none.

**What George does**: `scripts/release.sh --version 1.0.3 --quick`; when the macOS build shows Ready to Test, `git push origin master --tags`; the update on both
devices.

**Open with them**: whether they want "Use with Siri Requests" (`ROUND-44.md`, "What became of it"); whether the lists feel calm now; the App Store, theirs to decide;
the word for their friends (the rehearsal first). The next brief number is 240, the next round 45.

## 8-43. Round 43's state (2026-12-28, night: 1.0.1 released; 1.0.2 on master, not released; kept for the record)

**1.0.1 (build 39) is released** and on George's Mac and iPhone, with Claude integration on. It is their main app; they were about to redo the import from
Todoist once more and to connect Duet, and had the steps for both.

**1.0.2 is on master** (round 43, `dev/briefs/ROUND-43.md`; the supervisor alone): the iPhone's bottom bar answers a tap in the next frame and its pages
open with about half the work, and a change that can't be saved is taken back whole on iOS and macOS 26 (GitHub's macOS 26 had found it in 1.0.1).
**No model and no record changed since 0.9.21**: nothing to migrate, no schema to deploy.

**Proven**: `ROUND-43.md`, "Proof". Not proven: the bar and the pages on George's own iPhone, with iCloud at work (all of it was measured on a simulator).

**What George does**: `scripts/release.sh --version 1.0.2 --quick`; when the macOS build shows Ready to Test, `git push origin master --tags`; the update on both
devices.

**Open with them**: how the last import and Duet went; whether the bar feels right on their iPhone; Shared Tasks, which stay out of Claude's reach; the App
Store, theirs to decide; the word for their friends (the rehearsal first). The next brief number is 228, the next round 44.

## 8-42. Round 42's state (2026-12-27, evening: 1.0.1 on master, not released; kept for the record)

**1.0.0 (build 38) is released** and on George's Mac and iPhone; that afternoon they brought everything over from Todoist and made HITList their main app.
**1.0.1 is on master** (round 42, `dev/briefs/ROUND-42.md`): HITList as a connector of the Claude account. Three parts, each built by one and read by
another told to break it: the relay (221, 224), the tools (222, 226, and 227, used by somebody who knew nothing else), HITList's side (223, 225).
Also in it, for everybody: filters that know deadlines, and "this friday" that is never last Friday. **No model and no record changed since 0.9.21**: nothing
to migrate, no schema to deploy.

**George's first release run stopped** on one Mac test (20:40): his mouse lay where the "!" list opened, and Return took the row under it. The app's fault,
mended the same evening (`ROUND-42.md`, "The first release run").

**Proven on the final tree**: `ROUND-42.md`, "Proof on the merged tree". Not proven, because only George can: the relay on Cloudflare, the sign-in from Duet and
claude.ai, Apple's delivery of the push that wakes the iPhone for Claude.

**What George does**: `ROUND-42.md`, "What George does": the relay's `setup.sh`, the release and the push, then the connector on both devices and in Duet.
Nothing is live before.

**Open with him**: how it went with Duet; Shared Tasks, which stay out of Claude's reach; and from before, the word for his friends (the rehearsal first). The
next brief number is 228, the next round 43.

## 8-41. Round 41's state (2026-12-27, afternoon: 1.0.0 released; kept for the record)

**1.0.0 (build 38) was released and pushed on 2026-12-27** and is on George's Mac and iPhone (round 41, `dev/briefs/ROUND-41.md`): briefs 216, 218, 219
and 220, each read by a reviewer told to break it, two or three times over. Brief 217 is finished and parked on
`after-1.0/217-sync-told-inserts`. GitHub's run on `b68f2570` is green. **No model and no record changed since 0.9.21**: nothing to
migrate, no schema to deploy.

**Proven on the final tree** (`ROUND-41.md`, "Proof on the merged tree", has the numbers). Not proven: his iPhone (he was asleep:
the editor's keyboard and fast typing are the first thing to try there), Duet and Shortcuts
themselves, a real trackpad, real iCloud under Undo's new check.

**What he does**: `scripts/release.sh --version 1.0.0 --quick`; when the macOS build shows Ready to Test, `git push origin
master --tags`; TestFlight on both devices; then the import's steps and the Duet steps he was given in chat (both are in
`ROUND-41.md`). The release needs a clean build folder for Siri's phrases: the supervisor removed this checkout's folder under
Xcode's derived data after the last run. **The first try stopped at its own tests** (13:09, one test that waited by the clock on a
busy Mac): mended, nothing uploaded, and the folder it left does no harm (tried: an iPhone archive over one has the phrases).

**Open with him**: the word for his friends (the rehearsal first); the choices in section 7's last paragraph; his phone for ten
minutes. The next brief number is 221.

## 8-40. Round 40's state (2026-12-26: 0.9.23 released on 2026-12-03; 0.9.22 never released; the hand-over to an Opus 5.6 chat; kept for the record)

**As of 2026-12-26: 0.9.23 (build 37) is released.** George ran the release the evening of 2026-12-03 and pushed:
tags `v0.9.23` and `build-37`, `master` equal to `origin/master`, the tree clean, no worktrees. He had said nothing
more by 2026-12-26, when he asked for a hand-over page so that an Opus 5.6 chat could continue (`dev/HANDOFF.md`).
So nothing below about what he does after the release is known to have happened: how 0.9.23 went on his devices, his
completed tasks, the "Tasks with a time" switch, his friends' versions, the capture dialog. The rest of this section
is as it was written on 2026-12-03, before he released.

**0.9.21 (build 36) is what everyone runs.** 0.9.22 was handed over before dawn on 2026-12-03 and George's release
of it stopped at the preflight: his Mac had gone from macOS 26 to **27.2.1** that morning, and two Mac tests failed
(one had found a fault of the app's on 27, section 2). **0.9.23 is on master** (round 40, `dev/briefs/ROUND-40.md`):
that mend, briefs 212 to 215 (his answers to the questions 0.9.22 left open: search and completed tasks, Delete and
Undo, reminders, three phrases), each read by a reviewer told to break it until it said ship, and everything 0.9.22
held. `CHANGELOG.md` has one section, 0.9.23, with 0.9.22's under "From 0.9.22"; What's New has one entry for both.
Nothing is pushed: he pushes.

**Proven on the final tree** (`ROUND-40.md`, "Proof", has the numbers): core, the Mac's suite on macOS 27.2.1 and the
iPhone simulator's suite with no failure; the UI classes the round touched on an iPhone 16 simulator. He asked for no
full UI suite and no device run this round ("no need to run advanced full testing suites again unless they're directly
related"), so 0.9.22's proof of the rest stands (section 8-39). **No model and no record changed since 0.9.21:
nothing to migrate, no schema to deploy.** Not proven: Siri by voice; a real read of completed tasks from Todoist; a
phone restored from another device; the friends' move on real iCloud; **nothing of this round on his iPhone**; **no
picture of the Mac app on macOS 27** (the first window capture after the upgrade raised macOS's own question about
screen capture on his screen, which is his to answer: the round read the Mac by hosted tests and Accessibility).

**What he does**: `scripts/release.sh --version 0.9.23 --quick`; when the macOS build shows Ready to Test, `git push
origin master --tags`; TestFlight → HITList → Install on his iPhone (it may still carry round 39's test build) and
the update on his Mac. Settings → Reminders → **Tasks with a time** starts ON on his devices (the carry-over): he
switches it off on each, knowing that the timed tasks from his Todoist import then stop notifying unless they have a
reminder of their own, and that a clock reminder stored on a repeating task before 0.9.23 rings once more and is
cleared. Then his completed tasks, on the Mac only, as section 8-39 says. **The release needs a clean build folder
for Siri's phrases**: the supervisor removed this checkout's folder under Xcode's derived data again after the last
run.

**Open with him**: the word for his friends. He asked on 2026-12-03 whether to walk them through the move or force
it: forcing it is what is built (one `HLRollout` record named `everyone`, `minBuild` 0.9.23's build number, in the
CloudKit Console; every device then moves itself, after a backup, and a device follows its own account). Still owed
before he makes it: the rehearsal on iCloud's Development side with his iPhone as the second device (an evening with
him near), and every friend's every device on 0.9.23. Also open: whether timed Flipboard switches should go quiet
with "Tasks with a time" (they remind at their time, the supervisor's choice); search's order (open tasks, then the
three completed ones; his words put the completed ones "directly below the search bar"); the toast over the row
beside the "+" (a swipe that starts on it puts it away); his phone for ten minutes to prove a mend of the editor's
title at a machine's typing speed; whether he allowed "Claude" to capture windows on macOS 27; Quill. Side stores of
the round's agents and of the supervisor's look (`HITList-r40a`) are in the app group on this Mac: nothing reads
them, and nobody but him may clear that folder. Known and left: `ROUND-40.md`, "Left open". **His usage**: the round
took the all-models week from 55% to 82% and the Fable week from 46% to 82% in an afternoon, with six days to its reset (four
builders resumed three to five times, four reviewers, and a supervisor whose every turn re-read half a million
tokens): section 4's lesson. The next brief number is 216.

## 8-39. Round 39's state (2026-12-03, before dawn: 0.9.21 released; 0.9.22 on master, proven, never released; kept for the record)

**0.9.21 (build 36) was released on 2026-12-02** and George brought his Todoist account into it that morning on his
Mac ("quite successful"). **0.9.22 is on master** (round 39, `dev/briefs/ROUND-39.md`): fifteen pieces, briefs 188
to 201, 208, 209 and 211 (190, Quill, withdrawn on his word), each read by a reviewer told to break it until it said
ship, and his two notes of the night before (the date card's tiles, Settings without the seven taps). Nothing is
pushed: he pushes.

**Proven on the final tree** (`ROUND-39.md`, "Proof on the merged tree", has every number): the three suites with
no failure (core 1,490, Mac 2,982, iPhone 2,848); the whole UI suite in two lanes, 262 tests, none failed; the same on **his iPhone 16 on iOS 27.2.1** for
the classes this round touched, 56 tests with one failure that 0.9.21 fails the same way (the editor's title loses
"!3" when typed at a machine's speed; a key a second, it is right: next round); an archive and an export of each
platform from a clean build folder, nothing uploaded; the screens on an iPhone 16 simulator and the Mac. **No model
and no record changed since 0.9.21: nothing to migrate, no schema to deploy.** Not proven: Siri by voice; a real
read of completed tasks from Todoist; a phone restored from another device; the friends' move on real iCloud.

**What he does**: check in App Store Connect → TestFlight that no friend's device is below iOS 26 or macOS 26;
`scripts/release.sh --version 0.9.22 --quick`; when the macOS build shows Ready to Test, `git push origin master
--tags`; TestFlight → HITList → Install on his iPhone (it carries the night's test build) and the update on his
Mac. Then his completed tasks, on the Mac only: Todoist on the web → Settings → Integrations → Developer → copy the
token; HITList → Settings → Data → Import from Todoist… → With your Todoist token → Read my Todoist → switch on
Bring completed tasks → read the lines ("Copy what can't come across" pasted into the chat if anything looks off)
→ Import N completed; Undo last import is on the same page; the bolt shows changes waiting for a minute or two
after about 4,400 tasks. **The release needs a clean build folder for Siri's phrases** (an incremental Release
build drops them, shown again that night): the supervisor removed this checkout's folder under Xcode's derived data
after the last run, and `release.sh` stops and says so if it ever meets a stale one.

**Open with him**: the word for his friends (the rehearsal on iCloud's Development side with his iPhone as the
second device is still owed, an evening with him near; then the seven conditions in the hand-over; the developer
rows he needs for it come back with seven taps on About → Version); Siri's unlock before it reads or completes
tasks (the patch waits in the notes folder, asked twice); whether a timed task should remind by default, a
repeating reminder that rings once, Delete in the Mac's right-click menu with no question, a move with no undo;
Quill (his next round starts with a question to him); whether a move made from a row should have an Undo. Side
stores of this round's agents, named for their briefs, and of the supervisor's own looks (`HITList-night39a` to
`-d`) are in the app group on this Mac: nothing reads them, and nobody but him may clear that folder. Known and
left: `ROUND-39.md`, "Left open". The next brief number is 212.

## 8-38. Round 38's state (2026-12-02, morning: 0.9.20 released; 0.9.21 on master; kept for the record)

**0.9.20 (build 35) was released on 2026-11-30** and its relay redeployed; his ring works. **0.9.21 is on master**
(round 38, `dev/briefs/ROUND-38.md`): briefs 183 to 187, each reviewed two or three times by a reviewer told to break
it. On the final tree: the three suites (core 1,323, Mac 2,691, iPhone 2,575, no failures), the whole UI suite in two lanes (230 tests: 150 passed, 79 on demand or for the Duo, and one failure, the
first-run tip on the magnifying glass, which the pill change had lost and which was mended and merged; then the eight
classes that touch the pill, Browse, the rows, Upcoming and the first run again on the final tree: 25 tests, none
failed), a Release
build of each platform, the screens on an iPhone 16 simulator and the Mac. No schema to deploy. **Not run on his
iPhone** (he was going to sleep and chose to leave it). **No real Todoist account has been read.**

**What he does**: `scripts/release.sh --version 0.9.21 --quick`, then `git push origin master --tags` (the push
also publishes `docs/version.json`, which the Mac's update dot reads from 0.9.21 on). Then the import, on the Mac
only: Todoist on the web → Settings → Integrations → Developer → copy the token; HITList → Settings → Data → Import
from Todoist… → With your Todoist token → Read my Todoist; read the preview, press "Copy what can't come across" and
paste it into the chat; Import; Undo last import is on the same page. The hand-over message lists what to look at in
the preview.

**Open with him**: the word for his friends (`HLRollout`, explained in the hand-over; before 1.0); whether a swipe
should act at half a row (a swipe of our own, its own brief); what his first real preview shows; 1.0 "later this
week" against the road in `dev/ROADMAP.md` (the mirror's removal, the App Store's paperwork); what macOS did to his
running app when 0.9.21 arrived (the app's log line, category storage). Side stores of this round's agents in the
app group (`HITList-r183` to `-r187`, `-rev183` and the like), and rounds 36's and 37's. Known and left:
`ROUND-38.md`, "Left open". The next brief number is 188.

## 8-37. Round 37's state (2026-11-30, night: 0.9.19 released; 0.9.20 on master; kept for the record)

**0.9.18 (build 33) and 0.9.19 (build 34) were released on 2026-11-23**; the ring's pocket test passed that night
(`ROUND-36.md`, "After the release"). George's Mac and iPhone are on the new sync and take his ring's captures
through the relay he deployed; his friends' devices carry 0.9.18 or 0.9.19 on the earlier sync until he makes the
`HLRollout` record (whether he has since: not known; the app's permission check refused the read).

**0.9.20 is on master** (round 37, `dev/briefs/ROUND-37.md`): briefs 177 to 182, each reviewed twice. On the final
tree: the three suites (core 1,164, Mac 2,546, iPhone 2,505), the whole UI suite in two lanes (213 tests, 135 passed,
78 on demand, none failed), the relay's three scripts (252, 20 and 66 checks), a Release build of each platform, the
fold driven on the Mac, the screens on an iPhone 16 simulator and the Mac, and the reminder list's UI tests on his
own iPhone. No schema to deploy.

**What he does**: `scripts/release.sh --version 0.9.20 --quick`, then `git push origin master --tags` (the app's
permission check refuses a push from the supervisor's session, so master on GitHub is behind local master until he
pushes; he pushed 0.9.19's commit and tags on 2026-11-30). Install 0.9.20 from TestFlight on his iPhone (a test build
is on it since the evening of 2026-11-30). Then the relay, once: on a device, Settings → About → Version seven times
if Stream Ring is not listed, and Settings → Stream Ring shows a recent Last poll with no trouble; then
`cd relay/stream-inbox && ./setup.sh` and Return at each of its three questions (the key, the sources and the push
key all stay; the devices need nothing). The round's hand-over message has the same steps.

**Open with him**: the word for his friends (`HLRollout`); the choices of round 37 in section 7; the worktree of
round 28's session 140 (`.claude/worktrees/sync-fake-cloud-546679`, history from before the rewrite: never pushed,
superseded, his word to remove it with its branch and session); side stores of this round's agents and a Keychain
item for `HITList-r179.store`; round 36's side stores. After 0.9.20, the road in `dev/ROADMAP.md`: his word for his
friends, two weeks without a sync report, the mirror's removal (stage 7), the iPhone's tab switches, iOS 18 and
macOS 15, the App Store's paperwork. Known and left: `ROUND-37.md`, "Left open". The next brief number is 183.

## 8-36. Round 36's state (2026-11-23, evening: 0.9.17 released, 0.9.18 on master; kept for the record)

**0.9.17 (build 32) was released on 2026-11-20**: the Mac export failed offline and George reran the whole command
(the bump had been undone by hand; `release.sh` cannot resume). **0.9.18 is on master** (round 36): the "!" list and
reminders in words (brief 175), and the Stream ring (brief 176): `relay/stream-inbox/`, `HITList/Services/Inbox/`,
Settings → Stream Ring (on a device once connected, or after seven taps on About → Version). His friends' devices
carry 0.9.16 or 0.9.17 and stay on the earlier sync until he makes the `HLRollout` record.

**What he does**: `scripts/release.sh --version 0.9.18 --quick` (no schema to deploy); then, once, the relay: an
Apple push key (developer.apple.com → Certificates, IDs & Profiles → Keys → +, Apple Push Notifications service,
Sandbox & Production, Team Scoped), then in Terminal `cd ~/Desktop/HITList/relay/stream-inbox`, `wrangler login`,
`./setup.sh` (choice 3: Stream's sign-in, the webhook in Stream → Settings → Other Tools → Developer (Webhook) with
Sign requests, the wake-ups with the .p8), then Settings → Stream Ring → Paste → Connect on the Mac and the iPhone,
Chat off in Stream, and a test capture. The exact steps are in the round's hand-over message.

**Open with him**: the first real capture proves what nothing here could (Apple's push service from a Worker over
HTTP/2, Stream's real webhook fields and MCP answers, Cloudflare's alarms, iOS's background upload): the Stream Ring
page's troubleshooting rows say what happened. The word for his friends (`HLRollout`). The session "140 Sync engine:
a pretend iCloud and its rig" still holds unmerged work. Side stores of this round's agents in the app group. The
macOS question from the Claude app about the private window picker. Known and left: `ROUND-36.md`, "Left open".
The next brief number is 177.

## 8-35. Round 35's state (2026-11-20, afternoon: 0.9.16 released, his own devices on the new sync, 0.9.17 prepared; kept for the record)

**0.9.16 (build 31) was released on the morning of 2026-11-20.** George moved his Mac by hand at 11:26 and his
iPhone followed by itself: the new sync's first devices in iCloud's Production side, with no error since
(`dev/briefs/ROUND-35.md` has the log's own account). **His friends' devices carry 0.9.16 and stay on the earlier
sync**: he has not made the `HLRollout` record, and said in round 32 that he wants some days on the new sync
first. Nothing in 0.9.17 changes how a store moves.

**0.9.17 is on master for him to release** (round 35): the bolt keeps still while a session syncs as usual on the
new sync; back online, what waited goes at once; Settings → iCloud & data is a friend's page, the rest behind
seven taps on About → Version (his Mac stays revealed; on his iPhone he taps About's Version seven times to see
the group again); the two rows that misled him are reworded; unit tests have settings of their own.

**What he does**: `scripts/release.sh --version 0.9.17 --quick` (no schema to deploy: the engine's file is
unchanged), update both devices from TestFlight, and look at the bolt while adding tasks on each. **When he is
ready for his friends** (unchanged from 0.9.16): look in App Store Connect → TestFlight that they are on 0.9.16
or later, then CloudKit Console → `iCloud.com.trammells.hitlist.sync` → **Production** → Public Database →
Records → new record of type `HLRollout` (`minBuild` empty, `paused` 0); `paused` 1 pauses accounts that have
not started. His Mac's revealed group then reads "Friends' devices: Moving by themselves".

**Open with him**: the word for his friends; whether the bolt now behaves as he meant (he judges on his devices);
the session "140 Sync engine: a pretend iCloud and its rig" still holds unmerged work; the bundle of the old
history in the notes folder (his to delete); his Mac's thirteen daily backups of 1 to 14 November in a set-aside
folder (intact); test data on iCloud's Development side (zones of side stores, `HITList-r35bolt` among them).
Known and left: a card left in the middle of a date word saves it as read so far; About is half below the fold on
Settings' first screen on a 6.1-inch iPhone; "this monday" on a Friday; a sub-task typed and not entered is added
when the app is left; the engine's first log line of a launch says "Local only" before it says checking (the
bolt never drew it); `testFlipboardLightsStayOnTheirSwitches` fails when two simulators run beside it. Not
proven: iOS 18 and macOS 15 (no runtime here). The next brief number is 175.

## 8-34b. The night before 0.9.16's release (2026-11-20, kept for the record)

**2026-11-20, the night before release** (`dev/briefs/ROUND-34.md`, "Before release"; the lessons are in section
3's block "Lessons from the night before 0.9.16 went out"). George asked whether a build his friends' devices
take by themselves is safe, and for one more look. Done: the update from 0.9.13 run for real (no row differs;
the stored data's shape is unchanged since 0.9.13); four read-only Opus reviews (day one with no move asked for,
the build's claims against its code, stale lists and counts, and one of the supervisor's own fix), none with a
reason to hold; six small faults fixed with tests (Week's "Previous week" and its open all-day row, the
notifications question asked only in front, the sidebar's counts at the moment a switch falls due, "early
access" gone from Details, a card that keeps the space typed last when the app is left); Show completed switched
on by a UI test for the first time; 44 UI tests passed on his iPhone (six failures there are the phone's, section
3). **On his phone when this was written**: a test build that opens test stores, and iOS's question whether
HITList may send notifications (a test raised it; his answer is the real app's too). **Still his, in order**:
the steps below, unchanged. One thing to add when he gives the word: first look in App Store Connect →
TestFlight at which build his testers have, because a device still on 0.9.13 keeps the earlier sync and reaches
nobody who has moved.


**2026-11-18, evening: round 34 on master for 0.9.16 (Fable 5.2 supervisor; six Opus 5.5 agents with the Agent
tool, briefs 168 to 173)** (`dev/briefs/ROUND-34.md`). 0.9.14 and 0.9.15 were never released. His message is
quoted in section 7.

**In 0.9.16**: everything 0.9.15 held; **the move to the engine made by the app itself, on, and waiting for his
word** (section 3; `dev/SYNC-ENGINE.md` section 14, stage 6); the fixes from two reviews of the move and from a
sweep of every screen in pictures; dense controls that stop growing at the first accessibility text size; the
overdue lights' breathing made cheap (it kept the phone's main thread up to half busy on the Flipboard); the
history rewritten. **The iPhone's tab switches were measured on his phone and not made faster** (`ROUND-34.md`,
"The iPhone": 0.12 to 0.2 s with a store the size of his; keeping tabs alive doubled every save and was taken
back; a tab that holds a great deal takes 0.4 to 0.7 s, and the structural fix is the next round's).

**What he does, in order**: (1) CloudKit Console → `iCloud.com.trammells.hitlist.sync` → Development → Deploy
Schema Changes… (the file gained one record type; `scripts/release.sh` stops until Production holds it);
(2) `scripts/release.sh --version 0.9.16 --quick`; (3) reinstall HITList from TestFlight on his phone (a Debug
build is on it); (4) on his Mac: Settings → iCloud → seven taps on the environment row → Move to the new sync
(his iPhone follows by itself); Check iCloud… on both; (5) when he is satisfied, the record: CloudKit Console →
the same container → **Production** → Public Database → Records → new record of type `HLRollout` (leave
`minBuild` empty; `paused` 0). To pause the accounts that have not started: set `paused` to 1.

**Open with him**: the engine has never run in Production (his own devices are its first); the session
"140 Sync engine: a pretend iCloud and its rig" still holds unmerged work and was left open; the bundle of the
old history in the notes folder (his to delete); his Mac's thirteen daily backups from 1 to 14 November sit in a
set-aside folder (intact; a Debug run moved them, fixed); the first name in `dev/`. The next brief number is 174.

## 8-33. Round 33's state (2026-11-18, afternoon: 0.9.15 prepared, never released; kept for the record)

**2026-11-18, afternoon: round 33 on master for 0.9.15 (Fable 5.2 supervisor; seven Opus 5.5 agents with the Agent
tool, briefs 161 to 167)** (`dev/briefs/ROUND-33.md`). 0.9.14 was never released; George had deployed the engine's
Production schema (checked: the file's 61 fields, nothing missing). His message is quoted in section 7.

**In 0.9.15**: everything 0.9.14 held; Upcoming's Week layout (a choice; the list stays the default); quick add's
chips on one scrolling line; shorter tips that hold their shape; the Calendar settings page rebuilt and other pages'
words shortened; one measured fix for the iPhone's tab switches; on the engine a sign-out keeps the tasks; the move
made by the app itself, built and **off**; no identifying strings in the files.

**What he does**: `scripts/release.sh --version 0.9.15 --quick` (it needs `Config/Local.xcconfig`, which is in
this checkout and untracked); reinstall HITList from TestFlight on his phone (agent 164 left a Debug build on it);
move the Mac and at once the iPhone (section 14, stage 5); a week. Then the rehearsal of stage 6 and his word
before `movesByItself` is flipped.

**Open with him**: the history's author lines and nine commits' content still hold his name and address (a
rewrite and force-push, or a private repository: his to choose); the first name in `dev/`; **his phone's slowness
is not explained** (taps are recognised at once on a simulator and the drawing is what takes time; what the real
store and the mirror add was not measured: he switches on Settings → Developer → Enable UI Automation and it can
be); the daily backups' dates from round 32 (not answered); the 72 earlier worktrees (not asked again; this
round's seven are removed). The next brief number is 168.

## 8-32. Round 32's state (2026-11-17, early: 0.9.14 prepared, never released; kept for the record)

**2026-11-17, early: round 32 on master for 0.9.14 (Fable 5.2 supervisor; fourteen Opus 5.5 agents with the Agent
tool, briefs 147 to 160; no sessions)** (`dev/briefs/ROUND-32.md`). George that night: "Please work freely and
complete the sync engine … let's shift into review and hardening mode so we can prepare for a real launch, but I
also won't feel comfortable launching until we have at least a few days of experience with the new sync system".

**The engine is ready for his own devices** (`dev/SYNC-ENGINE.md` section 14, stage 5). 0.9.14 lets a store be
moved to it from a hidden group (seven taps on Settings → iCloud's environment row); nothing moves by itself and
no friend's data is touched. What he does, in order: deploy the engine's schema (CloudKit Console →
`iCloud.com.trammells.hitlist.sync` → Development → Deploy Schema Changes…; its Development side holds exactly
`dev/cloudkit/sync-engine.ckdb`, so **nobody runs the transport's probe before he has**), run
`scripts/release.sh --version 0.9.14 --quick` (it refuses while Production lacks the schema), then move the Mac and
at once the iPhone. Then a week, with Check iCloud… on both now and then.

**What the round found with his phone beside the Mac**: Apple's `CKSyncEngine`, scheduling itself, did not ask
iCloud what changed after a relaunch. It runs with its scheduling off now and the app asks for each sync (section
6a). The move and the way back were rehearsed with both devices, and with a copy of his own tasks.

**Six reviews of the whole app and their fixes** are in 0.9.14 (the record lists each, and what was left on
purpose). Changes in behaviour he was told of: notifications asked for at the first reminder; no two Groups, labels
or filters of one name; a label on tasks asks before it goes; a move to Shared Tasks asks; Import JSON asks.

**Open with him**: the newest daily backup was dated 13 November on his phone and 14 November on his Mac when the
round looked (are backups failing, or were the apps not opened?); whether a sign-out should keep the tasks on the
device (recommended, before everyone moves); the location question at a first launch; the repository is public
and holds his address; his phone carried a Debug build at the round's end (TestFlight → HITList → Install); a
push from the phone to the Mac was not seen that night; the 72 earlier worktrees (this round's were removed;
about 54 GB free). The next brief number is 161.

### Round 31 (kept for the record; nothing released)

**2026-11-16, evening: round 31 (Fable 5.2 supervisor, no sessions), after George released 0.9.13**
(`dev/briefs/ROUND-31.md`). At his word ("Please do plan the engine's next steps. You may indeed use my iPhone for a
debug build") the engine ran on his iPhone 16 beside this Mac in its own container on Development: **a push wakes
it both ways** (phone to a Mac app in the background; Mac to the phone in about 3 s, in front and in the
background), and a first sync of 5,005 records held the phone's main thread about 1.2 s in all, 65 ms at most at a
time. **The road to switching the engine on is `dev/SYNC-ENGINE.md` section 14**: stage 1 (real devices) is done;
stage 2 (close what can lose or hide a change: seven items, none needing George) is next; his decisions are stage 3
(plain fields recommended for the first live release). On master since 0.9.13, in no release yet and with nothing
a person can see: the engine says in the sync log how long its writes held the main thread (`SyncApplyTimes`), and
a Debug-only `-seedSyncLoad N`. He quoted `release.sh`'s warning about the tasks' container's Development side: it
goes when that side is reset (`xcrun cktool reset-schema --team-id UC8N98H3RT --container-id
iCloud.com.trammells.hitlist`, or the console); he was asked whether to run it from here, and **nobody presses
Deploy Schema Changes there before it is reset**. Open with him: that reset; the 72 merged session worktrees (no
answer yet). The next brief number is 147.

### Round 30 (kept for the record; 0.9.13, released 2026-11-16)

**2026-11-16: round 30 on master for 0.9.13 (Fable 5.2 supervisor, no sessions), the day after George released
0.9.12** (`dev/briefs/ROUND-30.md` has his message, both decisions and the proof). **Flipboard: a switch keeps its
own timing on a Switchboard.** A board's reset is a default: a switch whose repeat is the board's cadence resets with
the board, any other keeps its own days as a loose switch does; grouping a switch changes nothing but where it is
shown; the card has the interval on a board; a new switch on a board starts on the board's cadence. Read from the
switch's repeat (`TaskItem.resetBoard`), nothing new stored, no schema change. **The sync engine has its own iCloud
container**, `iCloud.com.trammells.hitlist.sync`, registered that day on his word, in both apps' entitlements, and
is still switched off (a released build cannot run it): the transport's probe passed 18 of 18 there on CloudKit
Development and two Debug Mac apps synced through it, the first run of the reviewed engine against the service.
Suites on the final tree: core 1047, Mac 2205, iOS 2168, no failures; the Flipboard's UI classes on an iPhone 17
simulator; Release archives of both platforms export, signed with the three containers, and pass the packaging
checks. George releases with `scripts/release.sh --version 0.9.13 --quick`. Nothing to deploy. **Nobody presses
Deploy Schema Changes for the tasks' container (`iCloud.com.trammells.hitlist`) until its Development side is
reset** (round 28's test record types are still there; Reset Environment there is safe at any time). Open: a push
waking the engine (needs a Debug build on a second device, his phone); the rest of section 13 of the design; plain
or encrypted fields (his); the 72 merged session worktrees (about 105 GB; he has not answered). The next brief
number is 147.

### Round 29 (kept for the record; 0.9.12, released 2026-11-15 in the evening)

**2026-11-15, afternoon: round 29 on master for 0.9.12 (Fable 5.2 supervisor, no sessions), which George had not
released** (`dev/briefs/ROUND-29.md` has his message, the crash, the review and its proof). A tapped reminder no
longer crashes the app on iOS 26 (two reports from a friend; the system is answered on the main thread). The sync
engine was reviewed at his word "as a lead Apple developer with a focus on efficient simplicity" and is still
switched off, now by a line no preference can cross (`SyncEngineSwitch.isAvailable`): **it deletes in iCloud only
what was deleted** (each deletion taken down as it is saved; an item merely absent comes back), so the mass-deletion
hold, its numbers and the vouch are gone; a save or a fetch no longer reads the whole store; a lost answer no longer
undoes the person's next change; finding 18 is fixed; the rigs compile into Debug builds only. Suites on the final
tree: core 1046, Mac 2197, iOS 2160, no failures. No schema change. George releases with `scripts/release.sh
--version 0.9.12 --quick`, and can press Reset Environment for the tasks' container's Development side at any time
(it touches no tester's data; **nobody presses Deploy Schema Changes there before it is reset**). Open: his word on
a container of its own for the engine and on the 72 merged session worktrees (about 105 GB); section 13 of the
design; a push waking the engine; the engine on a phone and on real data. The next brief number is 147.

### Round 28 (kept for the record; 0.9.12, prepared the morning of 2026-11-15)

**2026-11-15, round 28 merged for 0.9.12 (Fable 5.2 supervisor), the night George released 0.9.11.** The Theme menu
is put right (Quill in his own sprite on his corner; the Mac's creatures grow with their boxes), the task, Group,
label and filter editors save only what the person changed, and **HITList's own sync engine is on master, switched
off**: `dev/SYNC-ENGINE.md` is its design (read section 13, what is open, before touching it), the contract and the
brain are in `HITListCore/Sources/HITListCore/Sync/`, the app's side in `HITList/Services/SyncEngine/`. Sessions 138
to 142 and agents 143 to 146 are merged (`dev/briefs/ROUND-28.md`; COMMON's Round 28 record has what each found).
Every released build syncs through the mirror exactly as 0.9.11 does; the engine runs only with `-syncEngine own`
on a side store in a Debug build (or `-syncEnginePretend <name>` on a pretend iCloud in a file, which needs no
network). No schema change. George releases with `scripts/release.sh --version 0.9.12 --quick`. **Nobody presses
Deploy Schema Changes for `iCloud.com.trammells.hitlist` until Development has been reset**: the probe left record
types there that must never reach Production (`release.sh` lists them and carries on). Open: his decisions in
section 12, first of all a container of its own for the engine; the review's and the simulation's open findings
(section 13); a push waking the engine; the engine on a phone and on real data; session 142 still waits in its own
window for his word to re-run a probe the supervisor has since run. The next brief number is 147.

### Round 27 (kept for the record; 0.9.11, released 2026-11-15)

**2026-11-14, round 27 merged for 0.9.11 (Fable 5.2 supervisor), the evening after 0.9.10's release stopped at
Apple's Program License Agreement** (nothing was uploaded; George accepts the agreement at
developer.apple.com/account). Briefs 132 to 137 are merged on master (`dev/briefs/ROUND-27.md` has George's
message): the bolt's record check (the supervisor's own), the creatures' pace and their cheer, Flint's blink and
rain, Phase's rain look, Quill's corner, Settings → Calendar with an event's card and Add to Calendar, "short for
Human-In-The-List" in About, and Import from Todoist. 0.9.10 was never uploaded: its notes are in 0.9.11's. No
schema change. George releases with `scripts/release.sh --version 0.9.11 --quick`. Open: his word on a
`CKSyncEngine` engine and on the choices in §7; his three records (Check iCloud… → Send to iCloud; what the mirror
does with them is the first real evidence); 0.9.11 has not run against Production or on a real iPhone;
`Deduplicator`'s tie when two copies share an id and a `createdAt`; an iPad was not looked at this round; Undo of
an added event under write-only access on a real device; everything open from round 25. Details in COMMON's Round
27 record. The next brief number is 138.

### Round 26 (kept for the record; 0.9.10, prepared 2026-11-13 and not released)

**2026-11-13, round 26 on master for 0.9.10 (Fable 5.2 supervisor), the day after 0.9.9 (27) was released.** No
briefs and no sessions: the supervisor alone (`dev/briefs/ROUND-26.md` has George's message, what the running app
showed and what was decided). Sync's marks say only what CloudKit's mirror reports (`SyncSessionGate`); brief 95's
polling of iCloud, its kept index and the comparison that drove the bolt are gone, and so is the hollow bolt's
breath, which cost a fifth of a core in the Mac's toolbar; "Last change" names both directions; Check iCloud… still
compares on request. No schema change. George releases with `scripts/release.sh --version 0.9.10 --quick`. Open:
George's word on the retired 30-second rule and on a `CKSyncEngine` rewrite (§7); the two filters and the label that
are only on his Mac (his to settle in Check iCloud…); why they are only there (they look like the survivors of a
duplicate merge on 2026-10-29 whose other copies were the ones iCloud had: `Deduplicator` trusts that its winner
is in iCloud, and nothing checks); 0.9.10 has not run against Production; the Flipboard's overdue light still
breathes at 30 frames a second while it is on screen (in the content, not the toolbar; the demo's Flipboard reads
0.0% at rest, an overdue light was not measured);
everything open from round 25. The next brief number is 132.

### Round 25 (kept for the record; 0.9.9, released 2026-11-12)

**2026-11-12, round 25 merged for 0.9.9 (Fable 5.2 supervisor), the evening 0.9.8 was held back.** Briefs 127 to
131 are merged on master (`dev/briefs/ROUND-25.md` has George's message): a reminder typed in a task's title works
on a task that has a time, typed now or left there from before (with "tonight", the zero-before family, Review
Inbox, "starting <day>", "No date" and Claude's `update_task` put right by the same scan); Flint the gryphon cub in
Gargle's place; Phase's black eyes on his see-through body, looking at the snow; Nod's canopy floating; Tuck asleep
with a line mouth; and the creatures' new seats on the theme boxes. 0.9.7 and 0.9.8 were never uploaded: their
sections in `CHANGELOG.md` became 0.9.9's. No schema change. George releases with
`scripts/release.sh --version 0.9.9 --quick`. Open: George's eye on the choices in §7; the Shared Task editor reads
no quick-add phrases; a row scrolled by trackpad and shift-wheel on a real Mac; the Duo's inner display (CoreDeviceService); "Shave" (round 20). Details in COMMON's
Round 25 record. The next brief number is 132.

### Round 24 (kept for the record; 0.9.8, prepared and not released)
Briefs 121 to 126: rain as blue water on all eight (beads, a drop that runs off, a puddle, a rain still asleep),
Phase see-through with opacity in his moves, the engine's glow, fade and thinning, Glim's lantern alight, Tuck
asleep at rest and in a puddle in the rain, Quill's 0.9.6 face, Nod's two-pixel eyes, Button on the floor of his
swatch; and the Flipboard's Switchboards as sideways rows on panels with lights, the ungrouped switches folding
away, the add jitter fixed. Details in COMMON's Round 24 record.

### Round 23 (kept for the record; 0.9.7, prepared and not released)

**2026-11-12, round 23 merged for 0.9.7 (Fable 5.2 supervisor), the morning 0.9.6 (26) was released.** Briefs 116 to
120 are merged on master (`dev/briefs/ROUND-23.md` has George's message): Glim as 0.9.5 drew him with small
touches, Gargle awake as his night sprite, Phase a floating sheet, Tuck asleep with his eyes hanging low, Quill's
old face on his tabby coat, and weather that reads at a glance (Nod's umbrella, Button's cap, Gargle's wing, deeper
powder). Hush is pinned. Drawings only: no engine, layout or schema change. George releases with
`scripts/release.sh --version 0.9.7 --quick`. Open: George's eye on each sketch he was sent; the Duo's inner
display (CoreDeviceService); "Shave" (round 20). Details in COMMON's Round 23 record. The next brief number is 121.

### Round 22 (kept for the record; 0.9.6, released 2026-11-12)

**2026-11-12, round 22 merged for 0.9.6 (Fable 5.2 supervisor), before nine in the morning after 0.9.5 was sent back.**
Briefs 109 to 115 are merged on master (`dev/briefs/ROUND-22.md` has George's message): Button as 0.9.4 drew him,
standing; Phase a cloth ghost; Gargle a small dragon; Hush, Quill and Glim improved; Tuck asleep on its stalks; snow
as powder in three inks; and room around the words in quick add, the editor, every picker, the Flipboard, Browse and
Review Inbox, with tests that measure it. 0.9.5 was never released, so 0.9.6's notes carry round 21 as well. No
schema change. George releases with `scripts/release.sh --version 0.9.6 --quick`. Open: the Duo's inner display has
not been seen for real (CoreDeviceService); "Shave" (round 20). Details and what was never seen running are in
COMMON's Round 22 record. The next brief number is 116.

### Round 21 (kept for the record; 0.9.5, prepared and not released)

**2026-11-12, round 21 merged for 0.9.5 (Fable 5.2 supervisor), overnight after 0.9.4 (25) was released.** Briefs 103
to 108 are merged on master (`dev/briefs/ROUND-21.md` has George's message): creatures whose idles are their own,
Button redrawn small and standing, Gargle redrawn perched with his tail behind the bar (the format's "behind" layer),
each creature's name under its theme, and the iPhone Duo: the outer display's bar column, its cards and pickers, a
companion on its tab island, and the inner display's sidebar search, hinge and board (seen only on a stand-in). No
schema change. George releases with `scripts/release.sh --version 0.9.5 --quick`. Open: the Duo's inner display
has not been seen for real (CoreDeviceService); why "Shave" was on the iPhone and not the Mac (round 20; Check
iCloud… on each device would name it). Details, leftovers and what was never seen running are in COMMON's Round 21
record. The next brief number is 109.

### Round 20 (kept for the record)

**2026-11-11, round 20 merged for 0.9.4 (Fable 5.2 supervisor), the afternoon after 0.9.3 (24) was released.** Briefs
95 to 102 are merged on master (`dev/briefs/ROUND-20.md` has George's message): the bolt's 30-second rule with the
app's own check of iCloud and a record-by-record Check iCloud…; companions that idle every few seconds and sit on
the "+"; Button, Phase and Gargle in place of Posy, Mallow and Smudge; the repeat menu, Custom… and a Repeat button
in the date picker; "starting", weekday lists and a quick add guide; the Flipboard's empty board, card, drag and
Duplicate; the Mac's Settings button and the sweep's eighteen items. No schema change. George releases with
`scripts/release.sh --version 0.9.4 --quick`. Open: why "Shave" was on the iPhone and not the Mac (both logs are in
`build.noindex/logs/`; session 95 was sent back to read them). Details, leftovers and what was never seen running
are in COMMON's Round 20 record. The next brief number is 103.

### Round 19 (kept for the record)
Briefs 82 to 94, overnight, for 0.9.3: a companion for each of the eight themes with idle routines and the weather
shown on the creature; the location asked once and weather on by default; a date with no time kept on its day in
every zone (rewritten only where the device can vouch for it, after a backup, behind `DayAnchor.isEnabled`); Settings
as one short screen and pages; the share extension; a second pair of eyes on the date change, a screen-by-screen
sweep and an accessibility pass. `dev/briefs/ROUND-19.md` has George's four messages of the night.

### Round 18 (kept for the record)

**2026-11-11, round 18 merged for 0.9.2 (Fable 5.2 supervisor).** Briefs 79–81 are merged on master: four
companions (Nod, Quill, Hush, Pip), one per theme and mostly still; the weather for them through WeatherKit, off by
default; widgets that complete a task and keep it checked until iCloud has it. No schema change. A Release archive
and export of both platforms pass `release.sh`'s checks with the WeatherKit entitlement. George releases with
`scripts/release.sh --version 0.9.2 --quick`, and ticks WeatherKit under App Services for `com.trammells.hitlist` in
the developer portal (no rebuild needed) for the weather to answer. Details and leftovers in COMMON's Round 18
record. Next: George's feedback; the other four themes' companions. The next brief number is 82.

### Round 18 as briefed (kept for the record)

**2026-11-11, 0.9.1 (22) released; round 18 briefed for 0.9.2 (Fable 5.2 supervisor).** George's notes on 0.9.1
(`dev/briefs/ROUND-18.md`): the companions must be still by default and rare, one per theme in one place per
platform, asleep at night and dressed for the weather, with two more critters; widgets must complete tasks and keep
a checked row until iCloud has it. Briefs 79 `companion-cast` (max), 80 `weather` (high), 81 `widget-completion`
(xhigh) run as three Opus sessions. 0.9.1's CI failure was a type-check timeout on the runner's older Swift, fixed.
After the merge: archive and export with the new entitlements before the hand-over. The next brief number is 82.

### Round 17 (kept for the record)

**2026-11-10, round 17 merged for 0.9.1 (Fable 5.2 supervisor).** Briefs 74–78 are merged on master: widgets (the
app's first extension), the motion audit and its repairs, two original pixel companions (Nod and Quill), calendar
events (off by default) and a sync bolt with inertia. No schema change. A Release archive and export of both
platforms pass `release.sh`'s checks, the new extension ones included. George releases with
`scripts/release.sh --version 0.9.1 --quick`. Details and leftovers in COMMON's Round 17 record. Next: George's
feedback on the widgets and the companions; a friend's screenshot on macOS 27.2 is still owed. The next brief
number is 79.

### Round 17 as briefed (kept for the record)

**2026-11-10, 0.9.0 (21) released; round 17 briefed for 0.9.1 (Fable 5.2 supervisor).** George released build 21 and
asked for 0.9.1: widgets, everything that moves, pixel companions, and the roadmap's forgotten items. Briefs 74–77
(`dev/briefs/ROUND-17.md`) run as four Opus sessions: 74 `widgets` (xhigh), 75 `motion-polish` (xhigh), 76
`companions` (max), 77 `calendar-events` (high). `dev/ROADMAP.md` was rewritten (now, next, parked, shipped) and is
the supervisor's alone from here on. The companions are original characters: George named three that belong to other
people, and the app and this public repository ship none of them (§7). No schema change this round. After the merge
the supervisor must prove a Release archive and export still work with the widget extension before handing over the
release command. The next brief number is 78.

### Round 16 (kept for the record)

**2026-11-10, round 16 merged for 0.9.0 (21) (Fable 5.2 supervisor).** Briefs 70–73 ran as four Opus sessions at once
and are merged on master: the Mac's chrome drawn by us for macOS 27 (a friend's 27.2 drew 0.9.0 (20) with a grey
selection, a dark band behind the first header and filled toolbar glass; nothing here runs 27, so the friend's next
screenshot is the check), monthly and yearly repeats in quick add, Switchboards (schema V6, pushed to CloudKit
Development by the supervisor; George deploys it), Browse's last row and swipe to delete, the bolt's coin spin. Notes
are per build now (§6). Details and leftovers in COMMON's Round 16 record. Next: the friend's screenshot of build 21 on
macOS 27.2, George's word on the Switchboard choices, and whether to own the sidebar's shape (our own split view).
The next brief number is 74.

### Before round 16 (kept for the record)

**2026-11-10, 0.9.0 (20) released; handed to a Fable 5.2 chat.** George released 0.9.0 on both platforms. Both builds
sat in Beta App Review because 0.9.0 was a new version for the external (public-link) group. The friends are now
internal testers, and the version stays 0.9.0 from here on (§6). George's and a friend's notes on 0.9.0 are queued
in `dev/briefs/ROUND-16.md`, with what the Opus supervisor found first:
- **A friend's Mac looks different.** Same build; most likely a newer macOS than George's 26.7.1, so ask for his
  version first.
- **Switchboards and routine switches:** schema V6, and George deploys.
- **Monthly quick-add phrases.**
- **Browse:** its bottom button behind the home bar, and swipe to delete a Group.
- **The bolt's twirl** as a coin spin.

No brief is written yet; the next number is 70.

**2026-11-08, round 15 merged as 0.9.0 (Opus supervisor).** Six sessions at once (briefs 64–69: Shared Tasks as one
Group, the editor's quick add, the Mac's toolbar and sidebar search, type, the bolt's slam, the Flipboard's add card),
after the supervisor's fix for the Mac's invisible picker cards (with the Xcode 27.2 SDK a SwiftUI content view draws
over an AppKit view added inside it; `PickerLayerHost` now lives in the window's frame view). That fix was 0.8.2, never
uploaded; its notes fold into 0.9.0. George's last tweaks, by the supervisor: the Mac "+" drawn like the Confirm pill,
tips hanging outside the quick-add card and closing on any tap, the Flipboard's lights staying on their switches with
tiles of one size (a forked helper). New for step 8: `HITListUITests/ScreenTourUITests` screenshots every main iPhone
screen (`TEST_RUNNER_HITLIST_TOUR=1`, see its header). A Debug Mac app may open no window (it restores the real app's
saved state): launch it with `-ApplePersistenceIgnoreState YES`. Next: George's and the friends' notes on 0.9.0; two
Apple accounts sharing.

**2026-11-08, round 14 merged as 0.8.1 (Fable).** 0.8.0 shipped an Inbox George called a mess (a small title that was
a button, two filter-looking controls, "Inbox" twice, two fonts in one header) because the supervisor merged brief 57
without opening the Inbox. Round 14 (briefs 61–63) put it right: large titles, one view-options control, Sort by
Priority/Group/Date, filters in Browse's search field, Groups first in Browse; shared tasks are rows in Today, Upcoming
and the Inbox (`ListRow`, `SharedRows`) with a Shared section in the Mac sidebar; the Duo's outer display has larger
rows and a roomier island; leaving a tab resets it. §4 step 8 now requires the screenshot pass and the screenshots in
the hand-over; §7 holds the rules. Next: George's feedback on 0.8.1; two-account shared tasks with a friend.

**2026-11-07, round 13 merged (Fable).** Briefs 57–60 (Groups, tab motion, Flipboard intervals, Review Inbox) ran as
four Opus sessions at once and are merged on master as **0.8.0**, together with the day's fixes (the iPad-on-Mac opt-out,
the schema seed and preflight check, the watchdog). George deployed the three fields and switched the Friends group's
iPad-on-Mac setting off before the round. Flipboard rule now: a green switch is on the board only; a red one is in Today
and the Inbox as today's task until flipped; Upcoming shows none; `@flipboard` in a query opts out. The Inbox and Today
group by Group or priority (`GroupedOrdering`), the Inbox has a filter (a query built by chips), iPhone titles are
menus of Groups and labels. Review Inbox takes only undated, ungrouped tasks as a swipe card (`InboxReview`,
`InboxReviewSwipe`). Details and the leftovers in COMMON's Round 13 record. Next: George's own feedback on 0.8.0.

**2026-11-07, the friends' first week (Fable).** The first friend on a Mac installed the iPad build from TestFlight
(the Friends group allowed iPhone and iPad apps on Apple silicon Macs; the iOS build now opts out and the group
setting goes off), and his sync stopped at the first flip of a switch: `TaskItem.deadline`, `locationName` and
`flipPeriodStart` had never reached either CloudKit environment (`-seedSampleData` did not set them; the drift check
is blind to a field missing from both). Fixed on master: the seed carries every optional field, `CloudKitSchemaTests`
pins that and checks Production during `release.sh`'s preflight, the watchdog ignores TipKit's saves (its
`Core*Record` entities post `ModelContext.didSave` too), the sidebar's "Preview" badge yields, `-seedDemoData` fills a
side store for screenshots (the README has them). George deploys the three fields. Round 13
(`dev/briefs/ROUND-13.md`; briefs 57–60: Groups, tab motion, Flipboard intervals, Review Inbox) is written and waits
for George's word on who runs it. The notes for the next version are under `## 0.7.2`.

**2026-11-05, repository tidied for public view (Fable).** The repo is public and read by people who do not
know the project. Process docs moved under `dev/` (this file, `ROADMAP.md`, `DESIGN.md`, `briefs/`); `CLAUDE.md`
points here. `README.md` is for readers: what the app is, how it is put together, how to build, test and release.
Keep it short and current when a round changes any of that, and keep round history out of it. Removed (all in
history before `v0.7.1`): `TESTFLIGHT.md`, `scripts/session.sh`, `scripts/sdk_session.py`, `server/`,
`BackupService.swift`, `Keychain.swift`. CI: `TaskActions.toggleCompletion` takes `now:`, so the Claude tool test
no longer depends on the wall clock (it failed on the UTC runner the moment UTC passed the date the test
hard-coded, and would have failed locally a day later, stopping `release.sh`'s preflight). Never compare a
hard-coded date with code that reads `Date()`: inject the clock. A red run on master is a real failure until the
log says "not acquired by Runner". Actions are on current majors and every master commit gets its own run.
Commit subjects on this repo say what changed and why in one line; no session or round narrative.

Round 12 (briefs 53–56) finished the Friends build, released as **0.7.1 (17)**: 0.7.0's release stopped at the Shared
Tasks container's schema check (only the task container had been deployed), so nothing shipped and its notes ship as
0.7.1 with George's last fixes. The Mac's Send Beta Feedback copies the feedback address and shows the card, never
Mail (iPhone and iPad still start a mail). The bolt strikes only as a "you're good to go": the first good sync after
launch, after a minute or more away, or after a minute or more of sync trouble (`BoltStrikeGate`; on the Mac an import
follows activation within about a second, so the strike on return is prompt). The 26 merged session worktrees were
removed (17 GB). Details in COMMON's Round 12 record; round 11's open items below were fixed in round 12. Next:
the friends' TestFlight feedback.

Round 11 (briefs 47–52) is merged for 0.7.0 (17), which shipped as 0.7.1: highlights on native text views (Backspace removes a highlight
first; steady Mac pointer), `!15m` = from now with schema V5 `TaskItem.reminderDate` (George deploys it), Extras and a
switched-off Claude integration, the iPhone Duo's side tab island and creaky hinge, the Shared Tasks preview on its
own container `iCloud.com.trammells.hitlist.shared` (George deploys its schema too; `release.sh` now checks both
containers), TipKit tips, Spotlight, Mac Settings polish, dead-file cleanup. Supervisor follow-ups: reminder taps open
their task (`IntentRouter`), side-store Debug runs keep their own settings suite, the launch no longer waits on the
push service (27.7 s black screen after a cold boot → 2.4 s), and `HITListUITests` (`scripts/test.sh ui`).
Tools now: `scripts/window-shot.sh` and `scripts/window-drive.sh` (George granted screen recording and
Accessibility on 2026-11-05) let any session see and drive its own Debug Mac app; XCUITest drives the iPhone app with
no panel permission. Open items: COMMON's Round 11 record, plus a board card's meta line truncating ("5:38…", "S")
when a reminder bell joins it, and an intermittent iOS focus-release test (`testFocusFollowsTheOwnerBothWays`).

## 8a. Round 10 state (kept for the record)

Round 10 (briefs 39–46) is merged for 0.6.0 (16), no schema change: the Mac board's inline add card, the profile
top-left (Mac sidebar, iPhone Browse), Flipboard rightmost again, quick-add polish, account-switch hygiene and sync
hardening, the Claude connector (`hitlist-mcp` helper inside the Mac app, label-based privacy, `docs/connect-claude.md`
at /claude/), App Intents (Siri, Shortcuts), holiday effects and the rare sky whale, and iPhone Duo layouts (outer
display = tabs, inner = sidebar shell with an editor column). Open items are in COMMON's "Round 10 record". Shared
Tasks was deferred on purpose: SwiftData has no CloudKit shared-database support, so it means Core Data + CKShare,
a round of its own. George has not yet invited friends (TestFlight external group, Beta App Review).

## 8b. Round 9 state (kept for the record)

Round 9 (briefs 34–38) is merged for 0.5.0 (15): Settings → Account with a synced `Profile` (schema V4, in
CloudKit Development until George deploys it), the privacy policy on GitHub Pages
(https://aeronyx.github.io/HITList/privacy/, from `docs/`; the repo is public since 2026-11-04), the iPhone tabs
Inbox · Today · Flipboard · Upcoming with Browse behind the magnifying glass, the taller editor and bigger
Confirm, superseded quick-add phrases and joined highlight boxes, and the Mac Upcoming board. 0.5.0 is the first
build meant for friends as external testers (Beta App Review). Open small items: tapping the dimmed list above
an editor with typing blocks the close without asking Discard (iOS reports no dismiss attempt); the Mac board's
cards use the 13 pt row title (`TaskRow` fixes it); the Mac Confirm pill stayed 34 pt. ROADMAP has a row per
brief through 38. Starting sessions: the app refuses `start_session` with "user_asked" on a turn opened by a
background task or another session's note, so start a round's sessions on a turn George began, or propose
them as cards ("own_initiative") for George to click. Sessions ask George for simulator tap access in their
own panel; tell George to grant it when they ask.
