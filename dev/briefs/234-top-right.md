# 234. The top right corner of the iPhone (round 44)

George's words: `ROUND-44.md`, seventh point: "spaced slightly too far apart"; "Settings should always be top right and I don't want to move the Browse button around inconsistently. Come up with a better
option here." The report `pill-settings` is the design (its option a), with one change:

**Three buttons on every page of the iPhone, always in this order: the page's own (view options, the Flipboard's sound, Browse's New), Browse, Settings.** Settings is always the last and so always at the very top
right; Browse is always the second from the right; the box has one size everywhere. On a list opened from Browse the magnifying glass goes back to Browse; on Browse itself it puts the caret in the search
field.

**Closer than the report has it.** Today the glyphs stand 61 pt apart. The report stops at 52, because the magnifying glass must be a bare image to carry its first-run tip and cannot be narrower than its ink. Free it of
that: hang the tip on something else at the same place (an invisible anchor under the button, or whatever makes TipKit show "Find anything" pointing at the glass), and give all three glyphs `Label`s with an alignment
width of your choosing. Aim at **46 pt from glyph to glyph** (HIG's 44 pt targets, side by side), a box of about 131 pt where today's is 115. Measure what the system's own group does at 44, 46 and 48, take pictures of
the three on an iPhone 16 (Today, Flipboard, a Group, Browse), and leave the constant in one place: the supervisor picks by the picture; 46 until then. Keep the system's toolbar group (its glass, taps, hover, Large
Content Viewer): a drawn one was built in round 38 and thrown away. If the group will not go under 52, say so and stop at what it does.

Browse's bar must still hold Back, the profile, the bolt and the three without the system folding any into "…": keep the profile's name where it truly fits and the picture alone where not (375 and 393 pt, Bold
Text, the largest text). The iPad and the open Duo keep two buttons, at the new spacing. The Duo's outer display: three of 40 × 44 pt. The Mac: untouched (`MacScreenPillTests` pass unchanged). Browse still ends
Completed, Quick add guide, Settings. No badge on the gear.

Screen tests that take "the gear is there" as "Browse has opened" are wrong from now on: find every one. The caret-in-search needs a small, general addition to `HITField`. `MobileShell` is also brief 233's (the change of
tab): touch only where a page gets its `mobileChrome` and the opener.
