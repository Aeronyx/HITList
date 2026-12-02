import CryptoKit
import XCTest
@testable import HITList

/// Drawings George has said to keep (round 23, 2026-11-12, on 0.9.6: "Hush is actually the perfect example of a
/// good rework … Keep the new Hush"). A change to one of them fails here, so it is a decision and never a side
/// effect; the digests are of each frame's rows joined by newlines, first computed from the `v0.9.6` tag.
/// Round 24 (brief 125, George: "Hush: done for now") gave the 18 frames it draws whole for the rain their water, and
/// 5 new ones (the drop's landing, and asleep in the rain a still and its drop); the other 75 stayed 0.9.6's.
/// Round 39 (brief 192; George, 2026-12-02: "although I love the vibe of Hush, something about his colorway and sprites
/// feels a bit unfinished") is the next decision: one finish, by script, on all 98 frames, no pose moved. The ears'
/// lining is frost (`f`) wherever the ear is, where `r` sat on the ear's own value and did not read at real size; the
/// crown's outline is joined, the body's sides and underside shaded, the toes rounded; asleep the lone lining pixel on
/// each cheek is cheek; under the rain's hood the brim's shade is the hood's `d`, not the window's own colour; the right
/// ear's flick mirrors the left's; the ears held out to cool bend a row at a time; the falling flake stays snow. The
/// digests are now that drawing's. 0.9.21's, all 98 frames in name order, for the record:
/// b295762271dcc303ccf99c0eaa024587e38074320cf0ff4bb0a1b27cea160a78.
final class CompanionKeptTests: XCTestCase {
    private func digest(_ rows: [String]) -> String {
        SHA256.hash(data: Data(rows.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func testHushIsRoundThirtyNinesPixelForPixel() {
        let hush = CompanionCharacter.hush
        let stills: [String: String] = [
            "rest": "c1adccafc0bcd3b0d199ccf263160663b630843f01c8d31414a8394a23cbb1f7",
            "rain": "b47c6dad4bd8ad01856c86f0256a9c9accfd509264db6383b51bd7511dc8087e",
            "snow": "c45ed11aba2cc0d6c6a656734fc645d68771a517d39f784970c19be4fea0ec7a",
            "snow2": "1147142fabe9be4bea7b62eb2d47d7e7c6d02c562a22ed46e2623022d5a53ef0",
            "snow3": "2b221cb051e898758580f01172b13b40d4cbd5388b4899936ae2ac2e7c3f4602",
            "hot": "5906b4c4c075a8ae303d731fd15a64ebf6e413fe94f1dbd0151581ded7ba1291",
            "sleep": "771a41230f90af11beef3eb71c6c26565d36c23957ae7fd1e07a8558411ea121",
            "sleepSnow": "24ef00f358ed692164bf74f785571a9ce1b5354a68f28d743f57e6d667223a0f",
            "sleepRain": "0f12729dcf3e4da25aa1a9431df37fbef3c02462bd354de22ca4d4a8caf20a3f",
        ]
        for (name, expected) in stills {
            XCTAssertEqual(hush.rows(name).map(digest), expected, "Hush's \(name) is round 39's")
        }
        // Every frame of it, in name order: its moves are kept as well as its stills.
        XCTAssertEqual(hush.frames.count, 98)
        XCTAssertEqual(Self.hushWet.count, 23)
        XCTAssertEqual(Set(Self.hushWet).subtracting(hush.frames.map(\.name)), [], "every rain frame named is one of Hush's")
        XCTAssertEqual(digest(hush.frames.sorted { $0.name < $1.name }.map { $0.name + "\n" + $0.rows.joined(separator: "\n") }),
                       "73ac9cf22248359831107e70ac08c9d4117046c800a669db9ffb3a8695ee0123", "all 98 frames are round 39's")
        // Its own colours (pinned here, with the drawing, since round 39; until then in `CompanionSpriteTests`, with the
        // accent's shade where frost is now).
        XCTAssertEqual(hush.inks, [.ink, .dark, .mid, .light, .accent, .frost])
    }

    /// Round 39 (brief 192): the finish changed inks, never a pose. In every frame the pixels that are not clear are
    /// 0.9.21's, but for the outline it closed: where the right ear's bend now mirrors the left's, and the inner corner
    /// of each ear held out to cool, a row after the outer one. Nothing that was drawn is clear now.
    static let hushOutlineClosed: [String: [(x: Int, y: Int)]] = {
        let bend = [(x: 14, y: 15)]
        let cool = [(x: 4, y: 14), (x: 15, y: 14)]
        var out: [String: [(x: Int, y: Int)]] = ["earFlickR": bend, "earsBoth": bend, "sunHalf": bend]
        for name in ["hot", "hPant", "earFlick@hot", "earFlickR@hot", "hFlop", "earsOut", "sunOut", "hOffFlap", "hOffSlide"] {
            out[name] = cool
        }
        return out
    }()

    func testHushsShapesAreZeroNineTwentyOnes() {
        let hush = CompanionCharacter.hush
        XCTAssertEqual(Self.hushOutlineClosed.count, 12, "twelve frames have an outline closed")
        XCTAssertEqual(Self.hushOutlineClosed.values.map(\.count).reduce(0, +), 21, "by 21 pixels in all")
        var masks: [String] = []
        for frame in hush.frames.sorted(by: { $0.name < $1.name }) {
            var rows = frame.rows.map { Array($0.map { $0 == CompanionInk.clear ? Character(".") : Character("#") }) }
            for pixel in Self.hushOutlineClosed[frame.name] ?? [] {
                XCTAssertEqual(rows[pixel.y][pixel.x], "#", "\(frame.name) (\(pixel.x), \(pixel.y)) is drawn")
                rows[pixel.y][pixel.x] = "."
            }
            masks.append(frame.name + "\n" + rows.map { String($0) }.joined(separator: "\n"))
        }
        XCTAssertEqual(digest(masks), "ea8a049bf073b5646bdab456a86317b0d07d33143417162936068ac5e2237056",
                       "every frame's shape is 0.9.21's but for the outline closed")
        // The lining is frost wherever the ear is: nothing of Hush is left in the accent's shade.
        XCTAssertFalse(hush.frames.contains { $0.rows.contains { $0.contains("r") } }, "no r left")
    }

    /// The frames Hush draws whole for the rain (its stills, the drop off its hood, its drip routine, thunder's
    /// frames and the ear flicks drawn for the hood), which round 24 gives water.
    static let hushWet: Set<String> = [
        "rain", "hRimA", "hRimB", "hRimC", "hdA", "hdB", "hdC", "hdD", "hdE", "hdF", "hdG", "hShakeL", "hShakeR",
        "hoodTug", "hoodTugBlink", "startle", "wideRain", "earFlick@rain", "earFlickR@rain",
        "sleepRain", "sleepDripA", "sleepDripB", "sleepDripC",
    ]

    /// Round 24 (brief 125, George: "During rain, they should have little droplets bead off of them every once in a
    /// while, and have some droplets stick around or tiny puddles pool around their feet"): in the rain, awake and
    /// asleep, in both places, Hush's hood (or, asleep, its shawl of ears) carries a few beads in the water's blue, one
    /// hanging from its lowest tip; a small puddle lies on the surface it sits on, beside its feet; now and then the
    /// bead lets go and lands in the puddle. Every frame drawn whole for the rain carries the same puddle, and every
    /// drop in them is water, none in its own pale inks.
    func testHushsRainIsWet() throws {
        let hush = CompanionCharacter.hush
        let water: Set<Character> = ["p", "h", "u"]
        let ground = hush.seatRow - 1
        for place in CompanionPlace.allCases {
            let posture = hush.posture(place)
            XCTAssertEqual(posture.awake.rain, "rain", "\(place)")
            XCTAssertEqual(posture.asleep.rain, "sleepRain", "\(place): asleep in the rain, a still of its own")
            XCTAssertEqual(posture.asleep.gestures.filter { $0.sky == .rain }.map(\.name), ["drip"], "\(place)")
            XCTAssertEqual(posture.awake.gestures.filter { $0.sky == .rain && $0.flicker }.map(\.name), ["rimDrip"])
        }
        for still in ["rain", "sleepRain"] {
            let rows = try XCTUnwrap(hush.rows(still)).map(Array.init)
            // The puddle: four to eight pixels on the surface, one glint, a deep pixel, narrower than Hush.
            let puddle = rows[ground].filter { water.contains($0) }
            XCTAssertTrue((4...8).contains(puddle.count), "\(still): a puddle of \(puddle.count)")
            XCTAssertEqual(puddle.filter { $0 == "h" }.count, 1, "\(still): one glint")
            XCTAssertTrue(puddle.contains("u"), "\(still)")
            for y in hush.seatRow..<hush.height {
                XCTAssertFalse(rows[y].contains { water.contains($0) }, "\(still) row \(y): nothing under the seat")
            }
            // Beads above it: two to four, none touching another, and one hanging (two tall) from a tip.
            var beads = 0
            var hangs = false
            for y in 0..<ground {
                for x in 0..<hush.width where water.contains(rows[y][x]) {
                    if y > 0, water.contains(rows[y - 1][x]) { hangs = true; continue }
                    beads += 1
                }
            }
            XCTAssertTrue((2...4).contains(beads), "\(still): \(beads) beads")
            XCTAssertTrue(hangs, "\(still): one hangs from the tip")
            // Asleep in the rain it is as it sleeps (its ears round it like a shawl), its water aside.
            if still == "sleepRain" {
                let sleep = try XCTUnwrap(hush.rows("sleep")).map(Array.init)
                for y in 0..<hush.height {
                    for x in 0..<hush.width where !water.contains(rows[y][x]) {
                        XCTAssertEqual(rows[y][x], sleep[y][x], "sleepRain (\(x), \(y)) is its sleep")
                    }
                }
            }
        }
        // Every frame drawn whole for the rain carries the puddle (or, as the drop lands, the puddle's glint jumping).
        let puddle = String(try XCTUnwrap(hush.rows("rain"))[ground])
        let asleepPuddle = String(try XCTUnwrap(hush.rows("sleepRain"))[ground])
        for name in Self.hushWet {
            let row = String(try XCTUnwrap(hush.rows(name))[ground])
            let want = name.hasPrefix("sleep") ? asleepPuddle : puddle
            let moved = zip(row, want).filter { $0 != $1 }.count
            XCTAssertLessThanOrEqual(moved, 3, "\(name): the puddle is there")
            XCTAssertTrue(row.contains("h"), "\(name): the puddle is there")
            // Every drop is the water's: nothing of its pale inks hangs off the hood or falls.
            let rows = try XCTUnwrap(hush.rows(name)).map(Array.init)
            for y in 0..<hush.seatRow {
                for x in 0..<hush.width where rows[y][x] == "l" {
                    let neighbours = [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)].filter {
                        (0..<hush.width).contains($0.0) && (0..<hush.height).contains($0.1)
                    }
                    XCTAssertTrue(neighbours.contains { rows[$0.1][$0.0] != CompanionInk.clear },
                                  "\(name) (\(x), \(y)): a drop in its own pale ink")
                }
            }
        }
        // The drop lets go: one pixel of water clear of the bead, then the puddle's glint jumps.
        let drop = try XCTUnwrap(hush.rows("hRimB")).map(Array.init)
        let rain = try XCTUnwrap(hush.rows("rain")).map(Array.init)
        let falling = (0..<ground).flatMap { y in (0..<hush.width).filter { drop[y][$0] != rain[y][$0] && water.contains(drop[y][$0]) } }
        XCTAssertEqual(falling.count, 1, "one drop in the air")
        XCTAssertNotEqual(try XCTUnwrap(hush.rows("hRimC"))[ground], String(rain[ground]), "it lands in the puddle")
    }
}
