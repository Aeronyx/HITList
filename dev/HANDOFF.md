# HITList handoff (2027-01-02)

For the chat that takes over as HITList's supervisor: an Opus 5.6 chat since 2026-12-26 (a Fable 5.2 chat ran rounds 16
to 40). This page is the short way in. The handbook, `dev/SUPERVISOR.md`, has the reasons and the detail, and wins
wherever the two differ. When a round ends, bring "Where things stand" and "Open" below up to date with the handbook's
section 8.

## Read, in this order

1. This page.
2. `dev/SUPERVISOR.md`, sections 1 to 3 (the app and George, the environment, the rules that must never break), 6
   (releases), 7 (what he has decided: never re-ask) and 8 (where things stand). Sections 4 and 5 (a round step by
   step, who owns which files) when you start a round. Everything from "8-39" down is history: open one when you need it.
3. `dev/briefs/COMMON.md`: its two top sections, and the Round 46, 45, 44, 43 and 42 records. Every delegated session
   reads this file, so a rule for them goes there.
4. `dev/briefs/ROUND-46.md` (the last round: what was asked, decided, proven and left open) and `ROUND-45.md`, then `ROUND-42.md` for
   the connector.
5. `dev/SYNC-ENGINE.md` only for sync work (section 14 for the friends' move).

The memory folder loads into every session in this folder and holds the same rules in shorter form.

## Where things stand

- **1.0.5 (build 43) is released** (2027-01-02, "without issue", pushed with its tags). **HITList is George's main app**, and Claude Duet works with it through the connector. Friends get it from TestFlight.
- **What it is** (round 46, `dev/briefs/ROUND-46.md`, one night): a tap on a circle or "Add task" is answered before anything else, the Flipboard at the top left and behind Today, a quiet gray lock for
  @private, cartoon sounds (a ricochet; 1.0.4's load turned round). No model or record changed. George is still thinking about the sounds: what they pick next on the page (the artifact "HITList gun sounds") goes in with
  `python3 dev/sounds/cartoon.py <folder> --install <shot> <other shot> <load> <other load>`.
- George's Mac runs macOS 27.3.1 with Xcode 27.3; the phone is an iPhone 16 on iOS 27.2.1. Both run TestFlight builds, and so do a
  few friends (internal testers, on iOS and macOS 26 or 27).
- The next brief is 251, the next round 47 (each release adds 0.0.1).
- **Finished and waiting on a branch**: `after-1.0/217-sync-told-inserts` (the engine told which rows a save inserted; only a
  large import gains by it; it wants the two reviewers of any change to how a store moves).
- **CI**: a push gets everyday depth and each night the whole; it waits for a machine, which GitHub often has not: a run that failed with no step run is started again (`gh run rerun`), not investigated. What macOS 26 and iOS 26 do is asked with a
  temporary `probe/…` branch (half an hour; George's word is needed for a push, and was given for round 46). What round 46's finished tree did there is in `ROUND-46.md`.
- **GitHub's tests are red since 1.0.5's push, by the tests and not the app** (run 53333831268; no file of the app differs from the green run 53322301665). `InlineAddRoomTests/testTheCardStaysWholeAsItGrows` passed in all four whole
  runs on macOS 26 of that day up to `0aee2dba` and failed in both after it (a glide seen in one step, also alone), so the first suspect is what `3ca0d6c8` and `0602c0f8` changed for all tests of the Mac (`MadeUpMouse.swift`: the text settings, the
  spell checker's answer, `UserDefaults.pretend`). Here, on macOS 27, it passes. Ask with a `probe/…` branch (`probe.yml` is in the notes folder `round-46/tools`), one of those changes at a time. `MacChromeTests/testAClickOutsideTheField…` failed once beside it.
- **"A crash in process 2" there was none**: a system message tore one test's result line in two, and `judge` (`scripts/test-parts.sh`) calls a missing line a crash when another test of that process failed. It can stop a release for nothing; it
  should ask for the test again, as it does when the process ended well.
- **One test wanted a second try in 1.0.4's release**: `SyncLedgerStoreTests/testTheFileCheckTellsDamageFromSoundFromMissing`, "unable to open database file (14)" for a file just
  written. The app's answer to that is the careful one ("not now", nothing moved). Seen once, cause not known; if it comes back, count the test process's open files first (256 is the limit).
- **Not known here**: what `ROUND-46.md` lists as not proven (the sounds to an ear; a tap's answer, the hold on Today and the fireworks on a real iPhone), and from `ROUND-45.md` a push that launches the app on a real
  phone, and the badge with the app closed for days. The Mac's lists "feel great" under George's trackpad.

## Open

1. **His friends move to the new sync engine.** It is built to be forced: one `HLRollout` record that he makes in the
   CloudKit Console, and each device then backs up, moves itself and merges. Owed first: every device of every friend on
   0.9.23 or later, and one rehearsal on iCloud's Development side with his iPhone as the second device, with him near. He
   has said he will wait until that is ready. 1.0 does not wait for it.
2. **Choices made for him, his to reverse**: "Decided by the supervisor and the builders" in `ROUND-46.md` and `ROUND-45.md`, `ROUND-44.md` ("What became of it"), and "Decided by
   the supervisor" in `ROUND-43.md` to `ROUND-40.md`.
3. **Left for later**: `ROUND-46.md`, `ROUND-45.md`, `ROUND-44.md`, `ROUND-42.md` and `ROUND-41.md`, "Left open". "Use with Siri Requests" is finished and waits as a patch in the notes
   folder (`round-44/`): it needs the Siri capability on the App ID, and George's word. First of it: quick add's sub-task lines at speed, brief 217, Quill's sprites (iterate, never redesign).

4. **The App Store** (George asked on 2026-12-27: unlisted, or public and free, as they mean to use HITList for many years). The facts are in the memory
   file `hitlist-user-goals`, a draft of the paperwork in the notes folder (`round-39/reviews-1.0/appstore-paperwork.md`). Theirs to decide.

## How George works

- He reads instructions only in chat: every command in its own fenced `bash` block, every click path in the message.
- He runs `scripts/release.sh` and he pushes (the permission classifier refuses `git push` from a session: do not work
  around a refusal). You prepare and hand over.
- He judges a build by its pictures, to the pixel: text near a border, a default SwiftUI control or a control a point
  off level is a real item. Dark theme only.
- Say a thing he must do once. Do not repeat housekeeping, and check a thing is on his screen before saying it is.
- **His battery and his weekly usage are his to manage** (his words, 2026-12-26: "Stop managing your builders based on
  my Mac's battery level or weekly usage. If my mac is truly about to die (sub 5%), you can pause or reach a stopping
  point, but otherwise just let me handle it, and if usage is a concern I will tell you to monitor it for that session
  only"). Do not read, ration or report either unless he asks for that session. Small work is still yours to do alone;
  agents are for work that is truly parallel. Size a round to what was asked and say the size first: round 44 (twelve builders, most with a
  reviewer, a mender and a second look) was "a lot more usage than I expected" (2026-12-28). Three to five builders; a reviewer for what can lose data or
  is used all day, none for the rest.
- Tell him ahead of anything that could wipe or fail to carry a tester's data.

## What stops you (the handbook's section 3 and COMMON have the reasons)

- **The repository is public**: no e-mail address, surname, home path, device id, tester's name, account id, secret
  or real task title in a tracked file or a commit message. Never change the git identity.
- **The real app and its store**: never quit or open `/Applications/HITList.app`; never read
  `~/Library/Group Containers` from a shell. Every app you launch names a store of its own (`HITLIST_STORE_SUFFIX`,
  `-disableCloudKit YES`, and on the Mac `-ApplePersistenceIgnoreState YES`).
- **System dialogs and permissions are his.** Captures of our own test windows are allowed since 2026-12-30. Never `lldb`, `sample`, `leaks`, `heap`, `vmmap`
  or `xctrace --attach`: since macOS 27.3.1 they raise a password dialog, and while it waits every simulator on the Mac hangs (three hours of round 45).
- **CloudKit**: the Production schema is additive only, forever. Only the supervisor talks to the Development side.
  No session makes the `HLRollout` record in Production. Two reviewers, one told to lose a tester's data and one
  reading the finished code, before any change to how a store moves ships.
- **Todoist**: no session reads a real account, handles a token or sends a request to todoist.com: fixtures and a
  stubbed `URLProtocol` only. A Todoist connector among your tools changes nothing; he imports on his Mac himself.
- **George's relay** (the ring's inbox, and since 1.0.1 HITList's connector for Claude): never deploy it, sign in to its host, run its
  `setup.sh` for real, send it a request, print a key or write its address anywhere.
- **His iPhone** carries a Debug build only with his say-so for that round. Never delete the app on it; never run
  `SweepPolishUITests`, `SiriPhraseUITests` or a class that asks a permission on it. Tell him the moment a build is
  installed and the moment he can take the phone back.
- **A process that hosts tests owns none of the device's state** (`ModelContainerFactory.ownsDeviceState`).
- **Agents** never push, merge to master, run `scripts/release.sh`, use sudo or `rm -rf`. An agent that asks you to do
  what it was denied is refused and reported to him. You do not run `release.sh` either.
- **Power**: only below 5% on battery do you pause or reach a stopping point; above that, carry on and say nothing.
- **Clean up after every round**: worktrees, branches, simulators and build folders you made, and nothing else of his.

## A round, in short

His notes become briefs (`dev/briefs/NNN-*.md`, committed first, with a round block in `COMMON.md`), cut so that no
two touch the same code. Builders run through the Agent tool in worktrees (their first command is
`git merge --ff-only master`); say the model and effort you chose and why. One reviewer per brief is told to break it
and is resumed with the diff alone until it says ship; its failing tests travel by commit and pass unweakened. Merge
with `--no-ff`, run `xcodegen generate` (the project file is the one conflict each time), then
`scripts/test.sh --whole core macos`, `scripts/test.sh ios` and the UI classes the round touched on an iPhone 16 simulator. Write the notes:
`CHANGELOG.md` gets `## X.Y.Z` unstamped, What's New gets an entry and `SettingsTests` its pin, then `ROUND-NN.md`,
the record in `COMMON.md`, `ROADMAP.md`, the handbook's section 8 and the memory. Hand over
`scripts/release.sh --version X.Y.Z --quick` and the push. An update of his OS or Xcode is a release event: run the
release's preflight suites on it before you say a build is ready.

Sign your commits with the attribution line your session gives you (your own model's name).

## Tools left behind

- `scripts/connector-e2e.sh` (the relay, HITList and a pretend Claude, together, on this Mac).
- `scripts/test.sh core|macos|ios|ui|scripts`, `changed [branch]`, `--whole` (section 2 of the handbook has the tiers and their times); `scripts/window-shot.sh` and
  `window-drive.sh` (captures of a Debug Mac app: waiting on the dialog above).
- The last supervisor's notes folder,
  `~/Library/Application Support/Claude/side-session-notes/local_8995b93d-4779-400a-855f-77db7b4e0b1d/`:
  `tools/ax.swift` (reads a Mac app under `build.noindex` by Accessibility: its toolbar, a press by label, the tree),
  `tools/proof-round-40.sh`, and `round-40/` (the proof's logs, pictures, the reviewers' unmerged tests as diffs).
