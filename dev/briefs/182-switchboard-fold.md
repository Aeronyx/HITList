# 182: every Switchboard folds away, as Ungrouped does

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 37 block, the Round 36
record), then `dev/SUPERVISOR.md` section 7 for what George has decided about the Flipboard (rounds 16, 24 and 30),
`HITList/Support/DesignSystem/README.md`, and `HITList/Views/Flipboard/FlipboardView.swift` whole.

George, 2026-11-30: "the only Switchboard you can minimize is the Ungrouped one, which is annoying."

Round 24 gave the loose switches a header that folds them away (his word then: "collapsible"), with their lights
still showing: a chevron after the word "Ungrouped", the whole header line the control, the choice kept on the device
(`flipboard.ungroupedFolded`). A Switchboard's panel has a header too (its name, its lights, its cadence line) and
no fold. He wants the same thing there. His Flipboard is "a calm status check, not a second to-do list": a board
folded to its name and its row of lights is that, at its smallest.

## What to build

1. **A chevron after a Switchboard's name, the same one as Ungrouped's** (the glyph, its size and weight, 6 pt after
   the name, pointing right when folded and down when open, turning with the fold). Tapping it folds the board; so
   does tapping the empty part of the header line beyond it, up to the lights. **The name itself still opens the
   board's card** (it does today, tests pin it, and George knows it): the name is one control, hugging its words; the
   chevron and the rest of the line are the other. Keep 6 pt between the two and give the fold the header line's full
   height to be hit on. The lights keep their own taps.
2. **Folded, a panel is its header and nothing else**: the name, the chevron, the lights, the cadence line; the row of
   switches, its trace and the Add switch outline are gone, and the panel closes up to even insets (the floors hold:
   12 pt from text to the panel's border). The lights are the point: red and green in the switches' order, "at all
   times" (George, round 24). Look at a folded panel beside the folded Ungrouped line and beside an open panel, on
   an iPhone 16 and on the Mac, and make the three sit together: same left edge for the names, same chevron, lights
   ending on the same right edge.
3. **The fold is the device's, per board, and kept**: like Ungrouped's, in `AppGroup.defaults`, never in the model
   (no schema change, nothing synced). A board that is deleted leaves nothing behind in it. A new board starts open.
4. **Whatever needs the row opens it**, as the Ungrouped header already does:
   - a tap on a light of a folded board opens it and scrolls its row to that switch;
   - Add Switch… from the board's menu, or anything else that opens a switch's card on that board, opens it first;
   - a switch dropped on a folded panel joins the board, which stays folded (its new light shows it arrived);
   - the board's own card (Edit…, Delete…) opens in the header's place whether the board is folded or not, and
     leaves the fold as it was.
5. **It moves as Ungrouped moves**: the same animation (`HITMotion.standard`), nothing with Reduce Motion, the row
   fading as the grid does. While any card is open on the Flipboard the headers take no taps (as now).
6. **It is said and reachable**: on the Mac a tooltip in the words Ungrouped's uses; for VoiceOver the fold is a
   control named for the board with the value "Folded" or "Open"; an identifier for tests (`switchboardFold`). The
   name's button keeps `switchboardHeader`.

Decide what the brief does not say the way the Ungrouped header already decided it, and list each such choice in
your report as George's to reverse.

## What you may not change

- Which clock a switch keeps, what a flip does, the lights' meaning: `FlipboardRules.swift` is brief 181's this
  round and you do not open it for writing.
- The tiles: one height everywhere, one width in the grid and one in the rows (rounds 15 and 24).
- Ungrouped's own header and its key: it stays as it is, and what it remembers is kept.

## Ownership

Every file under `HITList/Views/Flipboard/` except `FlipboardRules.swift`; `FlipboardPhoneUITests`,
`SwitchboardUITests`; new test files of your own (your unit tests do not go in `FlipboardTests.swift`). Nothing in
`dev/`, `CHANGELOG.md`, `WhatsNew.swift` or the models.

## Done

- Tests first where there is logic (which boards are folded, what unfolds one, a deleted board forgotten), then
  green: core, Mac and iPhone suites; `FlipboardPhoneUITests` and `SwitchboardUITests` to their last test (a step
  there can wait a minute: an overdue light never rests), with new ones that fold a board, see its tiles go and its
  lights stay, relaunch and find it folded, tap a light and find it open at that switch, and tap the name and get
  the card.
- Pictures in `round-37/182/`, dark, with the demo data (`-seedDemoData YES` on a side store) and a second board
  made by your test so two boards and Ungrouped show: the Flipboard with everything open, one board folded, every
  board and Ungrouped folded; on an iPhone 16 simulator and on the Mac (`scripts/window-shot.sh`), and before
  (0.9.19) beside after for the open state, to show nothing else moved. Read each for the floors before you send it.
- The Mac at rest with a board folded: 0.0% CPU between a companion's moves, as before.
- Your report: what a person will see, in words George could paste into release notes; each choice of yours he might
  reverse; and the table COMMON asks for.
