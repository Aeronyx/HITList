# 192: Hush, finished

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block, and the companion rules of the Round 22 to 25 blocks and records), then the top of
`HITList/Support/Companions/CompanionCharacter.swift`, `Characters/Hush.swift` whole, `CompanionKeptTests` whole (it
pins every frame of Hush), `HITList/Support/Theme.swift` for the Nord theme's colours and how a theme's inks are
made, and the parts of `CompanionSpriteTests`, `CompanionSeatTests`, `CompanionIdleTests` and
`CompanionCastFlavorTests` that name Hush.

George, 2026-12-02:

> although I love the vibe of Hush, something about his colorway and sprites feels a bit unfinished.

Hush is the Nord theme's companion: its own ears keep it warm, and its nose is cold, in Nord's ice-blue accent. He has
loved it since 0.9.6 ("the perfect example of a good rework; you kept his vibe without changing much, just slight
improvements to coloration and design. Keep the new Hush"), then "Hush: done for now", then "looking good". A test
has pinned every frame to that drawing since. Today he says what is missing, and he names two things: **the
colourway** and **the sprites**. The vibe is not in question: the silhouette, the poses, the hood of ears and the
cold nose stay.

## Part one: find what is unfinished, show three finishes on one sheet, then stop

1. **Look before drawing.** Render every still of Hush at 1x, 3x and 8x on Nord's "+" and beside the other seven at
   the same sizes, and write down what reads as unfinished, with the frame and the pixels: tones that are too few
   or too close for the theme's background (measure the contrast of each ink against the "+" and against its
   neighbour ink, in numbers), a body that is one flat field where the others have a second tone, an outline that
   is closed in one frame and open in the next, a light that falls from different sides in different frames,
   stray or orphan pixels, a jagged step on a curve, an accent used once and nowhere else, weather frames drawn in
   a different hand from rest. Compare frame against frame by script (which frames differ from rest outside what
   their move needs). This list is half the work: put it in `round-39/192/findings.md`.
2. **Three finishes** of the rest frame, each answering the list in a different measure: (A) the colourway alone
   (the same pixels, their inks rebalanced: where the mid and the light sit, a second tone on the ears, the accent
   on the nose answered once elsewhere, perhaps one appended ink if Nord's own palette has a tone the creature
   lacks); (B) A plus the sprite's finish (outline closed and consistent, steps smoothed, orphans gone); (C) your
   own, the most finished Hush that is still plainly Hush. Show each at 1x, 3x and 8x beside today's Hush, awake by
   day, asleep, in rain and in snow, and in the line-up of all eight at 1x. One sheet,
   `round-39/192/concepts.png` in the notes folder, labelled, and `concepts.md` with two sentences on each and how
   many frames it touches. Then **stop and report**: name the sheet, the findings and your own pick. The supervisor
   chooses, sends George the sheet, and resumes you. Under an hour and a half.

The tools are in the notes folder (`~/Library/Application Support/Claude/side-session-notes/local_8995b93d-4779-400a-855f-77db7b4e0b1d/`):
`round-23/draw/kit.py` and `view.py`, `round-23/cast-shots.sh`, `105-cast-flavor/workshop/` (`dump.sh`,
`hush_new.py`, `hush_apply.py`: how 0.9.6's Hush was made), `112-hush-quill/`, `125-hush-glim-rain/` (its water),
`116-glim-subtle/workshop/carry.py` (stamps a touch onto every frame where the pixel under it matches rest) with
`plays.py` and `ticks.py`. Copy what you use into `round-39/192/workshop/`.

## Part two: the chosen finish, on all 98 frames

1. By script, not by hand frame by frame: the same finish on every frame, so no frame is in an older hand than the
   next. The poses do not move: **in every frame the set of pixels that are not clear is 0.9.21's**, except where
   the finish closes an outline or removes an orphan, and those pixels are listed per frame.
2. The eyes, where they sit and what they do, are 0.9.21's. Rain keeps its beads, its hanging drop and its puddle
   (`testHushsRainIsWet` holds them); snow keeps its three depths.
3. **`CompanionKeptTests` moves with the drawing**: the digests become the new frames', the comment says why in
   George's words of 2026-12-02 and keeps the history above it, and a second assertion holds what did not change
   (the outline rule of item 1, counted). The pin exists so that a change to Hush is a decision: this is one.
4. The 16-pixel rule holds for every flicker; every weather still keeps what everyday flickers change where rest has
   it.
5. A new ink only if the colourway cannot live without it: append it at the end of `CompanionInk` with Nord's value
   and a sensible value in every other theme, change no ink there is (briefs 190 and 191 may append too).
6. **The way back**: your last commit message says the one command that restores 0.9.21's Hush and its pin.

## What you may not change

- Hush's silhouette, poses, eyes and routines' timing; any other creature; the theme's own colours; the engine beyond
  one appended ink.

## Ownership

`HITList/Support/Companions/Characters/Hush.swift`; `HITListTests/CompanionKeptTests.swift`; the lines about Hush in
the shared companion tests. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Green: core, Mac and iPhone suites; `CompanionsUITests` to its last test.
- In the real app on an iPhone 16 simulator (`-companion hush`, the Nord theme) and the Debug Mac app on a side
  store: every still at real size beside 0.9.21's.
- Pictures in `round-39/192/`: the concept sheet; before and after at 1x, 3x and 8x for day, night, rain, the three
  snows and heat; the Theme page's swatch (Hush hides behind its box: unchanged); the cast's line-up at 1x.
- Your report: the findings list; what a person will see, in words George could paste into release notes; frames
  touched and pixels per frame; the way back; each choice of yours he might reverse; the table COMMON asks for.
