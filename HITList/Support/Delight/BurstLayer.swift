import QuartzCore
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A holiday's burst as Core Animation plays it (round 46, brief 248): the way of each particle, known from its beginning
/// (`ParticleField.state`), is written down once and handed over, and from then on the burst costs this app nothing.
///
/// Until 1.0.4 a SwiftUI `Canvas` drew every frame of it on the main thread, beside the list that was closing over the row. And the first
/// time a shape is drawn that way, iOS builds a program for the graphics processor and the main thread waits for it, 0.3 s on a simulator:
/// that is how long the first completion with a holiday's burst stood still. Once built the programs are kept, also through launches, which
/// fits what George saw on New Year's Eve (slow at first, and smooth "after a moment"). Of a layer's path Core Animation's own process draws
/// the picture, which has its programs ready.
@MainActor
enum BurstLayer {
    /// How often a second a particle's place is written down; between two of them it goes straight.
    static let rate = 60.0

    /// The burst at `origin`, from `start` on (`CACurrentMediaTime`). `scale`: the screen's pixels in a point.
    static func make(_ field: ParticleField, at origin: CGPoint, start: CFTimeInterval = CACurrentMediaTime(), scale: CGFloat) -> CALayer {
        let burst = CALayer()
        burst.position = origin
        let colors = field.kind.palette.map(color)
        for particle in field.particles {
            let layer = shape(of: particle, colors, scale)
            // Nothing before its time and nothing after it.
            layer.opacity = 0
            layer.add(way(of: particle, in: field, start: start), forKey: "way")
            burst.addSublayer(layer)
        }
        return burst
    }

    private static func color(_ color: Color) -> CGColor {
        #if os(iOS)
        UIColor(color).cgColor
        #else
        NSColor(color).cgColor
        #endif
    }

    private static func shape(of particle: HolidayParticle, _ colors: [CGColor], _ scale: CGFloat) -> CALayer {
        func filled(_ path: Path, _ color: CGColor) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.contentsScale = scale
            layer.path = path.applying(CGAffineTransform(scaleX: particle.size, y: particle.size)).cgPath
            layer.fillColor = color
            return layer
        }
        let body = filled(ParticlePaths.path(for: particle.shape), colors[particle.color % colors.count])
        guard particle.shape == .pumpkin else { return body }
        let whole = CALayer()
        whole.addSublayer(body)
        whole.addSublayer(filled(ParticlePaths.pumpkinStem, colors[2]))
        return whole
    }

    private static func way(of particle: HolidayParticle, in field: ParticleField, start: CFTimeInterval) -> CAAnimation {
        let steps = max(1, Int((particle.life * rate).rounded(.up)))
        var places: [NSValue] = [], opacities: [NSNumber] = []
        places.reserveCapacity(steps + 1)
        opacities.reserveCapacity(steps + 1)
        for step in 0...steps {
            let now = field.state(of: particle, at: particle.delay + particle.life * Double(step) / Double(steps))
            places.append(NSValue(caTransform3D: place(now, size: particle.size)))
            opacities.append(NSNumber(value: now.opacity))
        }
        let moves = CAKeyframeAnimation(keyPath: "transform"), fades = CAKeyframeAnimation(keyPath: "opacity")
        moves.values = places
        fades.values = opacities
        let both = CAAnimationGroup()
        both.animations = [moves, fades]
        both.duration = particle.life
        both.beginTime = start + particle.delay
        return both
    }

    /// Scaled, turned and then put in its place, of a shape that is `size` across already.
    private static func place(_ state: ParticleState, size: Double) -> CATransform3D {
        let scaled = CATransform3DMakeScale(state.scale.width / size, state.scale.height / size, 1)
        let turned = CATransform3DConcat(scaled, CATransform3DMakeRotation(state.angle, 0, 0, 1))
        return CATransform3DConcat(turned, CATransform3DMakeTranslation(state.offset.x, state.offset.y, 0))
    }
}
