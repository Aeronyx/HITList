# 197: the Mac's update dot, before its first real release

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then `dev/briefs/186-mac-update-dot.md`, the review that found these, in the notes folder
(`round-39/reviews-1.0/update-dot.md`: read it whole, it has the lines and a timeline), and `HITList/Services/Update/`
whole with its tests.

0.9.22 will be the first release a Mac running 0.9.21 ever sees. A review of the dot a day after it shipped walked
the hours after a release minute by minute and found the Swift sound and five small things untrue or unguarded. The
release script and the documents are the supervisor's; these are yours. macOS only.

## What to mend

1. **Update and Restart never relaunches over the Todoist cards** (review F3): the token card with something pasted,
   the import's preview, and a running import are inline in Settings → Data and are not counted. They register with
   `OpenInlineCards` (`.countsAsOpenCard(…)`) as the Flipboard's inline cards do; the condition lives where the
   cards are shown. `HITList/Views/Settings/DataSettingsGroups.swift` is brief 188's file this round: write the one
   line as a diff in your report with the exact place, and put the modifier's support and its test in your own files
   so the supervisor adds the line at the merge. Say what else on the Mac holds typing and is not a card or a sheet
   (the sidebar's search field, a settings field) and whether a relaunch loses it.
2. **A stored release remembers where it came from** (F4): a Mac that moves from a TestFlight build to the App Store
   build at 1.0 must not read the project file's stored answer as an App Store version. Store the source beside the
   release, or forget the stored release when the source differs.
3. **An answered check does not delay tomorrow's** (F5): the hour's wait between attempts applies to attempts that
   got no answer; a check answered at 23:40 must not block the first of the next day at 00:20.
4. **The request carries nothing about the person** (F6): the privacy page says so, and the system adds the person's
   language list by itself. Set the header to a fixed value and test that the request's headers are exactly the ones
   you mean (the stub `URLProtocol` sees them).
5. **The log line names the right moment** (F7): a sighting found by a check's completion is not "when became
   active".
6. **Before 1.0, what cannot be known until then** (the review's section 6): write down in your report, as steps
   the supervisor can run by hand with public addresses only, how to check that Apple's lookup with
   `entity=macSoftware` returns a Mac row for an app that shares one bundle id between iPhone and Mac, and whether
   the Updates page still opens; do not put any of the owner's identifiers in a request yourself.

## What you may not change

- `scripts/release.sh`, `docs/`, `dev/` (the supervisor's: the script's write of the file for an iOS-only release
  and the withdrawal steps are being mended there). `DataSettingsGroups.swift` (item 1's one line is a diff).
  Anything on iOS.

## Ownership

`HITList/Services/Update/**`, `HITList/Views/Update/**`, their tests. Nothing in `dev/`, `CHANGELOG.md`,
`WhatsNew.swift`.

## Done

- Failing tests first for each item; green: core, Mac and iPhone suites.
- The Mac at rest with the dot showing: no timer armed with nothing pending (as brief 186's proof).
- Your report: what changed per commit; item 1's diff; item 6's steps; each choice of yours he might reverse; the
  table COMMON asks for.
