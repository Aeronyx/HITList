# 190: Quill, cuter and more his own

> **Corrected on 2026-12-02, an hour in.** George saw the first sheet (below: A the nearest, B a hoglet, C a moth)
> with the supervisor's pick of B, and answered: "Do not heavily modify the creatures! I asked for new iterations,
> not complete redesigns. Phase and Hush's slight redesigns are going well, but Quill is a completely different
> creature that I do not like or want." The supervisor had read "the others are also up for debate" as leave to
> replace a creature; it was not. **Concepts B and C below are withdrawn, and so is "this time a real change is
> invited".** What stands in their place: 0.9.21's Quill is the base, pixel for pixel, the same creature in the same
> poses; three small counted candidates in the face and ears (friendlier; the cat-mouse of 0.9.5 back) and in the
> ink (one mark that is his alone), shown beside today's as Phase's and Hush's sheets were; the chosen one carried
> to every frame by script, with a test that holds what did not change against the `v0.9.21` tag. No routine is
> dropped or redrawn. The rest of this file is kept as written, for the record of what was asked first.
>
> **Withdrawn the same afternoon.** Shown the three small iterations (A: a friendlier face with taller eyes, 7
> pixels; B: A with 0.9.5's rounder ears; C: B with an ear tip dipped in ink), George answered: "I don't really like
> any of the new options for Quill. Revert them all please, we'll save his spritework for a separate one." Nothing of
> this brief is in 0.9.22: Quill is 0.9.21's, pixel for pixel. Both sheets and the workshop are in the notes folder
> (`round-39/190/`) for the round that takes Quill up again; that round starts by asking him what he does not like
> in today's Quill and in these candidates, before anything is drawn.

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block, and the companion rules of the Round 22 to 25 blocks and records: the snow inks, the water inks and
the rain recipe, seats, the 16-pixel rule for a flicker), then the top of
`HITList/Support/Companions/CompanionCharacter.swift` (how a creature is written), `CompanionCast.swift`,
`Characters/Quill.swift` whole, one other creature whole for the cast's style (`Characters/Glim.swift` or
`Flint.swift`), and the tests that hold a creature: `CompanionSpriteTests`, `CompanionSeatTests`,
`CompanionIdleTests`, `CompanionCastFlavorTests`, `CompanionIslandTests`, `CompanionKeptTests`, the swatches in
`SettingsTests`.

George, 2026-12-02:

> Please iterate on Quill to make him cuter and more unique; one of my friends doesn't like any of the 8 options
> we've provided and wants a better creature. My other friends use Flint and Tuck, I use Glim and Button, and Nod is
> the face of the app; the others are also up for debate.

Quill is the Midnight theme's companion: a round-eared creature whose tail rises into a question mark, its tip dipped
in ink. It has been through four rounds, and what George said each time is the brief:

- 0.9.5's Quill "looked like a derpy cat-mouse combo", and he missed it when 0.9.6's "mostly just looks like a snarky
  cat". He then asked for 0.9.6's face back "a tad more friendly". Today he asks for cuter and more unique, and a
  friend finds none of the eight appealing: this time a real change is invited.
- The cast's style, from his words over five rounds: a big head that faces you, flat tones, **one idea each**, not
  realistic ("the only creature that doesn't fit the theme" was a dragon drawn in strict profile with texture).
  **No creature's open eye is a single pixel.** The large round black eye with a glint is Button's alone: every
  creature has eyes of its own.
- Asleep is upright calm with closed lids, never sad, never a smile.
- Rain is blue: beads on the creature, a drop that lets go now and then, a small puddle at its feet (inks p h u).
  Snow is powder with blue in it, lying where something holds it up, never a hat (inks s b c).
- "A free redraw is so much worse" three times, and a creature he asked to have made bolder he then wanted back: the
  way back must stay one command.
- Every creature here is an original character. Nothing may resemble a character someone else owns.

## Part one: three concepts on one sheet, then stop

Before any frame is written into the app, draw three Quills and show them. Each keeps the name, the Midnight inks and
one idea a person gets at a glance at real size:

- **A, the nearest**: today's Quill made rounder, bigger in the head and softer, with the derpy cat-mouse of 0.9.5
  back in it (the ears and eyes are where "snarky" lives). A person who knows Quill still sees Quill.
- **B, the idea made literal**: a creature whose name is its body: the tail a feather quill it writes with, or
  whatever makes "Quill" mean something only this creature can be.
- **C, your own**: the most charming small creature you can draw for this theme inside the cast's style, with no
  debt to the present drawing.

For each: its rest on the "+", awake by day; asleep at night; in rain; in the first and the deepest snow; lying on
the Mac's search field. Show each at 1x, 3x and 8x on the Midnight theme's own colours, and **in the line-up of all
eight at 1x and 3x** in Quill's place (the others drawn from their files), because he judges at real size among the
cast. One sheet, `round-39/190/concepts.png` in the notes folder, with A, B and C labelled, and beside it
`concepts.md`: two sentences on each (what its idea is; what it costs in frames to carry through). Then **stop and
report**: your message to the supervisor names the sheet and your own pick with its reason. The supervisor chooses,
sends George the sheet, and resumes you with the choice. Budget part one at under an hour; a concept needs six
stills, not its routines.

The tools are in the notes folder (`~/Library/Application Support/Claude/side-session-notes/local_8995b93d-4779-400a-855f-77db7b4e0b1d/`):
`round-23/draw/kit.py` (rows of ink letters to a PNG, a mock "+", a sheet, every theme's inks) and `view.py`,
`round-23/cast-shots.sh` (each creature in the real app on a simulator), `102-rose-and-graphite/workshop/` (the
fullest set for a new creature: frames as Python, a Swift writer, the "+" profile, film strips),
`105-cast-flavor/workshop/dump.sh` (every frame and routine as the engine flattens them, no app build),
`113-glim-tuck/workshop/transplant.py` (carries a creature's frames from an old still to a new one),
`84-companion-routines/workshop/` (`seat.py`, `audit.py`). Copy what you use into `round-39/190/workshop/`.

## Part two: the chosen Quill, whole

1. Every state the present Quill has: awake and asleep on the "+" and on the Mac's field, rain awake and asleep, three
   depths of snow, heat, the Dynamic Island's small one if it has one of its own, the Theme page's swatch (**asleep,
   slumping off the top-right corner of its box, as George placed it in round 25**; a placement is a move of the
   sprite, so draw the pose once and place it).
2. **Fewer moves, each right, beats many.** The present file has routines from five rounds. Keep the ones that suit
   the new creature and can be carried (`transplant.py`), draw anew the few that make it itself (its hello, its one
   idea in motion, its yawn and stretch), and drop the rest. Where a test counts Quill's routines or names its
   frames, change the test and say why in your report.
3. The frames' names the engine and other files ask for (`Mode(rest:` in the file; the swatch; the island) stay, or
   every place that names them changes with them.
4. A new ink only if the drawing cannot live without it: append it at the end of `CompanionInk`, change no ink there
   is (briefs 191 and 192 may append too: one line each, no reordering).
5. **The way back**: your last commit message says the one command that restores 0.9.21's Quill and its tests
   (`git checkout v0.9.21 -- <files>`), and you prove it builds and passes by doing it on a scratch branch.

## What you may not change

- Any other creature's file, any other creature's expectations in a shared test (touch only the lines that name
  Quill), `CompanionKeptTests` (brief 192's), the engine (`CompanionDirector`, `CompanionSchedule`,
  `CompanionClock`) beyond the one appended ink.
- The theme, the cast list, the id `quill` and the name.

## Ownership

`HITList/Support/Companions/Characters/Quill.swift`; the lines about Quill in the companion tests and in
`SettingsTests`; a test file of its own if you want one (`CompanionQuillTests`). Nothing in `dev/`, `CHANGELOG.md`,
`WhatsNew.swift`.

## Done

- Green: core, Mac and iPhone suites; `CompanionsUITests` and `CompanionIslandUITests` to their last test.
- In the real app on an iPhone 16 simulator (`-companion quill`, the Midnight theme; `-companionSky`,
  `-companionHour`) and in the Debug Mac app on a side store: every still at real size, and a film strip of each
  routine. Nothing floats above the "+", nothing is cut by the capsule's curve, no flicker changes more than 16
  pixels.
- Pictures in `round-39/190/`: the concept sheet; the finished Quill in the cast's line-up at 1x and 3x beside
  0.9.21's line-up; day, night, rain, first and deepest snow, heat on the "+" and on the Mac's field; the Theme
  page on the iPhone and on the Mac; the island.
- Your report: what a person will see, in words George could paste into release notes; the frames kept, carried,
  redrawn and dropped, as counts; the way back; each choice of yours he might reverse; the table COMMON asks for.
