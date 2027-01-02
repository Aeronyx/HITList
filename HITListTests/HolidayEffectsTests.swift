import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 44: the holiday particle bursts (budget, motion, determinism), what a completion celebrates under
/// which settings, the overlay stage's bookkeeping, the holiday accent, the rare visitor and the Debug
/// launch arguments.
@MainActor
final class HolidayEffectsTests: XCTestCase {
    private var suites: [String] = []

    private func makeDefaults() -> UserDefaults {
        let name = "HITListTests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        for name in suites { UserDefaults.standard.removePersistentDomain(forName: name) }
        suites = []
    }

    // MARK: - Particle fields

    func testEveryHolidayHasABurst() {
        for holiday in Holiday.allCases {
            XCTAssertTrue(HolidayBurstKind.allCases.contains(holiday.burst), "\(holiday)")
        }
        XCTAssertEqual(Holiday.christmas.burst, .snow)
        XCTAssertEqual(Holiday.independenceDay.burst, .fireworks)
        XCTAssertEqual(Holiday.newYear.burst, .goldFireworks)
    }

    func testEveryBurstStaysWithinItsBudget() {
        for kind in HolidayBurstKind.allCases {
            for seed: UInt64 in [0, 1, 42, 9_999, .max] {
                let field = ParticleField(kind: kind, seed: seed)
                XCTAssertFalse(field.particles.isEmpty, "\(kind)")
                XCTAssertLessThanOrEqual(field.particles.count, ParticleField.maxParticles, "\(kind)")
                XCTAssertLessThanOrEqual(field.duration, ParticleField.maxDuration, "\(kind)")
                for p in field.particles {
                    XCTAssertLessThanOrEqual(p.delay + p.life, field.duration + 1e-9, "\(kind)")
                    XCTAssertGreaterThan(p.life, 0.2, "\(kind)")
                }
            }
        }
        XCTAssertEqual(ParticleField.maxParticles, 60)
        XCTAssertEqual(ParticleField.maxDuration, 1.2)
    }

    func testParticlesStartAtTheCheckboxAndAreGoneAtTheEnd() {
        for kind in HolidayBurstKind.allCases {
            let field = ParticleField(kind: kind, seed: 7)
            var visibleMidway = 0
            for p in field.particles {
                // Born near the checkbox (fireworks' later shells a little above it).
                let born = field.state(of: p, at: p.delay)
                XCTAssertLessThan(hypot(born.offset.x, born.offset.y), 40, "\(kind)")
                // Nothing before its delay or after its life.
                if p.delay > 0 { XCTAssertEqual(field.state(of: p, at: p.delay / 2).opacity, 0, "\(kind)") }
                XCTAssertEqual(field.state(of: p, at: p.delay + p.life).opacity, 0, accuracy: 1e-9, "\(kind)")
                XCTAssertEqual(field.state(of: p, at: field.duration + 0.5).opacity, 0, "\(kind)")
                let mid = field.state(of: p, at: p.delay + p.life / 2)
                if mid.opacity > 0.3 { visibleMidway += 1 }
                XCTAssertTrue(mid.offset.x.isFinite && mid.offset.y.isFinite && mid.angle.isFinite, "\(kind)")
                // Stays near the row: a short effect, not a screen-wide one.
                XCTAssertLessThan(hypot(mid.offset.x, mid.offset.y), 160, "\(kind)")
            }
            XCTAssertEqual(visibleMidway, field.particles.count, "\(kind): every particle shows halfway through its life")
        }
    }

    func testSnowDriftsDownAndFireworksBurstOutward() {
        let snow = ParticleField(kind: .snow, seed: 3)
        let falling = snow.particles.filter { p in
            snow.state(of: p, at: p.delay + p.life * 0.95).offset.y > snow.state(of: p, at: p.delay + p.life * 0.5).offset.y
        }
        XCTAssertGreaterThan(falling.count, snow.particles.count * 3 / 4, "snow ends drifting down")

        let fireworks = ParticleField(kind: .fireworks, seed: 3)
        for p in fireworks.particles {
            let early = fireworks.state(of: p, at: p.delay + 0.02), later = fireworks.state(of: p, at: p.delay + 0.25)
            let d0 = hypot(early.offset.x - p.start.x, early.offset.y - p.start.y)
            let d1 = hypot(later.offset.x - p.start.x, later.offset.y - p.start.y)
            XCTAssertGreaterThan(d1, d0, "sparks fly out from their shell's centre")
        }
    }

    func testTheSameSeedMakesTheSameBurst() {
        let a = ParticleField(kind: .leaves, seed: 11), b = ParticleField(kind: .leaves, seed: 11)
        let c = ParticleField(kind: .leaves, seed: 12)
        XCTAssertEqual(a.particles.map(\.start), b.particles.map(\.start))
        XCTAssertNotEqual(a.particles.map(\.start), c.particles.map(\.start))
    }

    // MARK: - What a completion celebrates

    func testABurstNeedsAHolidayHolidayTouchesAndMotion() {
        func decide(_ holiday: Holiday?, touches: Bool = true, calm: Bool = false) -> CompletionCelebration {
            CompletionCelebration.decide(holiday: holiday, holidayTouches: touches, rareSurprises: false,
                                         calmMotion: calm, visitorRoll: false)
        }
        XCTAssertEqual(decide(.christmas).burst, .snow)
        XCTAssertEqual(decide(.halloween).burst, .spooky)
        XCTAssertEqual(decide(nil), .none)
        XCTAssertEqual(decide(.christmas, touches: false), .none)
        XCTAssertEqual(decide(.christmas, calm: true), .none, "Reduce Motion / Reduce Effects: no particles")
    }

    func testHolidayAtADateFollowsTheCalendarUnlessForced() {
        let christmasEve = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        let ordinary = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 12))!
        XCTAssertEqual(HolidayDelight.holiday(at: christmasEve, launch: .none), .christmas)
        XCTAssertNil(HolidayDelight.holiday(at: ordinary, launch: .none))
        let forced = DelightLaunchOptions(arguments: ["HITList", "-forceHoliday", "july4"])
        XCTAssertEqual(HolidayDelight.holiday(at: ordinary, launch: forced), .independenceDay)
    }

    func testHolidayTouchesDefaultsOn() {
        let defaults = makeDefaults()
        XCTAssertTrue(HolidayDelight.holidayTouchesEnabled(in: defaults))
        defaults.set(false, forKey: Preferences.holidayTouches)
        XCTAssertFalse(HolidayDelight.holidayTouchesEnabled(in: defaults))
    }

    func testLaunchArgumentsNameAHoliday() {
        XCTAssertEqual(DelightLaunchOptions(arguments: ["app", "-forceHoliday", "christmas"]).forcedHoliday, .christmas)
        XCTAssertEqual(DelightLaunchOptions(arguments: ["app", "-forceHoliday", "Halloween", "-other"]).forcedHoliday, .halloween)
        XCTAssertNil(DelightLaunchOptions(arguments: ["app", "-forceHoliday"]).forcedHoliday)
        XCTAssertNil(DelightLaunchOptions(arguments: ["app", "-forceHoliday", "festivus"]).forcedHoliday)
        XCTAssertNil(DelightLaunchOptions(arguments: ["app"]).forcedHoliday)
    }

    // MARK: - The stage

    func testTheStageKeepsAFewBurstsAndForgetsFinishedOnes() {
        var model = DelightStageModel()
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        XCTAssertTrue(model.isIdle)
        for i in 0..<5 {
            model.add(ParticleField(kind: .snow, seed: UInt64(i)), at: .zero, now: t0.addingTimeInterval(Double(i) * 0.05))
        }
        XCTAssertEqual(model.bursts.count, DelightStageModel.maxBursts, "the oldest go first")
        XCTAssertFalse(model.isIdle)
        model.prune(now: t0.addingTimeInterval(0.5))
        XCTAssertEqual(model.bursts.count, DelightStageModel.maxBursts, "still running")
        model.prune(now: t0.addingTimeInterval(5))
        XCTAssertTrue(model.isIdle)
        XCTAssertNil(model.endsAt)
    }

    // MARK: - Holiday touches (the accent)

    func testEveryHolidayHasAnAccent() {
        for holiday in Holiday.allCases {
            XCTAssertFalse(HolidayAccent.symbol(for: holiday).isEmpty, "\(holiday)")
        }
        XCTAssertEqual(HolidayAccent.symbol(for: .christmas), "snowflake")
    }

    func testTheAccentNeedsHolidayTouches() {
        let defaults = makeDefaults()
        let christmasEve = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        let ordinary = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 12))!
        XCTAssertEqual(HolidayAccent.current(at: christmasEve, defaults: defaults, launch: .none), .christmas)
        XCTAssertNil(HolidayAccent.current(at: ordinary, defaults: defaults, launch: .none))
        defaults.set(false, forKey: Preferences.holidayTouches)
        XCTAssertNil(HolidayAccent.current(at: christmasEve, defaults: defaults, launch: .none))
    }

    // MARK: - The rare visitor

    func testTheVisitorComesAboutOnceInTenThousand() {
        XCTAssertEqual(RareVisitor.odds, 10_000)
        var g = SplitMix64(seed: 2026)
        let visits = (0..<1_000_000).reduce(0) { n, _ in n + (RareVisitor.rolls(using: &g) ? 1 : 0) }
        XCTAssertTrue((60...140).contains(visits), "\(visits) visits in a million")
    }

    func testTheVisitorNeedsRareSurprisesAndMotion() {
        func decide(rare: Bool = true, roll: Bool = true, calm: Bool = false) -> Bool {
            CompletionCelebration.decide(holiday: nil, holidayTouches: true, rareSurprises: rare,
                                         calmMotion: calm, visitorRoll: roll).visitor
        }
        XCTAssertTrue(decide())
        XCTAssertFalse(decide(roll: false))
        XCTAssertFalse(decide(rare: false))
        XCTAssertFalse(decide(calm: true), "Reduce Motion skips it")
        // A holiday burst and the visitor together.
        let both = CompletionCelebration.decide(holiday: .christmas, holidayTouches: true, rareSurprises: true,
                                                calmMotion: false, visitorRoll: true)
        XCTAssertEqual(both, CompletionCelebration(burst: .snow, visitor: true))
    }

    func testRareSurprisesDefaultsOn() {
        let defaults = makeDefaults()
        XCTAssertTrue(HolidayDelight.rareSurprisesEnabled(in: defaults))
        defaults.set(false, forKey: Preferences.rareSurprises)
        XCTAssertFalse(HolidayDelight.rareSurprisesEnabled(in: defaults))
    }

    func testTheVisitorCrossesTheWholeWindowInTwoSeconds() {
        XCTAssertEqual(RareVisitor.duration, 2.0)
        let width: CGFloat = 402
        let start = RareVisitor.position(at: 0, width: width, cruise: 80)
        let end = RareVisitor.position(at: RareVisitor.duration, width: width, cruise: 80)
        XCTAssertLessThanOrEqual(start.x + RareVisitor.size.width, 0, "starts off the left edge")
        XCTAssertGreaterThanOrEqual(end.x - RareVisitor.trailLength, width, "its wake has left the right edge")
        var last = start.x
        for step in 1...20 {
            let p = RareVisitor.position(at: Double(step) / 10, width: width, cruise: 80)
            XCTAssertGreaterThanOrEqual(p.x, last, "always swims forward")
            XCTAssertEqual(p.y + RareVisitor.size.height / 2, 80, accuracy: 6, "stays on its line, bobbing a little")
            last = p.x
        }
    }

    func testTheSpriteIsRectangular() {
        for map in [RareVisitor.Sprite.tailUpMap, RareVisitor.Sprite.tailDownMap] {
            XCTAssertEqual(map.count, RareVisitor.Sprite.height)
            for row in map { XCTAssertEqual(row.count, RareVisitor.Sprite.width, row) }
        }
        XCTAssertFalse(RareVisitor.Sprite.tailUp.isEmpty)
        XCTAssertFalse(RareVisitor.Sprite.tailDown.isEmpty)
    }

    func testLaunchArgumentsForceTheVisitor() {
        XCTAssertTrue(DelightLaunchOptions(arguments: ["app", "-forceRareVisitor"]).forceRareVisitor)
        XCTAssertTrue(DelightLaunchOptions(arguments: ["app", "-forceRareVisitor", "YES"]).forceRareVisitor)
        XCTAssertFalse(DelightLaunchOptions(arguments: ["app", "-forceRareVisitor", "NO"]).forceRareVisitor)
        XCTAssertFalse(DelightLaunchOptions(arguments: ["app"]).forceRareVisitor)
    }

    func testTheStageHoldsOneVisitorAtATime() {
        var model = DelightStageModel()
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        model.launchVisitor(now: t0, cruise: 80)
        model.launchVisitor(now: t0.addingTimeInterval(0.5), cruise: 80)
        XCTAssertEqual(model.visitorStart, t0, "a second roll mid-crossing doesn't restart it")
        XCTAssertEqual(model.endsAt, t0.addingTimeInterval(RareVisitor.duration))
        model.prune(now: t0.addingTimeInterval(RareVisitor.duration + 0.1))
        XCTAssertTrue(model.isIdle)
    }

    // MARK: - Drawing (both platforms)

    /// How many pixels of a 200 × 200 canvas the drawing touches.
    private func paintedPixels(_ draw: @escaping (GraphicsContext, CGSize) -> Void) throws -> Int {
        let renderer = ImageRenderer(content: Canvas { context, size in draw(context, size) }.frame(width: 200, height: 200))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 20 }.count
    }

    /// Where a particle's layer is at a moment, as Core Animation goes from one of the places it was given to the next: straight.
    private func place(of layer: CALayer, at time: CFTimeInterval) throws -> (transform: CGAffineTransform, opacity: CGFloat)? {
        let way = try XCTUnwrap(layer.animation(forKey: "way") as? CAAnimationGroup), passed = (time - way.beginTime) / way.duration
        guard (0...1).contains(passed) else { return nil }
        let moves = try XCTUnwrap(way.animations?.first as? CAKeyframeAnimation), fades = try XCTUnwrap(way.animations?.last as? CAKeyframeAnimation)
        let places = try XCTUnwrap(moves.values as? [NSValue]).map { CATransform3DGetAffineTransform($0.caTransform3DValue) }, opacities = try XCTUnwrap(fades.values as? [NSNumber]).map(\.doubleValue)
        XCTAssertEqual(places.count, opacities.count)
        let at = passed * Double(places.count - 1), from = min(Int(at), places.count - 2), share = CGFloat(at) - CGFloat(from), a = places[from], b = places[from + 1]
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * share }
        return (CGAffineTransform(a: between(a.a, b.a), b: between(a.b, b.b), c: between(a.c, b.c), d: between(a.d, b.d), tx: between(a.tx, b.tx), ty: between(a.ty, b.ty)),
                between(opacities[from], opacities[from + 1]))
    }

    /// A burst's layers as they are `time` seconds in, and the same burst as a canvas drew it until 1.0.4: both on 200 x 200 points, at two
    /// pixels a point.
    private func pictures(of field: ParticleField, at time: TimeInterval) throws -> (layers: [UInt8], canvas: [UInt8]) {
        let side = 400, center = CGPoint(x: 100, y: 100)
        func bytes(_ draw: (CGContext) -> Void) throws -> [UInt8] {
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            draw(context)
            return pixels
        }
        let burst = BurstLayer.make(field, at: center, start: 1000, scale: 2)
        let layers = try bytes { context in
            // Counted from the top, as in the app.
            context.translateBy(x: 0, y: CGFloat(side))
            context.scaleBy(x: 2, y: -2)
            for particle in burst.sublayers ?? [] {
                guard let now = try? place(of: particle, at: 1000 + time) else { continue }
                context.saveGState()
                context.translateBy(x: burst.position.x, y: burst.position.y)
                context.concatenate(now.transform)
                context.setAlpha(now.opacity)
                for shape in [particle] + (particle.sublayers ?? []) {
                    guard let shape = shape as? CAShapeLayer, let path = shape.path, let color = shape.fillColor else { continue }
                    context.addPath(path)
                    context.setFillColor(color)
                    context.fillPath()
                }
                context.restoreGState()
            }
        }
        let renderer = ImageRenderer(content: Canvas { context, _ in field.draw(at: time, origin: center, in: context) }.frame(width: 200, height: 200))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        return (layers, try bytes { $0.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side)) })
    }

    private func painted(_ pixels: [UInt8]) -> Int { stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 20 }.count }

    /// Core Animation plays what the canvas drew (round 46): the same particles in the same places, colors and strength at any moment.
    func testEveryBurstLooksAsTheCanvasDrewIt() throws {
        for kind in HolidayBurstKind.allCases {
            let field = ParticleField(kind: kind, seed: 5)
            for time in [0.1, 0.2, 0.4, 0.7] {
                let (layers, canvas) = try pictures(of: field, at: time)
                XCTAssertGreaterThan(painted(canvas), 20, "\(kind) draws something at \(time)")
                let differs = stride(from: 0, to: canvas.count, by: 4).filter { start in (0..<4).contains { abs(Int(layers[start + $0]) - Int(canvas[start + $0])) > 48 } }.count
                XCTAssertLessThan(differs, max(12, painted(canvas) / 15), "\(kind) at \(time): only edges may differ, of \(painted(canvas)) pixels")
            }
            let after = try pictures(of: field, at: field.duration + 0.1)
            XCTAssertEqual(painted(after.layers), 0, "\(kind) leaves nothing behind")
        }
    }

    /// The whole way of every particle is handed over at once: no view is drawn for it, and nothing of it is left to the main thread.
    func testABurstIsPlayedByItself() throws {
        for kind in HolidayBurstKind.allCases {
            let field = ParticleField(kind: kind, seed: 9), burst = BurstLayer.make(field, at: .zero, start: 50, scale: 3)
            XCTAssertEqual(burst.sublayers?.count, field.particles.count)
            for (layer, particle) in zip(burst.sublayers ?? [], field.particles) {
                let way = try XCTUnwrap(layer.animation(forKey: "way") as? CAAnimationGroup)
                XCTAssertEqual(way.beginTime, 50 + particle.delay, accuracy: 1e-6)
                XCTAssertEqual(way.duration, particle.life, accuracy: 1e-6)
                XCTAssertEqual(way.animations?.count, 2)
                XCTAssertEqual(layer.opacity, 0, "unseen before and after")
            }
        }
        var layers = BurstLayers()
        let stage = CALayer()
        for seed in 0..<5 { layers.play(ParticleField(kind: .goldFireworks, seed: UInt64(seed)), at: .zero, in: stage, scale: 2) }
        XCTAssertEqual(stage.sublayers?.count, DelightStageModel.maxBursts, "the oldest give way")
        layers.clear()
        XCTAssertEqual(stage.sublayers?.count ?? 0, 0)
    }

    func testTheVisitorDrawsOnItsLine() throws {
        let painted = try paintedPixels { context, size in
            RareVisitor.draw(at: 1.0, width: size.width, cruise: 40, in: context)
        }
        XCTAssertGreaterThan(painted, 200, "the whale is on screen halfway across")
        let gone = try paintedPixels { context, size in
            RareVisitor.draw(at: RareVisitor.duration + 0.1, width: size.width, cruise: 40, in: context)
        }
        XCTAssertEqual(gone, 0)
    }

    /// The overlay's own view has the visitor and nothing else to draw: the bursts are layers.
    func testTheOverlaysViewDrawsTheVisitorAndNothingElse() throws {
        func painted(_ stage: DelightStage) throws -> Int {
            let renderer = ImageRenderer(content: DelightStageView(stage: stage).frame(width: 500, height: 240))
            renderer.scale = 1
            guard let image = renderer.cgImage else { return 0 }
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 20 }.count
        }
        let burst = DelightStage()
        burst.play(CompletionCelebration(burst: .snow, visitor: false), at: CGPoint(x: 200, y: 100))
        XCTAssertFalse(burst.model.isIdle)
        XCTAssertEqual(try painted(burst), 0)
        var seen = 0
        // It crosses in two seconds: on a busy machine another one sets out.
        for _ in 0..<10 where seen == 0 {
            let stage = DelightStage()
            stage.play(CompletionCelebration(burst: .snow, visitor: true), at: CGPoint(x: 200, y: 100))
            for _ in 0..<10 where seen == 0 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                seen = try painted(stage)
            }
        }
        XCTAssertGreaterThan(seen, 20)
    }

    #if os(macOS)
    // MARK: - The Mac overlay

    /// The panel covers the window's content exactly, sits above it as a child, never takes the mouse,
    /// and leaves with `hide`.
    func testTheMacOverlayLiesOverTheWindowsContent() throws {
        let host = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 480),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.orderFront(nil)
        defer { host.orderOut(nil) }
        let overlay = DelightOverlay()
        overlay.show(stage: DelightStage(), over: host)
        let panel = try XCTUnwrap(overlay.panel)
        let content = try XCTUnwrap(host.contentView)
        XCTAssertEqual(panel.frame, host.convertToScreen(content.convert(content.bounds, to: nil)))
        XCTAssertTrue(host.childWindows?.contains(panel) == true)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.isOpaque)
        // The rare visitor's canvas fills it.
        let ground = try XCTUnwrap(panel.contentView)
        XCTAssertEqual(ground.subviews.first?.frame, ground.bounds)
        overlay.hide()
        XCTAssertFalse(host.childWindows?.contains(panel) == true)
        XCTAssertFalse(panel.isVisible)
    }

    /// Played in the panel, a burst is seen round the place it was given, counted from the content's top left, and is gone with the panel.
    func testTheMacOverlayPlaysABurstWhereTheCheckboxIs() throws {
        let host = NSWindow(contentRect: NSRect(x: -3000, y: 200, width: 640, height: 480), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.orderFront(nil)
        defer { host.orderOut(nil) }
        let overlay = DelightOverlay(), checkbox = CGPoint(x: 160, y: 90)
        overlay.show(stage: DelightStage(), over: host)
        defer { overlay.hide() }
        let content = try XCTUnwrap(overlay.panel?.contentView), layer = try XCTUnwrap(content.layer)
        XCTAssertTrue(content.isFlipped)
        /// The middle of all that shows in the panel now, as its layers draw it.
        func middle() throws -> CGPoint? {
            let width = Int(content.bounds.width), height = Int(content.bounds.height)
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            (layer.presentation() ?? layer).render(in: context)
            let seen = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 60 }.map { ($0 - 3) / 4 }
            guard seen.count > 15 else { return nil }
            return CGPoint(x: seen.map { Double($0 % width) }.reduce(0, +) / Double(seen.count), y: seen.map { Double($0 / width) }.reduce(0, +) / Double(seen.count))
        }
        XCTAssertNil(try middle(), "nothing before")
        // What a view there looks like, which AppKit puts where it belongs: its frame counts from the top in a flipped view.
        let stand = NSView(frame: CGRect(x: checkbox.x - 10, y: checkbox.y - 10, width: 20, height: 20))
        stand.wantsLayer = true
        stand.layer?.backgroundColor = .white
        content.addSubview(stand)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let wanted = try XCTUnwrap(try middle())
        stand.removeFromSuperview()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNil(try middle())
        var found: CGPoint?
        // On a Mac with too much to do a burst may be over before it is looked at: another one then.
        for _ in 0..<20 where found == nil {
            overlay.play(ParticleField(kind: .snow, seed: 3), at: checkbox)
            for _ in 0..<12 where found == nil {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                found = try middle()
            }
        }
        let place = try XCTUnwrap(found, "a burst is seen")
        XCTAssertEqual(place.x, wanted.x, accuracy: 30)
        XCTAssertEqual(place.y, wanted.y, accuracy: 30)
        overlay.hide()
        XCTAssertNil(try middle(), "and nothing after")
    }

    /// A view's `.global` frame (what the row reports) is measured from the top-left of the window's
    /// content view (under the title bar), which is where the overlay's canvas starts too.
    func testGlobalFramesAreMeasuredFromTheContentsTopLeft() throws {
        final class Box { var frame: CGRect? }
        let box = Box()
        let root = VStack(spacing: 0) {
            Color.clear.frame(height: 120)
            HStack(spacing: 0) {
                Color.clear.frame(width: 30, height: 20)
                Color.red.frame(width: 24, height: 20)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.frame = $0 }
                Spacer()
            }
            .frame(height: 20)
            Spacer()
        }
        let host = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 400, height: 400),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = NSHostingView(rootView: root.frame(width: 400, height: 400))
        host.orderFront(nil)
        defer { host.orderOut(nil) }
        host.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let frame = try XCTUnwrap(box.frame)
        // SwiftUI keeps the content below the title bar (its safe area), so the red box is 120 pt under it.
        let titleBar = host.frame.height - host.contentLayoutRect.height
        XCTAssertEqual(frame.minX, 30, accuracy: 0.5)
        XCTAssertEqual(frame.minY, titleBar + 120, accuracy: 0.5)
    }
    #endif
}

/// A burst as a SwiftUI canvas drew each of its frames until 1.0.4: what it has to look like.
private extension ParticleField {
    func draw(at time: TimeInterval, origin: CGPoint, in context: GraphicsContext) {
        for p in particles {
            let s = state(of: p, at: time)
            guard s.opacity > 0.01, s.scale.width > 0, s.scale.height > 0 else { continue }
            var c = context
            c.opacity = s.opacity
            c.translateBy(x: origin.x + s.offset.x, y: origin.y + s.offset.y)
            c.rotate(by: .radians(s.angle))
            c.scaleBy(x: s.scale.width, y: s.scale.height)
            let color = kind.palette[p.color % kind.palette.count]
            switch p.shape {
            case .pumpkin:
                c.fill(ParticlePaths.pumpkin, with: .color(color))
                c.fill(ParticlePaths.pumpkinStem, with: .color(kind.palette[2]))
            default:
                c.fill(ParticlePaths.path(for: p.shape), with: .color(color))
            }
        }
    }
}
