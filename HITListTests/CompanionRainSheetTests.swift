import XCTest
import SwiftUI
import ImageIO
import HITListCore
@testable import HITList

/// Round 44 (George: "It's pouring rain outside but my creature (Glim) doesn't appear to be getting rained on (on
/// macOS…)"): every creature in the Mac's seat, plain beside rain, awake and asleep, drawn as the app draws it; and
/// that each has a wet still for both, its water above the edge of the field it sits on.
@MainActor
final class CompanionRainSheetTests: XCTestCase {
    private static let mac = CompanionSeatTests.Host(name: "Mac", spot: .searchField, scale: 2)

    private func stage(asleep: Bool, _ sky: CompanionSky) -> CompanionStage {
        CompanionStage(since: .distantPast, place: .field, look: CompanionLook(asleep: asleep, weather: .init(sky)), sky: sky)
    }

    private func pose(_ character: CompanionCharacter, asleep: Bool, _ sky: CompanionSky) -> CompanionPose {
        CompanionClock(character: character).restPose(at: .now, stage: stage(asleep: asleep, sky))
    }

    /// Its water, in sprite pixels: above the field's edge, and in all.
    private func water(_ character: CompanionCharacter, _ pose: CompanionPose) -> (above: Int, all: Int) {
        var above = 0, all = 0
        for run in character.drawn[pose.frame] where CompanionInk.waterInks.contains(run.ink) {
            all += run.length
            if run.y < character.seatRow { above += run.length }
        }
        return (above, all)
    }

    func testEveryCreatureIsRainedOnInTheMacsSeatAwakeAndAsleep() {
        XCTAssertEqual(CompanionCharacter.all.count, 8)
        for character in CompanionCharacter.all {
            for asleep in [false, true] {
                let dry = pose(character, asleep: asleep, .clear), wet = pose(character, asleep: asleep, .rain)
                let what = "\(character.id) \(asleep ? "asleep" : "awake")"
                XCTAssertNotEqual(dry, wet, what)
                XCTAssertEqual(water(character, dry).all, 0, "\(what), dry")
                let drops = water(character, wet)
                print("Rain on the field: \(what) \(drops.above) of \(drops.all) water pixels above the edge")
                XCTAssertGreaterThanOrEqual(drops.above, 6, "\(what): to be seen above the field")
                XCTAssertEqual(pose(character, asleep: asleep, .storm), wet, "\(what): a storm is rain too")
            }
        }
    }

    /// The sheet, two creatures to a line, each on its own theme: three times the size it has on a Mac, and that size.
    func testRenderTheSheet() throws {
        let slate = ThemePalette.slate
        let looks: [(name: String, asleep: Bool, sky: CompanionSky)] =
            [("awake", false, .clear), ("awake, rain", false, .rain), ("asleep", true, .clear), ("asleep, rain", true, .rain)]
        func picture(_ character: CompanionCharacter, _ palette: ThemePalette, _ pose: CompanionPose, zoom: CGFloat) throws -> Image {
            // The field's trailing end, where the creature sits.
            let scene = CompanionSeatTests.Scene(character: character, pose: pose, host: Self.mac, palette: palette)
                .frame(width: 72, alignment: .trailing).clipped()
            let renderer = ImageRenderer(content: scene)
            renderer.scale = Self.mac.scale * zoom
            return Image(decorative: try XCTUnwrap(renderer.cgImage), scale: Self.mac.scale)
        }
        func cell(_ character: CompanionCharacter) throws -> some View {
            let palette = ThemePalette.all.first { CompanionCast.character(forTheme: $0.id, launch: .none).id == character.id } ?? slate
            let drawn = try looks.map { look in
                let pose = pose(character, asleep: look.asleep, look.sky)
                return (large: try picture(character, palette, pose, zoom: 3), real: try picture(character, palette, pose, zoom: 1))
            }
            return VStack(alignment: .leading, spacing: 8) {
                Text(character.name).font(HITType.headline).foregroundStyle(Color(hex: slate.hex.text))
                HStack(spacing: 8) {
                    ForEach(looks.indices, id: \.self) { i in
                        VStack(spacing: 6) {
                            drawn[i].large
                            drawn[i].real
                            Text(looks[i].name).font(HITType.caption).foregroundStyle(Color(hex: slate.hex.secondaryText))
                        }
                    }
                }
            }
        }
        let cells = try CompanionCharacter.all.map(cell)
        let sheet = VStack(alignment: .leading, spacing: 24) {
            ForEach(Array(stride(from: 0, to: cells.count, by: 2)), id: \.self) { i in
                HStack(alignment: .top, spacing: 32) {
                    cells[i]
                    if i + 1 < cells.count { cells[i + 1] }
                }
            }
        }
        .padding(24)
        .background(Color.black)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(renderer.cgImage), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let picture = XCTAttachment(data: data as Data, uniformTypeIdentifier: "public.png")
        picture.name = "rain on the Mac's field"
        picture.lifetime = .keepAlways
        add(picture)
    }
}
