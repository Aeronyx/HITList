# 225: break HITList's side of the connector (round 42)

You did not build this. Your job is to find what is wrong with it before it goes into the app George has used for all their tasks
since today. Read `dev/briefs/COMMON.md`, `dev/briefs/ROUND-42.md` (the contract), then the code: `git diff 47391801 --
HITListCore HITList HITListTests docs`, first of all `ConnectorProtocol.swift`, `ClaudeAccountConnector.swift`,
`ClaudeAccountCopy.swift`, `ClaudeAccountGroups.swift`, `ClaudeAccountWords.swift`, and the changes in `StreamInbox.swift`,
`StreamInboxClient.swift`, `SyncAppDelegate.swift`, `HITListApp.swift`, `ClaudeIntegration.swift`, `ClaudeSettingsSection.swift`.

Another session is writing the tools behind it (`ClaudeTools.swift`, `ClaudeToolHandler.swift` and their files): leave those alone, and take
`ClaudeSettings.mayOrganize` as a stand-in. The relay (`relay/stream-inbox/`) has a reviewer of its own.

## What to go after

1. **The app itself.** With the connector off, and for a friend who has no relay, is anything different at all: at launch, on the main
   thread, in the background, in Settings? With it on: launch, typing, scrolling and the battery of a Mac on which HITList runs all day,
   and of an iPhone; a store of 5,000 tasks; a copy made after each run of changes.
2. **The socket's life.** The Mac asleep and awake, a lid closed for a night, Wi-Fi to nothing to another network, a relay that is
   down, restarts, answers rubbish or says nothing; the switches going off and on at every step; two copies of HITList on one Mac.
   Can it end up shown as ready and not be, stay closed for ever, open two sockets, or ask without end?
3. **The iPhone.** The push that wakes it, in the background and in front, one after another, with the ring's own among them; the
   seconds iOS gives and what still has to happen in them (iCloud); an app the person opens or leaves in the middle; a phone
   locked since its restart, whose Keychain can't be read.
4. **A change done twice, not at all, or said to be done when it wasn't.** `ConnectorSession`, `answered`, `moment(now:)`.
5. **What leaves the device.** Hidden tasks, their names in errors, the copy, the log lines, the relay's address and key; what the
   Settings page and the docs promise about each. Is every promise kept, in every state?
6. **The page.** Each state on a Mac and an iPhone, also with the largest text and with VoiceOver: is what it says true, does it tell a
   person who has never heard of a relay what to do next, does anything touch a border, wrap badly or jump? Pictures are drawn on
   demand: `MacPicturesTests/testPicturesOfTheClaudePage` with `TEST_RUNNER_HITLIST_MAC_PICTURES=1`, `PhonePicturesTests` with
   `TEST_RUNNER_HITLIST_PHONE_PICTURES=1` (look at how `xcresulttool export attachments` gives them).

`scripts/connector-e2e.sh` runs all of it on this Mac: the real relay under `wrangler dev --local`, HITList's real socket and tools over a
store in memory, a pretend Claude (`HOLD=300` keeps it open to try things; set `E2E_PORT` to 8850 or higher).

Prove each finding by running it. What you could not make happen is not a finding; say it apart, as a doubt.

## What you may change

Mend what you prove, in the files named above and their tests, each with a test that fails before and passes after; tests wait for what
they wait for (`HITListTests/EventLoop.swift`, `ManualTime` in `ClaudeAccountConnectorTests`), never by the clock. No `@Model` change, no new
entitlement, nothing for its own sake. Commit on your own branch.

## Rules

- Environment as in COMMON. A derived-data folder of your own (`build.noindex/` in your worktree), a store of your own
  (`TEST_RUNNER_HITLIST_STORE_SUFFIX=r225`; five tests want the plain name, leave those out), a simulator of your own named for the brief, which
  you delete at the end.
- Never open or quit `/Applications/HITList.app`, never read the real store or `~/Library/Group Containers`, never call George's relay or look for
  its address or key. No window captures of the screen, no request to Anthropic, Todoist or Apple.
- The repository is public: no name, address, key, id or real task title in a file or a commit.
- Do not push, do not merge, do not touch another branch. Stop only what you started. No `sudo`, no `rm -rf`.
- Side by side with you: builders and reviewers use this Mac. Run independent tests at the same time, but don't fill it.

## Report

Your final message is the report (no file): what you broke, worst first, each with how to do it, what it would have meant for
George, and what you did about it; what you tried that held; doubts; the commits and the tests you ran, with their counts.
