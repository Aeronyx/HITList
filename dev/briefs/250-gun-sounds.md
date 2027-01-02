# 250. The two gun sounds, from real recordings (round 46)

George, on the sounds of 1.0.4: "The task complete sound doesn't sound good or like a satisfying gun firing sound, it should be satisfying, it feels the same as the old one, and too loud. The add task sound sounds underwater, a bit too quiet, and the clacks
are in the wrong order; reversing them would sound more like loading a gun. Both of these sounds are disappointing."

Both were computed from nothing (`dev/sounds/make.py`) by somebody who could not hear them. This time they begin with recordings of real guns: fourteen from bigsoundbank.com, all CC0 (public domain, no credit asked; we name the source all the same), which
George has allowed: pistol cocking (1984 to 1987), gun loading (1988 to 1991), a hammer cocked (1992, 1993), shots (0397 Winchester Magnum, 0437 Beretta 9 mm, 0438 .357 Magnum, 0532 five shotgun shots). Your prompt says where they are. Nothing else may be downloaded.

**The completion: a shot.** It should be satisfying: a hard, clean crack that is over at once, a body one feels (a phone's small speaker has nothing under about 250 Hz: the weight has to be heard at 250 to 600 Hz as well), then the small thing that makes it
real: the slide going back or a shell, quiet, 80 to 160 ms later, and a breath of room. 300 to 450 ms in all, for ten tasks in a row. Dry and close, not a field with an echo. **Quieter than now**: what it replaces was "too loud"; aim at about two thirds of the present
sound's loudness in sone at its loudest moment (`measure.py`), through a phone's speaker too. Nothing that startles: no more than one sharp edge, its top rounded.

**Adding: a gun being loaded.** Two clacks, metal, near, dry, crisp (underwater means: no highs; real metal has its bite from 2 to 8 kHz). **George wants them the other way round than now: the deep, full one first, the bright, sharp one second**, and the second is the
one that lands. 200 to 300 ms. **Louder than now** by about half again in sone, still clearly under the shot.

**Make four of each**, as different from one another as their ideas are, every one good enough to ship, and name them for what they are in one word a person understands. For the shot: a silenced pistol (the brand's own: a tight "pfft" with the slide's tick), a pistol, a
magnum (deeper), and one of your own, such as a shot with the bullet whizzing off. For adding: a pistol's slide, a pump, a magazine going home, and one of your own, such as the hammer's two clicks. Layer, cut, shape and filter as a game's sound designer
would: the transient from one recording, the body from another, mechanical detail from the third; a computed layer where a recording lacks something (a thump, a sub, a rounder attack). The mp3 recordings are outdoors and may clip: look at them first, and choose the shot that is whole.

You can't hear. So prove as well as one can: picture every candidate (wave, spectrogram) beside the present one and beside the raw recording; loudness in sone, LUFS, sharpness, the phone's speaker; `hear.swift` says what a trained ear calls each: the shots should be a
gunshot or a cap gun and nothing silly (no "door", "drum", "cough"), the loads a gun being cocked, a click, a ratchet or a lock. Ten adds in a row and a completion while the last still rings. Start and end at silence, no hum and no hiss from the recording in the tail.

**Build it so**: `dev/sounds/guns.py` makes every candidate from the recordings (kept in `dev/sounds/recordings/`, with a short `README.md` there: what, whence, CC0, by number) and writes WAV, with `--install <names…>` the `.caf` files (44.1 kHz, mono, 16 bit) into
`HITList/Resources/Sounds`. `make.py` keeps only what the app still uses of it. In the app the raw values `shot`, `whiz`, `load`, `pump` stay (they are stored choices): `shot` and `load` are the defaults. Install your best two of each for now with their new names shown; George
picks by ear in the morning, and the supervisor then runs your script with the two they chose. The silence of a sound that is off, the Flipboard's click (`safety` only if the app still offers it) and Classic (Bubble, Drop) stay. `AddSound`'s and `CompletionSound`'s
comments, `SoundSetTests`, `CompletionSoundTests`, `HingeCreakTests`: say and hold what is true now.

**Report**: a folder with the eight WAVs, their pictures and a table of numbers; for each a sentence on what one hears; your order of preference with the reason; what you could not judge.

**Owns**: `dev/sounds`, `HITList/Resources/Sounds`, the two enums and `SoundSet`. How a sound is loaded and played (`CompletionSoundPlayer`, `CompletionFeedback`) is brief 248's, which is changing it at this moment: do not touch it.
