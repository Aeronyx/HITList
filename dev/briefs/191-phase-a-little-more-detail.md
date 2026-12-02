# 191: Phase, with a little more detail

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block, and the companion rules of the Round 22 to 25 blocks and records), then the top of
`HITList/Support/Companions/CompanionCharacter.swift`, `Characters/Phase.swift` whole, `CompanionPhaseTests`,
`CompanionLightTests`, and the parts of `CompanionSpriteTests`, `CompanionSeatTests`, `CompanionIdleTests` and
`CompanionCastFlavorTests` that name Phase.

George, 2026-12-02:

> I like Phase (although he could perhaps use a bit more detail)

Phase is the Mocha theme's companion: a sly little cloth ghost in the "+"'s own mauve, a little see-through, hovering
on top of the button. He likes it. What he has said about it over four rounds is the fence round this brief:

- "he shouldn't have hands, he should just have a wavy body that almost looks like a floating sheet"; no horn ("makes
  him look like Casper"); not "a Pac-Man ghost".
- "slightly transparent or at least more ethereal-textured … some of his animations involve shifting his opacity …
  slightly too generic … **tiny adjustments to his body (not his face!)** … I really do like him so don't ruin him
  please … only have one pile/mound of snow".
- "Please put Phase's black eyes back! The new white eyes … ruin his entire vibe. Please make them majority black
  with a white pupil again and have him once again looking down to the right by default/day and also have him
  looking at the snow pile with mild concern … (looking away/up left during rain is still good). The other opacity
  and design changes you made for him are great."
- He is "largely unaffected by snow and rain given he's a ghost".
- Of a rework he called perfect (Hush, 0.9.6): "you kept his vibe without changing much, just slight improvements to
  coloration and design". Of one he sent back: "so much worse". **A good rework is nearly invisible at real size.**

So: **not one pixel of the face moves** (the eyes, their pupils, where they look in each weather, the mouth), the
outline and every pose stay, the opacity stays, and the detail goes into the cloth.

## Part one: three ways to add detail, on one sheet, then stop

"A bit more detail" could be: the cloth's own folds and a hem that reads as fabric (a second tone along a fold, a
frayed or scalloped lower edge that waves); a hint of what the sheet is (a stitch, a patch, a seam: one small thing,
since the cast is "one idea each"); a little more depth where the sheet turns away from the light; the faint shine a
see-through thing has. Draw three candidates on the rest frame, each a handful of pixels (say what count), and show
each at 1x, 3x and 8x on the Mocha theme's "+" **beside today's Phase at the same sizes**, awake by day and asleep,
and in the line-up of all eight at 1x. One sheet, `round-39/191/concepts.png` in the notes folder, labelled, and
`concepts.md` with two sentences on each and how many of Phase's frames it would touch. Then **stop and report**:
name the sheet and your own pick. The supervisor chooses, sends George the sheet, and resumes you. Under an hour.

The tools are in the notes folder (`~/Library/Application Support/Claude/side-session-notes/local_8995b93d-4779-400a-855f-77db7b4e0b1d/`):
`round-23/draw/kit.py` and `view.py`, `round-23/cast-shots.sh`, `105-cast-flavor/workshop/dump.sh`,
`116-glim-subtle/workshop/carry.py` (stamps a near-tone touch onto every frame at the offset the body has in that
frame, only where the pixel under it matches rest: how Glim got "Hush's kind of touches" without one pose changing),
and Phase's own earlier workshops (`101-phase`, `110-phase-cloth`, `118-phase-sheet`, `121-phase-ether`,
`129-phase-eyes`, `134-phase-rain`). Copy what you use into `round-39/191/workshop/`.

## Part two: the chosen detail, on every frame

1. Carried to every frame of Phase by script, never by hand frame by frame: the detail rides the cloth as it waves.
   Where a frame's cloth is somewhere else (a routine that folds or stretches it), the detail follows or is left
   off there; it never floats where the cloth is not.
2. **A test of your own holds the fence**: in every frame, the pixels of the face are 0.9.21's; the set of pixels
   that are not clear is 0.9.21's (the outline did not move), or the frames where it did are listed with the reason;
   the count of pixels changed per frame is small and named. Write it from the `v0.9.21` tag's digests, as
   `CompanionKeptTests` does for Hush.
3. The 16-pixel rule still holds for every flicker (a touch that moves with a glance adds to each one: keep touches
   fixed to the cloth, away from the eyes), and every weather still keeps what everyday flickers change where rest
   has it, so the blink and the hello still play there (`plays.py` and `ticks.py` in 116's workshop check both from
   a dump in a second).
4. A new ink only if the detail cannot live without it: append it at the end of `CompanionInk`, change no ink there
   is (briefs 190 and 192 may append too).
5. **The way back**: your last commit message says the one command that restores 0.9.21's Phase.

## What you may not change

- Phase's face, outline, poses, opacity, routines' timing; any other creature; `CompanionKeptTests`; the engine
  beyond one appended ink.

## Ownership

`HITList/Support/Companions/Characters/Phase.swift`; `CompanionPhaseTests`; the lines about Phase in the shared
companion tests. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Green: core, Mac and iPhone suites; `CompanionsUITests` to its last test.
- In the real app on an iPhone 16 simulator (`-companion phase`, the Mocha theme) and the Debug Mac app on a side
  store: every still at real size beside 0.9.21's.
- Pictures in `round-39/191/`: the concept sheet; before and after at 1x, 3x and 8x for day, night, rain, snow and
  deep snow; the Theme page's swatch; the cast's line-up at 1x.
- Your report: what a person will see (one sentence: it should be hard to say); how many pixels per frame; the way
  back; each choice of yours he might reverse; the table COMMON asks for.
