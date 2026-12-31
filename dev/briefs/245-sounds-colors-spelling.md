# 245. Sounds that fit the name, a color wheel, American spelling (round 45)

**1. Sounds.** George: "Make the 'Add task' noise a non-realistic gun-loading (like a satisfying cartoon gun 'chk-chk' but subtle and modern) and then make the complete task noise a gunshot/bullet whiz with the same level of quality. Given the app is
HITList, it would be good to have our various sound effects match the brand. Keep the current sound effects as an alternative settings option."
- Made by a script of ours (numpy; keep it in `dev/sounds/`), 44.1 kHz mono `.caf`, no samples from anywhere. **Load** ("chk-chk", 220 to 300 ms): two dry mechanical clicks a sixteenth apart, the second lower and fuller, a short metallic ring, a
  hint of a spring, no reverb tail. **Shot** (350 to 500 ms): a soft, round "pew": a very short muffled thump, then the whiz, a band of noise and a tone that fall and pass by, gone quickly. Playful, clean, small: like a sound of a well made game
  menu, never a real gun, nothing that startles in an office or a library. Peak and loudness as the sounds they replace (`AddSound`'s comment: 7 dB under the completion's); no click at the start or end, no harsh energy from 3 to 6 kHz, right on a
  phone's speaker (nothing important under 300 Hz) and in headphones.
- You can't hear, so prove: draw waveform and spectrogram of each against the current ones, measure LUFS, crest, spectral centroid over time, compare at least four variants of each and keep the two best as choices ("Shot", "Whiz"). Check ten adds in a
  row and a completion while the last one still rings.
- The Flipboard's flip may get a sibling in the same family (a safety catch's click) if it is good; its present click stays the default there.
- Settings → Extras: one choice on top, "Sound set": **HITList** (the new ones, default) and **Classic** (Bubble and Drop as in 1.0.3), then each sound by itself as now. Once, with 1.0.4: whoever had the old defaults gets the new ones; whoever chose
  another sound, a file of their own or none keeps it. `HingeCreakTests` wants a line for a new sound.

**2. A color wheel for Groups.** The palette stays as the quick way; after its last dot comes a wheel. It opens in place: a disc of hue and saturation, a slider for brightness, the hex value one can type or paste, the Group's name and dot in the color as
they will look in a list. Drawn by us in the app's style on both platforms (not the system's panel). Same control for labels and filters, which share `HITColorDots`. A color too dark to be read on our background is lifted for display, never changed in
the store. `colorHex` takes any color already: no model change. Keyboard, VoiceOver (hue, saturation, brightness as adjustable values), one hand on an iPhone.

**3. American spelling.** "Stop using British spellings like 'colour'." Every word a person can read: the app on all platforms, widgets, Siri, notifications, the words given to Claude (`ClaudeTools`), errors, What's New for all versions, `README.md`,
`docs/`, `CHANGELOG.md` and what `scripts/release.sh` prints. Color, gray, center, favorite, organize, canceled, labeled, behavior, license, toward… also words that differ without being spelled differently in a way one sees at once ("whilst", "autumn",
"tick"). What Claude or a person types in British spelling is still understood ("grey", "colour" as names of fields and colors). Never change a stored key, a raw value, an identifier that is synced or a CloudKit field. A test reads every string in the
sources and fails on a British one, with a list of allowed exceptions. Comments and names in code are the supervisor's, at the very end of the round: leave them.

Others near you: 246 (the badge's and the updates' rows in Settings), 243 (words about the home bar).
