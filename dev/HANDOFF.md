# HITList handoff (2026-12-27)

For the chat that takes over as HITList's supervisor: an Opus 5.6 chat from this date (a Fable 5.2 chat ran rounds 16
to 40). This page is the short way in. The handbook, `dev/SUPERVISOR.md`, has the reasons and the detail, and wins
wherever the two differ. When a round ends, bring "Where things stand" and "Open" below up to date with the handbook's
section 8.

## Read, in this order

1. This page.
2. `dev/SUPERVISOR.md`, sections 1 to 3 (the app and George, the environment, the rules that must never break), 6
   (releases), 7 (what he has decided: never re-ask) and 8 (where things stand). Sections 4 and 5 (a round step by
   step, who owns which files) when you start a round. Everything from "8-39" down is history: open one when you need it.
3. `dev/briefs/COMMON.md`: its two top sections, the Round 42 record and the Round 41 block and record. Every delegated session
   reads this file, so a rule for them goes there.
4. `dev/briefs/ROUND-42.md` (the last round: what was asked, decided, proven and left open), then `ROUND-41.md` for
   what it inherited.
5. `dev/SYNC-ENGINE.md` only for sync work (section 14 for the friends' move).

The memory folder loads into every session in this folder and holds the same rules in shorter form.

## Where things stand

- **1.0.0 (build 38) is released** (2026-12-27; tags `v1.0.0` and `build-38`, pushed) and on George's Mac and iPhone. That afternoon they brought
  everything over from Todoist for the last time ("Import successful"): **HITList is their main app now**, with Todoist kept a few weeks as a
  fallback. Friends get 1.0.0 from TestFlight.
- **1.0.1 is on master, not released** (round 42, `dev/briefs/ROUND-42.md`): HITList as a connector of the Claude account, for Claude Duet, claude.ai and
  Claude's phone apps, through George's own relay; eleven tools; filters that know deadlines. Nothing of it is live until George redeploys the
  relay (`cd relay/stream-inbox && ./setup.sh`, Return at its three questions), releases, and connects it (the steps are in `ROUND-42.md`). The first
  release run stopped on a test that George's mouse had touched; mended and pushed the same evening. Before the next run they sign in to Xcode again
  (Settings… → Accounts): a build of ours made it drop the account, and `release.sh` checks that first now.
- George's Mac runs macOS 27.2.1 with Xcode 27.2; his phone is an iPhone 16. Both run TestFlight builds, and so do a
  few friends (internal testers, on iOS and macOS 26 or 27).
- The next brief is 228, the next round 43, the next release 1.0.2 (each release adds 0.0.1).
- **Finished and waiting on a branch**: `after-1.0/217-sync-told-inserts` (the engine told which rows a save inserted; only a
  large import gains by it; it wants the two reviewers of any change to how a store moves).
- **CI**: green on `4698501b` (1.0.0, macOS 26); look at the run of the last push. It takes half an hour once GitHub has a machine, which it often has not: a run that failed with no
  step run is started again (`gh run rerun`), not investigated.
- **Not known here**: Duet itself, claude.ai and Cloudflare with the connector (nobody but George can sign in to them); how the editor feels at
  his own typing speed on his iPhone.

## Open

1. **His friends move to the new sync engine.** It is built to be forced: one `HLRollout` record that he makes in the
   CloudKit Console, and each device then backs up, moves itself and merges. Owed first: every device of every friend on
   0.9.23 or later, and one rehearsal on iCloud's Development side with his iPhone as the second device, with him near. He
   has said he will wait until that is ready. 1.0 does not wait for it.
2. **Choices made for him, his to reverse**: `ROUND-42.md`, `ROUND-41.md` and `ROUND-40.md`, "Decided by the supervisor".
3. **Left for later**: `ROUND-42.md` and `ROUND-41.md`, "Left open". First of it: quick add's sub-task lines at speed, typing dropped from an
   open Mac card by ⌘N or another list, brief 217, Quill's sprites (iterate, never redesign).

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
  agents are for work that is truly parallel.
- Tell him ahead of anything that could wipe or fail to carry a tester's data.

## What stops you (the handbook's section 3 and COMMON have the reasons)

- **The repository is public**: no e-mail address, surname, home path, device id, tester's name, account id, secret
  or real task title in a tracked file or a commit message. Never change the git identity.
- **The real app and its store**: never quit or open `/Applications/HITList.app`; never read
  `~/Library/Group Containers` from a shell. Every app you launch names a store of its own (`HITLIST_STORE_SUFFIX`,
  `-disableCloudKit YES`, and on the Mac `-ApplePersistenceIgnoreState YES`).
- **System dialogs and permissions are his.** macOS 27 asks before a window capture: until he says he allowed it, read
  the Mac app by hosted tests and by Accessibility, with no screen captures.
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
`scripts/test.sh core macos ios` and the UI classes the round touched on an iPhone 16 simulator. Write the notes:
`CHANGELOG.md` gets `## X.Y.Z` unstamped, What's New gets an entry and `SettingsTests` its pin, then `ROUND-NN.md`,
the record in `COMMON.md`, `ROADMAP.md`, the handbook's section 8 and the memory. Hand over
`scripts/release.sh --version X.Y.Z --quick` and the push. An update of his OS or Xcode is a release event: run the
release's preflight suites on it before you say a build is ready.

Sign your commits with the attribution line your session gives you (your own model's name).

## Tools left behind

- `scripts/connector-e2e.sh` (the relay, HITList and a pretend Claude, together, on this Mac).
- `scripts/test.sh core|macos|ios|ui` (`SIMULATOR`, `HITLIST_TEST_LOGS`); `scripts/window-shot.sh` and
  `window-drive.sh` (captures of a Debug Mac app: waiting on the dialog above).
- The last supervisor's notes folder,
  `~/Library/Application Support/Claude/side-session-notes/local_8995b93d-4779-400a-855f-77db7b4e0b1d/`:
  `tools/ax.swift` (reads a Mac app under `build.noindex` by Accessibility: its toolbar, a press by label, the tree),
  `tools/proof-round-40.sh`, and `round-40/` (the proof's logs, pictures, the reviewers' unmerged tests as diffs).
