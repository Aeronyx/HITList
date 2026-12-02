import CryptoKit
import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 101, redrawn in briefs 110 and 118: Phase, Mocha's ghost, in Mallow's place. Since brief 118 one sheet,
/// floating: a single wavy drape in the "+"'s own colour with a wavy hem, no head and body, nothing that can read as an
/// arm or a hand in any frame, no horn, two eyes and a one-pixel mouth; it hovers wholly on top of what it sits on
/// (nothing hangs over it or lies behind it), alive at round 20's pace, weather going through it, nothing between it
/// and the "+", and see-through drawing (`seeThrough`, and the veil while it phases) at the right opacity. Round 24
/// (brief 121): see-through for the eye (thinning to a nearly clear hem that breaks into a checker of the veil), fading
/// in its moves, one mound of snow, rain in blue going through it. Round 25 (brief 129): 0.9.7's black eyes with a white
/// pupil back, no glow; in the snow he looks at the pile, in deep snow a little worried. Round 27 (brief 134): in the
/// rain he looks down and to the left, at the water, no longer up.
/// `CompanionSpriteTests` also runs every check that holds for every companion on it.
@MainActor
final class CompanionPhaseTests: XCTestCase {
    let phase = CompanionCharacter.phase

    func testMochaHasPhaseAndMallowIsGone() {
        XCTAssertEqual(CompanionCast.character(forTheme: "mocha", launch: .none).id, "phase")
        XCTAssertEqual(CompanionCharacter.named("phase")?.name, "Phase")
        XCTAssertNil(CompanionCharacter.named("mallow"))
        XCTAssertFalse(CompanionCast.byTheme.values.contains("mallow"))
        // An old `-companion mallow` falls back to the theme's; a theme with no companion of its own borrows Nod.
        let old = CompanionLaunchOptions(arguments: ["-companion", "mallow"])
        XCTAssertEqual(CompanionCast.character(forTheme: "mocha", launch: old).id, "phase")
        XCTAssertEqual(CompanionCast.character(forTheme: "a-theme-not-drawn-yet", launch: .none).id, "nod")
        XCTAssertEqual(phase.problems, [])
    }

    /// Brief 118: one sheet, floating. Drawn in the accent with the accent's shade for its folds and (round 24) its
    /// light along the crown, see-through and thinning down its rows, its eyes solid and black (round 25: no glow); nothing hangs (seat
    /// row 20) and at rest it hovers two pixels over the bar, so nothing of it lies over the button's face or behind it;
    /// the veil in a still only in the checker of its hem's lowest row, never on the bar (no darker band on the "+").
    func testOneSheetFloating() {
        XCTAssertEqual(phase.inks, [.ink, .light, .accent, .accentDark, .accentLight, .veil])
        XCTAssertEqual(phase.seeThrough, 0.28)
        XCTAssertEqual(phase.thinning, 0.68)
        XCTAssertEqual(phase.glow, [], "no glow: his eyes are black again (round 25)")
        XCTAssertEqual(phase.opacity(.accent), 0.72)
        XCTAssertEqual(phase.opacity(.accentDark), 0.72, "its folds see-through like the rest of its cloth")
        XCTAssertEqual(phase.opacity(.accentLight), 0.72, "and its lit edge")
        XCTAssertEqual(phase.opacity(.ink), 1, "its eyes stay solid")
        XCTAssertEqual(phase.opacity(.light), 1, "and the white pupil in them")
        XCTAssertEqual(phase.opacity(.veil), CompanionInks.veilOpacity)
        XCTAssertEqual(CompanionCharacter.nod.opacity(.mid), 1, "everyone else is solid")
        XCTAssertEqual(phase.seatRow, phase.height, "nothing hangs over the edge it sits on")
        for frame in phase.frames {
            XCTAssertFalse(frame.rows.joined().contains(where: CompanionInk.isBehind), "\(frame.name): nothing behind the host")
        }
        for place in CompanionPlace.allCases {
            let posture = phase.posture(place)
            for still in posture.awake.stills + posture.asleep.stills {
                let rows = phase.rows(still)!
                let hem = Self.clothRows(rows.map(Array.init)).last!
                for (y, row) in rows.enumerated() where row.contains("v") {
                    XCTAssertEqual(y, hem, "\(still) row \(y): the veil only in the hem's checker")
                }
                XCTAssertFalse(rows[19].contains("v"), "\(still): no veil on the bar, no dim band on the button")
            }
        }
        let rest = phase.rows("rest")!.map(Array.init)
        let cloth = Self.clothRows(rest)
        let top = cloth.first!, low = cloth.last!
        func span(_ y: Int) -> ClosedRange<Int> { Self.span(rest[y])! }
        // It floats: its hem's lowest point two pixels over the bar, nothing on the bar.
        XCTAssertEqual(low, 17, "two pixels over the bar")
        XCTAssertTrue(rest[18...].allSatisfy { $0.allSatisfy { $0 == CompanionInk.clear } }, "nothing on the bar at rest")
        XCTAssertTrue((12...14).contains(low - top + 1), "12 to 14 pixels tall")
        // No head and body, no horn: one drape, its crown rounded (four pixels across, no point above it), widening at
        // once into the sheet, 10 to 13 wide all the way down to the hem.
        XCTAssertEqual(span(top).count, 4, "a round crown, not a point")
        XCTAssertGreaterThanOrEqual(span(top + 1).count, span(top).count + 3, "that rounds straight out")
        for y in (top + 2)...(low - 3) {
            XCTAssertTrue((10...13).contains(span(y).count), "row \(y): the drape \(span(y).count) wide")
        }
        // It leans as it drifts: its crown's middle right of its hem's.
        let crown = Double(span(top).lowerBound + span(top).upperBound) / 2
        let skirt = Double(span(low - 2).lowerBound + span(low - 2).upperBound) / 2
        XCTAssertTrue((1...3).contains(crown - skirt), "leaning a pixel or two (\(crown - skirt))")
        // A wavy hem: at least three waves of unequal width along its bottom (not an arcade ghost's even scallops),
        // the last trailing off to the left at hem level and nowhere higher.
        let waves = Self.runs(rest[low - 1])
        XCTAssertGreaterThanOrEqual(waves.count, 3, "three waves or more")
        XCTAssertGreaterThan(Set(waves.map(\.count)).count, 1, "of unequal width")
        let leftAbove = (top..<(low - 1)).map { span($0).lowerBound }.min()!
        XCTAssertLessThan(span(low).lowerBound, leftAbove, "the tail trails off to the left")
        XCTAssertGreaterThanOrEqual(rest[(low - 3)...].joined().filter { $0 == "r" }.count, 4, "folds follow the waves")
        // The face, simpler (brief 118): two eyes 2 x 3, each one ink with one pixel of the other low in it (its light;
        // gen.py's face 3 swaps the inks: pale with a dark pupil), well apart, a little above the middle; at most a
        // one-pixel mouth; nothing else drawn on it (no sheen, no glint at the top as Button's eye has, no "v" mouth).
        let eyeRows = 8...10
        XCTAssertLessThan(Double(eyeRows.lowerBound + eyeRows.upperBound) / 2, Double(top + low) / 2, "above the middle")
        for x in [9, 14] {
            let eye = eyeRows.flatMap { y in rest[y][x...(x + 1)] }
            XCTAssertTrue(eye.allSatisfy { $0 == "k" || $0 == "l" }, "eye at \(x): its own inks only")
            XCTAssertEqual(min(eye.filter { $0 == "k" }.count, eye.filter { $0 == "l" }.count), 1, "eye at \(x): one light")
            let light: Character = eye.filter { $0 == "k" }.count == 1 ? "k" : "l"
            XCTAssertTrue(rest[eyeRows.upperBound][x...(x + 1)].contains(light), "eye at \(x): its light low in it")
            XCTAssertEqual(rest[eyeRows.lowerBound - 1][x...(x + 1)].filter { $0 != "a" }.count, 0, "no brow, no glint over it")
        }
        XCTAssertTrue(rest[9][11...13].allSatisfy { $0 == "a" }, "well apart: three pixels of cloth between them")
        let marks = rest[11...13].joined().filter { !"ar".contains($0) && $0 != CompanionInk.clear }
        XCTAssertEqual(marks.count, 1, "a one-pixel mouth")
        // Round 25 (brief 129): 0.9.7's eyes again, black (`k`, the window's colour), each with its white pupil low and
        // to the right (he looks down to the right by day), the mouth dark.
        for x in [9, 14] {
            XCTAssertEqual(eyeRows.flatMap { y in rest[y][x...(x + 1)] }.filter { $0 == "k" }.count, 5, "eye at \(x): black")
            XCTAssertEqual(rest[eyeRows.upperBound][x + 1], "l", "eye at \(x): its white pupil low and to the right")
        }
        XCTAssertEqual(rest[12][12], "k", "the mouth stays")
        // The tiny touches (brief 121): the crown's upper side lit, a fold that tapers up, the far waves' insides a
        // shade deeper, the tail thinning to a wisp of the veil; nothing else on the cloth but its face.
        let drawn = rest[..<(low - 3)].joined().filter { !"aer".contains($0) && $0 != CompanionInk.clear }
        XCTAssertEqual(drawn.count, 13, "two eyes and a mouth, nothing else on the cloth")
        XCTAssertEqual(rest[top...(top + 2)].joined().filter { $0 == "e" }.count, 6, "the lit edge along the crown")
        XCTAssertFalse(rest[(top + 3)...].joined().contains("e"), "only along the crown's upper side")
        XCTAssertEqual(Array(rest[low])[..<4].filter { $0 == "v" }.count, 2, "the tail thins to a wisp of the veil")
        XCTAssertFalse(rest[..<top].joined().contains { $0 != CompanionInk.clear }, "room above it to rise")
    }

    /// No arm, no hand, no leg, in any frame (brief 118; George on 0.9.6: "he shouldn't have hands"). The definition:
    /// in every frame with cloth in it (`a`, `r` or `v`), its rows of cloth from the top down, the lowest three being
    /// its hem. Above the hem each row is one unbroken run (what is drawn on the cloth, its eyes, a drop or a flake
    /// passing through, counts as cloth), and going down a row neither end of that run comes back in by more than one
    /// pixel: the outline only widens, or tucks in a pixel as a sheet's soft S-curve does, so nothing juts out sideways
    /// and comes back. Only at hem level may a wave or the trailing tail leave the outline.
    func testNothingSticksOutAboveTheHem() {
        for frame in phase.frames {
            let rows = frame.rows.map(Array.init)
            let cloth = Self.clothRows(rows)
            guard let low = cloth.last else { continue }
            for y in cloth where y < low - 2 {
                guard let here = Self.span(rows[y]) else { continue }
                XCTAssertFalse(rows[y][here].contains(CompanionInk.clear), "\(frame.name) row \(y): one unbroken run")
                guard let below = Self.span(rows[y + 1]) else { continue }
                XCTAssertLessThanOrEqual(below.lowerBound, here.lowerBound + 1, "\(frame.name) row \(y): its left side juts out")
                XCTAssertGreaterThanOrEqual(below.upperBound, here.upperBound - 1, "\(frame.name) row \(y): its right side juts out")
            }
        }
    }

    /// Round 20's pace (brief 100): at least six flickers and four little loops awake, three breaths asleep, four long
    /// routines, a flourish and an answer, in both places.
    func testAliveAtTheNewPace() {
        for place in CompanionPlace.allCases {
            let posture = phase.posture(place)
            let awake = posture.awake
            let at = "\(place)"
            let flickers = awake.flickers.map { awake.gestures[$0] }
            XCTAssertGreaterThanOrEqual(flickers.filter { $0.sky == nil }.count, 6, "\(at): six flickers")
            XCTAssertGreaterThanOrEqual(posture.asleep.flickers.count, 3, "\(at): three breaths asleep")
            let little = awake.routines.filter(\.little)
            XCTAssertGreaterThanOrEqual(little.count, 4, "\(at): four little loops")
            for loop in little {
                XCTAssertTrue((2...4).contains(loop.moves), "\(at) \(loop.name): \(loop.moves) moves")
                XCTAssertLessThanOrEqual(phase.duration(of: loop, mode: awake), 2.5, "\(at) \(loop.name)")
                XCTAssertNil(loop.sky, "\(at) \(loop.name): an everyday idle")
            }
            let long = awake.routines.filter { !$0.little && $0.sky == nil }
            XCTAssertGreaterThanOrEqual(long.count, 4, "\(at): four long routines")
            for routine in long {
                XCTAssertTrue((3...7).contains(phase.duration(of: routine, mode: awake)), "\(at) \(routine.name)")
                XCTAssertTrue((4...9).contains(routine.moves), "\(at) \(routine.name)")
            }
            for sky in [CompanionSky.rain, .storm, .snow, .heat] {
                XCTAssertTrue(awake.routines.contains { $0.sky == sky }, "\(at): one for \(sky)")
            }
            XCTAssertTrue(awake.routines.contains { $0.shakesOff }, "\(at): the drift swept away")
            XCTAssertTrue(posture.asleep.routines.isEmpty)
            XCTAssertEqual(posture.flourish.first?.frame, "rest")
            XCTAssertFalse(awake.answer.ticks.isEmpty)
            XCTAssertNotEqual(posture.asleep.answer.ticks, awake.answer.ticks, "\(at): woken, not just looking")
        }
        XCTAssertFalse(phase.flourishTurns)
        XCTAssertEqual(phase.plus.awake.gestures.filter(\.flicker).filter { $0.sky == nil }.map(\.name),
                       ["blink", "slowBlink", "sly", "look", "glance", "ripple", "shiver"])
        XCTAssertEqual(phase.plus.awake.routines.map(\.name),
                       ["blinkOut", "sideEye", "bob", "turn", "duck", "boo", "through", "swoop", "sneak",
                        "watch", "thunder", "flake", "sweep", "cool"])
    }

    /// Its tricks (brief 118): it hovers and bobs; its hem ripples and a shiver runs down it; it turns slowly round; it
    /// goes down through the bar, drawn by leaving out what is below the bar's top (a ghost through a wall, never a dim
    /// band), its crown moving along the top, and comes up further along; it fades to a faint crown round its eyes; the boo swells
    /// it. No wave and nothing held out (`testNothingSticksOutAboveTheHem`).
    func testItsTricks() {
        let rest = phase.rows("rest")!
        let blankRow = String(repeating: ".", count: 20)
        func clothCount(_ name: String) -> Int { phase.rows(name)!.joined().filter { "arv".contains($0) }.count }
        // The bob: the rippled sheet lifted a pixel; at its lowest still a pixel over the bar.
        XCTAssertEqual(phase.rows("bobUp")!, Array(phase.rows("ripple1")![1...]) + [blankRow])
        XCTAssertEqual(phase.rows("bobDown")![19], blankRow, "still floating at its lowest")
        // The ripple runs along the hem only; the shiver moves the cloth and leaves the face where it is.
        for name in ["ripple1", "ripple2"] {
            let rows = phase.rows(name)!
            XCTAssertEqual(Array(rows[..<14]), Array(rest[..<14]), "\(name): only the hem")
            XCTAssertGreaterThanOrEqual(Self.runs(Array(rows[16])).count, 3, "\(name): three waves still")
        }
        let still = rest.map(Array.init)
        for name in ["shiver1", "shiver2", "shiver3"] {
            let rows = phase.rows(name)!.map(Array.init)
            XCTAssertGreaterThan(phase.difference(name, "rest"), 2, "\(name): it reads")
            for y in 8...12 {
                for x in 0..<20 where "kl".contains(still[y][x]) {
                    XCTAssertEqual(rows[y][x], still[y][x], "\(name): the face stays")
                }
            }
        }
        // The slow turn: narrower three-quarters either side of its back, which has no face.
        let back = phase.rows("back")!.joined()
        XCTAssertFalse(back.contains("k") || back.contains("l"), "its back to you")
        for name in ["turnR", "turnL"] {
            XCTAssertLessThan(Self.span(Array(phase.rows(name)![9]))!.count, Self.span(Array(rest[9]))!.count, "\(name): turning")
        }
        // Down through the bar: sunk to its eyes, then only its crown above the bar; up further along.
        let sunk = phase.rows("sinkEyes")!
        XCTAssertTrue(sunk[17...19].joined().contains("k"), "sunk to its eyes")
        XCTAssertFalse(sunk.joined().contains("v"))
        let under = phase.rows("under")!.joined()
        XCTAssertLessThanOrEqual(under.filter { $0 != CompanionInk.clear }.count, 12, "only its crown above the bar")
        XCTAssertFalse(under.contains("k"), "no eyes above the bar")
        XCTAssertEqual(phase.rightmostColumn("along"), phase.rightmostColumn("rest") - 2, "up further along")
        let awake = phase.plus.awake
        let through = awake.ticks(of: awake.routines.first { $0.name == "through" }!).map(\.tick.frame)
        XCTAssertTrue(through.contains("under") && through.contains("along"))
        // Vanishing (round 25, brief 129): with black eyes, eyes alone would leave two white pixels in the dark, so it
        // fades to a faint crown round its eyes: no hem, no folds, no mouth; see-through all over as it goes.
        for name in ["gone", "goneL", "goneR"] {
            let rows = phase.rows(name)!
            let gone = rows.joined()
            XCTAssertFalse(gone.contains("r"), "\(name): no folds")
            XCTAssertLessThan(Self.clothRows(rows.map(Array.init)).last!, Self.clothRows(rest.map(Array.init)).last! - 3,
                              "\(name): no hem")
            XCTAssertEqual(gone.filter { $0 == "k" }.count, 10, "\(name): its two black eyes, no mouth")
            XCTAssertEqual(gone.filter { $0 == "l" }.count, 2, "\(name): a white pupil in each")
        }
        XCTAssertTrue(phase.rows("thin2")!.joined().contains("v"))
        XCTAssertTrue(phase.plus.flourish.map(\.frame).contains("gone"))
        // The boo: it swells, taller and wider, its mouth open.
        XCTAssertGreaterThan(clothCount("boo"), clothCount("rest") + 20, "bigger all round")
        XCTAssertLessThan(Self.clothRows(phase.rows("boo")!.map(Array.init)).first!, Self.clothRows(rest.map(Array.init)).first!)
        XCTAssertGreaterThanOrEqual(phase.rows("boo")![9...14].joined().filter { $0 == "k" }.count, 4, "boo")
    }

    /// Weather goes through it, a little more plainly (brief 118): nothing wets or covers it. In the rain a pale drop
    /// shows inside it and a splash on the bar under it, and a drop falls in at its crown, down through it and out under
    /// its hem; thunder flattens it and it darts; snow falls through and the drift gathers on the bar under it, deeper
    /// each time, while it hovers a pixel higher, and at the deepest it sweeps it away; on a hot day it hangs limp.
    func testTheWeatherGoesThroughIt() {
        let awake = phase.plus.awake
        let rain = awake.rain!
        let snowInks: Set<Character> = ["s", "b", "c"]
        let rest = phase.rows("rest")!
        let restLow = Self.clothRows(rest.map(Array.init)).last!
        let water: Set<Character> = ["p", "h", "u"]
        /// Water with cloth right beside it on both sides: a drop inside the sheet (round 24: in blue, never the light).
        func dropInside(_ name: String) -> Bool {
            let rows = phase.rows(name)!.map(Array.init)
            return rows.indices.contains { y in
                (1..<19).contains { x in
                    water.contains(rows[y][x]) && "are".contains(rows[y][x - 1]) && "are".contains(rows[y][x + 1])
                }
            }
        }
        /// The puddle on the bar: its water, 4 to 8 wide, one glint, a deep pixel, nothing past the "+"'s flat.
        func puddle(_ name: String) -> [Character] {
            let bar = Array(phase.rows(name)![19])
            let xs = bar.indices.filter { water.contains(bar[$0]) }
            XCTAssertTrue((4...8).contains(xs.last! - xs.first! + 1), "\(name): a puddle 4 to 8 wide")
            XCTAssertLessThanOrEqual(xs.last!, 12, "\(name): on the flat of the \"+\"")
            return xs.map { bar[$0] }
        }
        XCTAssertFalse(dropInside("rest"))
        XCTAssertLessThanOrEqual(phase.difference(rain, "rest"), 24, "the rain changes its look and adds its water")
        XCTAssertFalse(phase.rows(rain)!.joined().contains { snowInks.contains($0) })
        XCTAssertTrue(dropInside(rain), "a blue drop inside it")
        XCTAssertEqual(puddle(rain).filter { $0 == "h" }.count, 1, "the puddle under it, one glint")
        XCTAssertEqual(puddle(rain).filter { $0 == "u" }.count, 1, "and its deep edge")
        // No drop is left in the light ink (it glows: the eyes alone), and none touches an eye.
        for frame in phase.frames {
            let rows = frame.rows.map(Array.init)
            for y in 0..<19 {
                for x in 0..<20 where rows[y][x] == "l" || rows[y + 1][x] == "l" {
                    XCTAssertFalse(water.contains(rows[y][x]) || water.contains(rows[y + 1][x]), "\(frame.name) \(x),\(y)")
                }
            }
            if !frame.rows.joined().contains(where: { water.contains($0) }) { continue }
            XCTAssertLessThanOrEqual(frame.rows.joined().filter { $0 == "l" }.count, 14, "\(frame.name): light in its eyes only")
        }
        let through = awake.gesture(named: "through")!
        XCTAssertEqual(through.sky, .rain)
        XCTAssertTrue(through.flicker)
        for tick in through.ticks {
            XCTAssertLessThanOrEqual(phase.difference(tick.frame, rain), 16, "\(tick.frame): a drop, and its eyes")
        }
        // Every frame drawn whole for the rain carries the puddle; when a drop lands it widens a pixel.
        for tick in through.ticks { XCTAssertFalse(puddle(tick.frame).isEmpty, tick.frame) }
        XCTAssertGreaterThan(puddle("rainFall3").count, puddle(rain).count, "the drop lands: the puddle widens")
        let watch = awake.ticks(of: awake.routines.first { $0.name == "watch" }!).map(\.tick.frame)
        XCTAssertTrue(["rainDrop1", "rainDrop2", "rainDrop3"].allSatisfy { watch.contains($0) && dropInside($0) },
                      "inside it for three frames")
        XCTAssertTrue(phase.rows("rainDrop0")![..<5].joined().contains("h"), "above its crown first")
        XCTAssertGreaterThan(puddle("rainDrop4").count, puddle(rain).count, "and out under its hem into the puddle")
        for name in ["stormStart", "stormFlat", "stormDart", "stormPeek", "stormBack"] {
            XCTAssertFalse(puddle(name).isEmpty, "\(name): the puddle stays on the bar")
        }
        // Asleep in the rain: a still of its own, a drop inside, the puddle, a slow drip through it.
        let asleep = phase.plus.asleep
        XCTAssertEqual(asleep.rain, "sleepRain")
        XCTAssertTrue(dropInside("sleepRain"))
        XCTAssertEqual(puddle("sleepRain"), puddle(rain))
        let drip = asleep.gesture(named: "drip")!
        XCTAssertEqual(drip.sky, .rain)
        XCTAssertGreaterThan(drip.ticks.count, through.ticks.count, "slower asleep")
        XCTAssertTrue(phase.canDraw(asleep.answer, in: .rain, mode: asleep, depth: 0), "woken in the rain")
        // Thunder: it flattens, and darts.
        XCTAssertEqual(awake.routines.first { $0.sky == .storm }?.name, "thunder")
        let flat = phase.rows("stormFlat")!.map(Array.init)
        XCTAssertGreaterThanOrEqual(Self.clothRows(flat).first!, Self.clothRows(rest.map(Array.init)).first! + 3, "flattened")
        XCTAssertLessThan(phase.rightmostColumn("stormDart"), phase.rightmostColumn("stormFlat") - 3, "darted off")
        // Snow: none of it on the ghost. Take the snow away and what is left is the sheet, a pixel higher at each depth,
        // looking down at the drift; the drift is on the bar under its hem, deeper each time.
        let blankRow = String(repeating: ".", count: 20)
        let piles = [awake.snow!] + awake.snowDeep
        XCTAssertEqual(piles, ["snow", "snowDeep1", "snowDeep2"])
        var previous = -1
        for (lift, pile) in piles.enumerated() {
            let rows = phase.rows(pile)!
            let bare = rows.map { String($0.map { snowInks.contains($0) ? CompanionInk.clear : $0 }) }
            let raised = Array(rest[lift...]) + Array(repeating: blankRow, count: lift)
            let face = bare.indices.filter { bare[$0] != raised[$0] }
            XCTAssertTrue(face.allSatisfy { ((8 - lift)...(11 - lift)).contains($0) }, "\(pile): raised \(lift), looking down; rows \(face)")
            let snowRows = rows.indices.filter { rows[$0].contains { snowInks.contains($0) } }
            let low = Self.clothRows(rows.map(Array.init)).last!
            XCTAssertEqual(low, restLow - lift, "\(pile): hovering higher over a deeper drift")
            XCTAssertGreaterThan(snowRows.min()!, low, "\(pile): the mound is on the bar under it, never on it")
            // Round 24 (George: "only one pile/mound of snow"): one heap, every row of it one unbroken run.
            for y in snowRows {
                let xs = Array(rows[y]).indices.filter { snowInks.contains(Array(rows[y])[$0]) }
                XCTAssertEqual(xs.last! - xs.first! + 1, xs.count, "\(pile) row \(y): one mound, no gaps")
            }
            let count = rows.joined().filter { snowInks.contains($0) }.count
            XCTAssertGreaterThan(count, previous + 3, "\(pile): clearly deeper than the last")
            previous = count
            XCTAssertEqual(rows[19], phase.rows("snow")![19], "\(pile): the line it sits on is the first drift's")
            XCTAssertTrue(["s", "b", "c"].allSatisfy { rows.joined().contains($0) }, "\(pile): the recipe's three tones")
        }
        let sweep = awake.routines.first { $0.shakesOff }!
        XCTAssertEqual(sweep.name, "sweep")
        XCTAssertTrue(phase.canDraw(sweep, in: .snow, mode: awake, depth: 2))
        XCTAssertFalse(phase.canDraw(sweep, in: .snow, mode: awake, depth: 0), "only from the deepest drift")
        XCTAssertTrue(phase.rows("flake2")!.joined().contains("s"), "a flake falls through it")
        // Heat: limp, hanging a row lower and straighter, the waves of its hem slack.
        XCTAssertEqual(awake.heat, "heat")
        let heat = phase.rows("heat")!.map(Array.init)
        XCTAssertEqual(Self.clothRows(heat).last!, restLow + 1, "hanging lower")
        XCTAssertEqual(heat[19], Array(blankRow), "still off the bar")
        XCTAssertEqual(awake.gesture(named: "sag")?.sky, .heat)
        XCTAssertEqual(awake.routines.first { $0.sky == .heat }?.name, "cool")
        // Its flickers and its answer are drawn for every weather's still, so it is as alive in the weather.
        for still in [rain, "heat", "snow", "snowDeep1", "snowDeep2"] {
            for name in ["blink", "half", "sly", "lookL", "lookR", "ripple1", "ripple2", "shiver2", "wide"] {
                XCTAssertNotNil(phase.index["\(name)@\(still)"], "\(name)@\(still)")
            }
        }
    }

    /// Round 27 (brief 134, George: "Have Phase looking down left for rain instead, he looks weird looking up
    /// constantly"): in the rain each white pupil sits at the lower left of its black eye, watching the water gather
    /// under him, in every awake frame the rain shows. Thunder may glance elsewhere for a tick, but the watch and the
    /// thunder end on that look and every hold in them is the rain's still. By day he still looks down to the right and
    /// in the snow down at the pile; an open eye is several black pixels round one white pupil, never a white eye.
    func testHeLooksDownLeftInTheRain() {
        let awake = phase.plus.awake
        XCTAssertEqual(awake.base(.rain), "rain", "a hold in the rain or the storm is the rain's still")
        let downLeft = ["rain"] + (0...3).map { "rainFall\($0)" } + (0...4).map { "rainDrop\($0)" } + ["stormBack"]
            + ["half", "ripple1", "ripple2", "shiver1", "shiver2", "shiver3"].map { "\($0)@rain" }
        func looks(_ name: String, low: Bool, left: Bool) {
            let eyes = Self.eyes(phase.rows(name)!)
            XCTAssertEqual(eyes.count, 2, "\(name): two open eyes")
            for eye in eyes {
                XCTAssertGreaterThanOrEqual(eye.black, 3, "\(name): an eye of several pixels")
                XCTAssertEqual(eye.pupil.y, low ? eye.box.y.upperBound : eye.box.y.lowerBound, "\(name): its pupil \(low ? "low" : "high")")
                XCTAssertEqual(eye.pupil.x, left ? eye.box.x.lowerBound : eye.box.x.upperBound, "\(name): its pupil to the \(left ? "left" : "right")")
            }
        }
        for name in downLeft { looks(name, low: true, left: true) }
        looks("rest", low: true, left: false)
        for name in ["snow", "snowDeep1", "snowDeep2"] { looks(name, low: true, left: true) }
        // The shiver squeezes his eyes shut: nothing to look with.
        XCTAssertFalse(phase.rows("rainShiver")!.joined().contains("l"))
        XCTAssertTrue(phase.rows("rainShiver")!.joined().contains("k"))
        // The watch and the thunder end on the look; their holds are the rain's still.
        for name in ["watch", "thunder"] {
            let routine = awake.routines.first { $0.name == name }!
            let own = routine.steps.flatMap { step -> [String] in
                if case .frames(let ticks) = step { return ticks.map(\.frame) }
                return []
            }
            XCTAssertTrue(downLeft.contains(own.last!), "\(name) ends on \(own.last!)")
            XCTAssertTrue(routine.steps.contains { if case .hold = $0 { true } else { false } }, "\(name) holds the still")
        }
        // Never a white eye: every white pixel is one pupil in a black eye.
        for frame in phase.frames {
            let rows = frame.rows.map(Array.init)
            for eye in Self.eyes(frame.rows) {
                XCTAssertGreaterThan(eye.black, 0, "\(frame.name): a white pupil in a black eye")
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let x = eye.pupil.x + dx, y = eye.pupil.y + dy
                    guard (0..<20).contains(x), (0..<20).contains(y) else { continue }
                    XCTAssertNotEqual(rows[y][x], "l", "\(frame.name) \(x),\(y): one white pixel, not a white eye")
                }
            }
        }
    }

    /// Asleep it hovers low and slack over the bar, its eyes shut, no smile, no light in them.
    func testAsleepLowAndSlack() {
        let sleep = phase.rows("sleep")!
        let rows = sleep.map(Array.init)
        XCTAssertFalse(sleep.joined().contains("l"), "no light in shut eyes")
        XCTAssertEqual(sleep.joined().filter { $0 == "k" }.count, 4, "two eyes shut, no mouth")
        XCTAssertEqual(sleep.filter { $0.contains("k") }.count, 1, "both on one row")
        XCTAssertGreaterThanOrEqual(Self.clothRows(rows).first!, 9, "low")
        XCTAssertEqual(sleep[19], String(repeating: ".", count: 20), "still floating")
        XCTAssertGreaterThan(phase.difference("sleep", "rest"), 40, "a pose of its own")
        XCTAssertEqual(phase.plus.asleep.gestures.map(\.name), ["breathe", "ripple", "sway", "drip"])
    }

    /// Nothing between it and the "+" (brief 100's seat, until its check exists): on the glass capsule (the lower of
    /// SwiftUI's continuous and circular shapes at each point), every column resting on the edge line reaches the curve
    /// in every still, within under half a point; on the flat field every one sits on the line.
    func testNothingBetweenItAndThePlus() {
        let size = FloatingAddButton.size
        let rect = CGRect(origin: .zero, size: size)
        let shapes = [Capsule(style: .continuous).path(in: rect), Capsule(style: .circular).path(in: rect)]
        // The top edge every quarter point: how far down the first point of both shapes is.
        var tops: [Int: CGFloat] = [:]
        for q in 0...Int(size.width * 4) {
            let x: CGFloat = CGFloat(q) / 4
            var y: CGFloat = 0
            while y < size.height / 2, !shapes.allSatisfy({ $0.contains(CGPoint(x: x, y: y)) }) { y += 0.02 }
            tops[q] = y
        }
        func top(_ x: CGFloat) -> CGFloat { tops[Int((x * 4).rounded())] ?? size.height / 2 }
        let p = CompanionCharacter.pointsPerPixel
        let offset = CompanionPerch.offset(phase, spot: .addButton)
        let spriteWidth: CGFloat = CGFloat(phase.width) * p
        let boxLeft: CGFloat = size.width - spriteWidth + offset.width
        var stills: [String] = []
        for mode in [phase.plus.awake, phase.plus.asleep] { stills.append(contentsOf: mode.stills) }
        XCTAssertEqual(stills.count, 9)
        for name in stills {
            let rows = phase.rows(name)!.map(Array.init)
            let seat = phase.seatRow
            for c in 0..<phase.width where rows[seat - 1][c] != CompanionInk.clear {
                var y = seat - 1
                while y + 1 < rows.count, rows[y + 1][c] != CompanionInk.clear { y += 1 }
                let bottom: CGFloat = CGFloat(y + 1 - seat) * p
                let x0: CGFloat = boxLeft + CGFloat(c) * p
                var lowest: CGFloat = 0
                for k in 0...8 {
                    let step: CGFloat = CGFloat(k) * p / 8
                    lowest = max(lowest, top(x0 + step))
                }
                let gap: CGFloat = lowest - bottom
                XCTAssertLessThanOrEqual(gap, 0.45, "\(name) column \(c): \(gap) pt of background under it")
            }
        }
    }

    /// The UI tests tap just above the "+" (24 pt in from its right edge, 14 pt up) and just under the companion (22 pt
    /// in, 3 pt down): the first is Phase's, the second the "+"'s.
    func testTheUITestsTapsLandOnItAndOnThePlus() {
        let size = FloatingAddButton.size
        let rest = phase.index[phase.plus.awake.rest]!
        let shape = CompanionCharacter.tapShape(runs: phase.drawn[rest], width: phase.width, mirrored: false,
                                                belowRow: phase.seatRow)
        let offset = CompanionPerch.offset(phase, spot: .addButton)
        let spriteWidth: CGFloat = CGFloat(phase.width) * CompanionCharacter.pointsPerPixel
        let left: CGFloat = size.width - spriteWidth + offset.width
        let onIt = CGPoint(x: size.width - 24 - left, y: -14 - offset.height)
        let underIt = CGPoint(x: size.width - 22 - left, y: 3 - offset.height)
        XCTAssertTrue(shape.contains(onIt), "a tap on it is its own")
        XCTAssertFalse(shape.contains(underIt), "a tap under it is the +'s")
    }

    /// Its body, over every theme's window, stands apart from it (a little see-through, so mixed toward it), and its
    /// eyes (the window's colour) stand apart from its body.
    func testItReadsOnEveryTheme() {
        for palette in ThemePalette.all {
            let inks = CompanionInks(palette: palette)
            for ground in [palette.hex.background, palette.hex.surface, palette.hex.elevated] {
                let body = CompanionInks.mix(inks.hex[.accent]!, ground, phase.seeThrough)
                XCTAssertGreaterThan(contrast(body, ground), 2.5, "\(palette.id) body on \(ground)")
                XCTAssertGreaterThan(contrast(body, inks.hex[.ink]!), 2.5, "\(palette.id) eyes on its body")
            }
            XCTAssertEqual(inks.hex[.veil], CompanionInks.mix(palette.hex.accent, palette.hex.background, CompanionInks.veilDusk),
                           "the veil is the accent dimmed toward the background")
            // Its folds (the accent's shade) stand apart from its cloth.
            let fold = CompanionInks.mix(inks.hex[.accentDark]!, palette.hex.background, phase.seeThrough)
            XCTAssertGreaterThan(contrast(CompanionInks.mix(inks.hex[.accent]!, palette.hex.background, phase.seeThrough), fold), 1.5,
                                 "\(palette.id): its folds read")
        }
    }

    /// At 3x every device pixel is one of its inks at that ink's opacity on its row of that frame (round 24: thinning
    /// down its rows, the frame's fade), or clear: crisp squares, see-through where it should be and nowhere else. Round
    /// 25 (brief 129): no glow, so no halo anywhere; every pixel is checked, the black eyes and their white pupils too.
    func testDrawnCrispAtItsOpacity() throws {
        for palette in [ThemePalette.mocha, .slate] {
            let inks = CompanionInks(palette: palette)
            let flourish = phase.field.flourish
            for name in ["rest", "boo", "snowDeep2", "sleep", "thin2", flourish[flourish.count / 2].frame] {
                let frame = phase.index[name]!
                let pose = CompanionPose(frame: frame, mirrored: false)
                let pixels = try render(CompanionSprite(character: phase, pose: pose, inks: inks), scale: 3)
                XCTAssertEqual(pixels.width, phase.width * 6, "laid out at its own size, the halo beyond it")
                let rows = phase.frames[frame].rows.map(Array.init)
                let lights: [(x: Int, y: Int)] = phase.glow.isEmpty ? [] : (0..<phase.height).flatMap { y in (0..<phase.width).filter { rows[y][$0] == "l" }.map { (x: $0, y: y) } }
                func nearLight(_ x: Int, _ y: Int) -> Bool { lights.contains { abs($0.x - x) <= 2 && abs($0.y - y) <= 2 } }
                for y in 0..<phase.height {
                    for x in 0..<phase.width {
                        let c = rows[y][x]
                        let px = pixels.at(x * 6 + 3, y * 6 + 3)
                        let ink = CompanionInk(rawValue: c)
                        let solid = ink.map { !phase.fades($0) } ?? false
                        if nearLight(x, y) && !solid { continue }
                        guard let ink else {
                            XCTAssertEqual(px.alpha, 0, "\(name) \(x),\(y)")
                            continue
                        }
                        let opacity: Double = phase.opacity(ink, pose: frame, row: y)
                        let alpha: Int = Int((opacity * 255).rounded())
                        XCTAssertLessThanOrEqual(abs(px.alpha - alpha), 2, "\(palette.id) \(name) \(x),\(y) \(c)")
                        // Premultiplied: the ink's colour times its opacity.
                        let want: [Int] = CompanionInks.rgb(inks.hex[ink]!).map { Int((Double($0) * opacity).rounded()) }
                        for (have, need) in zip(px.rgb, want) {
                            XCTAssertLessThanOrEqual(abs(have - need), 3, "\(palette.id) \(name) \(x),\(y) \(c)")
                        }
                        // A whole square: the block's corners are the same pixel.
                        let corner = pixels.at(x * 6, y * 6)
                        XCTAssertLessThanOrEqual(abs(corner.alpha - px.alpha), 2, "\(name) \(x),\(y): crisp")
                    }
                }
            }
        }
    }

    /// Round 24 (brief 121): his body comes and goes in his moves, his eyes never. His breath thins him as he bobs up
    /// and fills him as he comes down; a tap dips him twice; the phase fades him from the hem up to a faint crown round
    /// his eyes (round 25) and fills him back from the crown down; through the bar he fades; asleep he is fainter and
    /// his breath fills him.
    func testHisOpacityMoves() {
        func fade(_ name: String) -> Double { phase.looks[phase.index[name]!].fade }
        func light(_ name: String) -> Double { phase.looks[phase.index[name]!].light }
        XCTAssertEqual(fade("rest"), 1)
        XCTAssertLessThan(fade("bobUp"), fade("bobDown"))
        XCTAssertEqual(fade("bobDown"), 1)
        let awake = phase.plus.awake
        XCTAssertEqual(phase.rows("dip"), phase.rows("rest"), "a dip is the rest, half there")
        XCTAssertEqual(awake.answer.ticks.filter { $0.frame == "dip" }.count, 2, "a tap: two quick dips")
        XCTAssertLessThanOrEqual(fade("dip"), 0.5)
        // The phase, in order: thinning, eyes alone, filling back.
        let flourish = phase.plus.flourish.map(\.frame)
        let order = ["thin1", "thin2", "thin3", "gone", "back1", "back2", "back3"]
        let at = order.map { flourish.firstIndex(of: $0)! }
        XCTAssertEqual(at, at.sorted(), "fading out, then back")
        XCTAssertGreaterThan(fade("thin1"), fade("thin2"))
        XCTAssertGreaterThan(fade("thin2"), fade("thin3"))
        XCTAssertLessThan(fade("back1"), fade("back2"))
        XCTAssertLessThan(fade("back2"), fade("back3"))
        func lowestCloth(_ name: String) -> Int? { Self.clothRows(phase.rows(name)!.map(Array.init)).last }
        XCTAssertLessThan(lowestCloth("thin3")!, lowestCloth("thin1")!, "from the hem up")
        XCTAssertLessThan(lowestCloth("back1")!, lowestCloth("back2")!, "back from the crown down")
        // Round 25 (brief 129): the phase ends at a faint body, its faintest beat, with no glow anywhere.
        XCTAssertLessThan(fade("gone"), fade("thin3"))
        XCTAssertLessThan(fade("gone"), fade("back1"))
        XCTAssertGreaterThanOrEqual(fade("gone"), 0.2, "faint, not gone")
        XCTAssertEqual(fade("goneL"), fade("gone"))
        XCTAssertEqual(fade("goneR"), fade("gone"))
        XCTAssertLessThanOrEqual(lowestCloth("gone")!, lowestCloth("thin3")!, "from the hem up")
        for frame in phase.frames { XCTAssertEqual(frame.light, 1, "\(frame.name): no light to flare") }
        XCTAssertEqual(light("rest"), 1)
        // Through the bar it fades and fills again.
        XCTAssertLessThan(fade("under"), fade("sinkA"))
        XCTAssertGreaterThan(fade("upA"), fade("upEyes"))
        // Asleep: fainter than awake; its breath fills it.
        XCTAssertLessThanOrEqual(fade("sleep"), 0.8)
        XCTAssertGreaterThan(fade("sleepIn"), fade("sleep"))
        XCTAssertEqual(fade("sleepRain"), fade("sleep"))
        XCTAssertEqual(fade("sleepSnow"), fade("sleep"))
        // Composites fade as their frames do.
        let over = phase.drawnIndex("dip", over: "rain", rest: "rest")
        XCTAssertNotEqual(over, phase.index["dip"]!)
        XCTAssertEqual(phase.looks[over].fade, fade("dip"))
        // Reduce Transparency: the body solid, never below half.
        XCTAssertEqual(phase.opacity(.accent, pose: phase.index["rest"]!, row: 16, reduceTransparency: true), 1)
        XCTAssertEqual(phase.opacity(.accent, pose: phase.index["thin3"]!, row: 6, reduceTransparency: true), 0.5)
        // See-through for the eye: full at the crown, nearly clear at the hem.
        let rest = phase.index["rest"]!
        XCTAssertEqual(phase.opacity(.accent, pose: rest, row: 5), 0.72, accuracy: 1e-9)
        XCTAssertLessThan(phase.opacity(.accent, pose: rest, row: 17), 0.25)
    }

    // MARK: - Helpers

    /// The rows with cloth in them (its own inks, `a`, `r`, the veil `v`), top to bottom.
    static func clothRows(_ rows: [[Character]]) -> [Int] {
        rows.indices.filter { y in rows[y].contains { "arv".contains($0) } }
    }

    /// From the first to the last pixel drawn on a row, the snow on the bar left out.
    static func span(_ row: [Character]) -> ClosedRange<Int>? {
        let xs = row.indices.filter { row[$0] != CompanionInk.clear && !"sbc".contains(row[$0]) }
        guard let first = xs.first, let last = xs.last else { return nil }
        return first...last
    }

    /// The unbroken runs of cloth along a row (the waves of a hem).
    static func runs(_ row: [Character]) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        var start: Int?
        for x in 0...row.count {
            let on = x < row.count && "arv".contains(row[x])
            if on, start == nil { start = x }
            if !on, let s = start { out.append(s...(x - 1)); start = nil }
        }
        return out
    }

    /// Each white pupil (`l`) and its black eye: the run of `k` touching it, and the eye's box with the pupil in it.
    static func eyes(_ rows: [String]) -> [(pupil: (x: Int, y: Int), black: Int, box: (x: ClosedRange<Int>, y: ClosedRange<Int>))] {
        let g = rows.map(Array.init)
        let h = g.count, w = g.first?.count ?? 0
        let steps = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        func black(_ x: Int, _ y: Int) -> Bool { (0..<w).contains(x) && (0..<h).contains(y) && g[y][x] == "k" }
        var out: [(pupil: (x: Int, y: Int), black: Int, box: (x: ClosedRange<Int>, y: ClosedRange<Int>))] = []
        for y in 0..<h {
            for x in 0..<w where g[y][x] == "l" {
                var seen = Set<[Int]>()
                var stack = steps.filter { black(x + $0.0, y + $0.1) }.map { [x + $0.0, y + $0.1] }
                while let p = stack.popLast() {
                    guard seen.insert(p).inserted else { continue }
                    stack += steps.filter { black(p[0] + $0.0, p[1] + $0.1) }.map { [p[0] + $0.0, p[1] + $0.1] }
                }
                let xs = seen.map { $0[0] } + [x], ys = seen.map { $0[1] } + [y]
                out.append((pupil: (x: x, y: y), black: seen.count, box: (x: xs.min()!...xs.max()!, y: ys.min()!...ys.max()!)))
            }
        }
        return out
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func at(_ x: Int, _ y: Int) -> (rgb: [Int], alpha: Int) {
            let row: Int = y * width
            let i: Int = (row + x) * 4
            let r = Int(bytes[i])
            let g = Int(bytes[i + 1])
            let b = Int(bytes[i + 2])
            let a = Int(bytes[i + 3])
            return ([r, g, b], a)
        }
    }

    /// Round 39 (brief 191). George: "I like Phase (although he could perhaps use a bit more detail)", and over four
    /// rounds "tiny adjustments to his body (not his face!) … I really do like him so don't ruin him please". The detail
    /// is in the cloth and nowhere else: against 0.9.21 (the `v0.9.21` tag, digests in the generated block at the end of
    /// this file), in every frame his face (every `k` and `l`) and his outline (the pixels that are not clear) are
    /// 0.9.21's; the pixels the detail recoloured are listed frame by frame, each a pixel of cloth turned into one of
    /// his own inks, at most as many in a frame as the detail has; and with those put back, every frame is 0.9.21's
    /// pixel for pixel. `rest` and `sleep` carry the whole detail, and it rides the cloth through most of his moves.
    /// The way back to 0.9.21's Phase is in the commit that added this test.
    func testTheClothHasItsDetailAndNothingElseMoved() throws {
        func digest(_ s: String) -> String {
            SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        func every(_ frames: [(name: String, rows: [String])], _ map: (Character) -> Character = { $0 }) -> String {
            digest(frames.sorted { $0.name < $1.name }
                .map { $0.name + "\n" + $0.rows.map { String($0.map(map)) }.joined(separator: "\n") }
                .joined(separator: "\n"))
        }
        let now = phase.frames.map { (name: $0.name, rows: $0.rows) }
        XCTAssertEqual(now.count, Self.v0921.frames, "no frame added or taken away")
        XCTAssertEqual(every(now) { "kl".contains($0) ? $0 : "." }, Self.v0921.face, "not one pixel of his face moved")
        XCTAssertEqual(every(now) { $0 == "." ? "." : "#" }, Self.v0921.outline, "his outline did not move")

        let cloth: Set<Character> = ["a", "r", "e", "v"]
        let most = max(Self.detailOnRest.count, Self.detailOnSleep.count)
        var undone: [(name: String, rows: [String])] = []
        for frame in now {
            var rows = frame.rows.map(Array.init)
            let carried = (Self.carried[frame.name] ?? "").split(separator: " ")
            XCTAssertLessThanOrEqual(carried.count, most, "\(frame.name): a few pixels at most")
            for entry in carried {
                let part = entry.split(separator: ",")
                let x = try XCTUnwrap(Int(part[0])), y = try XCTUnwrap(Int(part[1]))
                let was = Character(String(part[2])), ink = Character(String(part[3]))
                XCTAssertTrue(cloth.contains(was) && cloth.contains(ink), "\(frame.name) \(x),\(y): cloth into cloth")
                XCTAssertEqual(rows[y][x], ink, "\(frame.name) \(x),\(y) carries the detail")
                rows[y][x] = was
            }
            undone.append((frame.name, rows.map { String($0) }))
        }
        XCTAssertEqual(every(undone), Self.v0921.every, "with the detail taken off, every frame is 0.9.21's")

        for (still, detail) in [("rest", Self.detailOnRest), ("sleep", Self.detailOnSleep)] {
            let rows = try XCTUnwrap(phase.rows(still)).map(Array.init)
            XCTAssertFalse(detail.isEmpty, "\(still): the cloth has its detail")
            for pixel in detail {
                XCTAssertEqual(rows[pixel.y][pixel.x], pixel.ink, "\(still) \(pixel.x),\(pixel.y)")
            }
            XCTAssertEqual(Self.carried[still]?.split(separator: " ").count, detail.count, "\(still): all of it")
        }
        XCTAssertGreaterThan(Self.carried.count, 120, "it rides the cloth through most of his \(now.count) frames")
    }

    private func render<V: View>(_ view: V, scale: CGFloat) throws -> Pixels {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let image = try XCTUnwrap(renderer.cgImage)
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Pixels(width: width, height: height, bytes: bytes)
    }

    private func linear(_ v: Int) -> Double {
        let s: Double = Double(v) / 255
        if s <= 0.03928 { return s / 12.92 }
        let shifted: Double = (s + 0.055) / 1.055
        return pow(shifted, 2.4)
    }

    private func luminance(_ hex: String) -> Double {
        let c: [Int] = CompanionInks.rgb(hex)
        let r: Double = 0.2126 * linear(c[0])
        let g: Double = 0.7152 * linear(c[1])
        let b: Double = 0.0722 * linear(c[2])
        return r + g + b
    }

    private func contrast(_ a: String, _ b: String) -> Double {
        let la = luminance(a), lb = luminance(b)
        let light: Double = max(la, lb) + 0.05
        let dark: Double = min(la, lb) + 0.05
        return light / dark
    }
}

// BEGIN GENERATED by brief 191's carry191.py (notes folder round-39/191/workshop): do not edit by hand.
// Candidate A; 0.9.21's digests are of the `v0.9.21` tag's frames.
extension CompanionPhaseTests {
    /// 0.9.21's Phase (the `v0.9.21` tag): its frame count, and the digests of every frame (each name and its
    /// rows, in name order, by newlines), of its face (every pixel but `k` and `l` cleared) and of its outline
    /// (every pixel that is not clear as `#`).
    static let v0921 = (frames: 165, every: "3573e3728e5c5ca3a2c4d00fced51310abab6054b41c6eba1388a639d21b4311",
                        face: "5d5181a607825e2554b8e96cecb2c8b30944dc8b52ea8d1659aa708b82ad4f1c",
                        outline: "60111020a3d257c2af69a37fe5f0ba61a7aa4fc49494df5712d55002ecf35c96")
    /// The detail on `rest` and on `sleep` (x, y, ink); the hot day's is the rest's, moved with its cloth.
    static let detailOnRest: [(x: Int, y: Int, ink: Character)] = [(6, 13, "r"), (14, 13, "r"), (15, 14, "r"), (16, 15, "r")]
    static let detailOnSleep: [(x: Int, y: Int, ink: Character)] = [(6, 15, "r"), (15, 15, "r"), (16, 16, "r")]
    /// Every frame the detail is carried onto, with each pixel it recoloured: "x,y,was,now" by spaces.
    static let carried: [String: String] = [
        "along": "4,13,a,r 12,13,a,r 13,14,a,r 14,15,a,r",
        "alongL": "4,13,a,r 12,13,a,r 13,14,a,r 14,15,a,r",
        "alongR": "4,13,a,r 12,13,a,r 13,14,a,r 14,15,a,r",
        "back": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "back3": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "blink": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "blink@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "blink@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "blink@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "blink@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "blink@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "bobDown": "6,14,a,r 14,14,a,r 15,15,a,r 16,16,a,r",
        "bobUp": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "boo": "14,13,a,r",
        "dip": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "flake0": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "flake1": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "flake2": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "flake3": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "flake4": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "half": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "half@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "half@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "half@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "half@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "half@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "heatSag": "7,14,a,r 15,14,a,r 16,15,a,r",
        "home1": "5,13,a,r 13,13,a,r 14,14,a,r 15,15,a,r",
        "home2": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookL": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookL@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "lookL@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookL@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookL@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "lookL@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "lookR": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookR@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "lookR@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookR@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookR@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "lookR@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "lookUp": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "lookUp@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainDrop0": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainDrop1": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainDrop2": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainDrop3": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainDrop4": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainFall0": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainFall1": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainFall2": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainFall3": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rainShiver": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "rest": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "ripple1": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "ripple1@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "ripple1@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "ripple1@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "ripple1@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "ripple1@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "ripple2": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "ripple2@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "ripple2@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "ripple2@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "ripple2@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "ripple2@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "rise1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "rise2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "shiver1": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver1@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "shiver1@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver1@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver1@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "shiver1@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "shiver2": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver2@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "shiver2@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver2@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver2@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "shiver2@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "shiver3": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver3@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "shiver3@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver3@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "shiver3@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "shiver3@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "sinkA": "6,16,a,r 14,16,a,r 15,17,a,r 16,18,a,r",
        "sleep": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepDrip0": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepDrip1": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepDrip2": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepIn": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepIn@sleepRain": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepPeek": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepPeek@sleepRain": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepPeekOpen": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepPeekOpen@sleepRain": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepRain": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepRipple": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepRipple@sleepRain": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepSnow": "6,15,a,r 15,15,a,r 16,16,a,r",
        "sleepSway": "5,15,a,r 14,15,a,r 15,16,a,r",
        "sleepSway@sleepRain": "5,15,a,r 14,15,a,r 15,16,a,r",
        "sly": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "sly@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "sly@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "sly@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "sly@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "sly@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "slyL": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "slyL@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "slyL@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "slyL@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "slyL@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "slyL@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "slyR": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "slyR@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "slyR@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "slyR@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "slyR@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "slyR@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "stormBack": "5,13,a,r 13,13,a,r 14,14,a,r",
        "stormPeek": "3,13,a,r 11,13,a,r 12,14,a,r",
        "stormStart": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "sweep0": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
        "sweep1": "5,13,a,r 13,13,a,r 14,14,a,r",
        "sweep2": "4,12,a,r 12,12,a,r 13,13,a,r",
        "sweep3": "13,12,a,r 14,13,a,r 15,14,a,r",
        "sweep4": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "swoopL": "4,11,a,r 12,11,a,r 13,12,a,r",
        "swoopLow": "3,14,a,r 11,14,a,r 12,15,a,r",
        "swoopUp": "4,12,a,r 12,12,a,r 13,13,a,r 14,14,a,r",
        "thin1": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "upA": "4,16,a,r 12,16,a,r 13,17,a,r",
        "wide": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "wide@heat": "7,14,a,r 15,14,a,r 16,15,a,r",
        "wide@rain": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "wide@snow": "6,13,a,r 14,13,a,r 15,14,a,r 16,15,a,r",
        "wide@snowDeep1": "6,12,a,r 14,12,a,r 15,13,a,r 16,14,a,r",
        "wide@snowDeep2": "6,11,a,r 14,11,a,r 15,12,a,r 16,13,a,r",
    ]
}
// END GENERATED by brief 191's carry191.py.
