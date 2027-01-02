import SwiftUI
#if os(iOS)
import UIKit
#endif

// Today's button in the iPhone's bar is a card with the Flipboard on its back (round 46; George, of four drawings: "do both Behind Today via
// force touch as well as Top Left above Today so we don't hide it from users who don't know about the force touch option").

/// A finger that stays on a button of the bar. After `duration` it has asked for what is on the other side, and lifting it is no press
/// any more.
///
/// It goes by the button's own press (`TabItemPressStyle`) and is no gesture of its own. So a plain press waits for nothing, the system's long
/// presses have nobody to share the finger with, and a finger that slides off the button holds nothing.
@MainActor @Observable
final class TabHold {
    /// Longer than a slow tap, shorter than the half a second after which iOS opens a menu: this has nothing to read first.
    nonisolated static let duration: TimeInterval = 0.4

    /// It has lasted. The press that it was part of is over once the finger is up.
    private(set) var isHeld = false
    @ObservationIgnored private var next: Task<Void, Never>?

    /// A finger is down; `then` once it has stayed. Nil: there is nothing behind this button, or the finger is the system's.
    func begin(then: (() -> Void)?) {
        next?.cancel()
        isHeld = false
        guard let then else { return }
        TapHaptic.prepareHold()
        next = after(Self.duration) { [weak self] in
            self?.isHeld = true
            then()
        }
    }

    /// The finger is up, or has left the button. Whether the button's action comes before or after this is SwiftUI's business: it finds the hold
    /// either way, and the next press, VoiceOver's too, does not.
    func end() {
        next?.cancel()
        guard isHeld else { return }
        next = after(0.05) { [weak self] in self?.isHeld = false }
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { work() }
        }
    }
}

/// A card that turns over about its upright middle: how far round it is at every moment, and the same in steps for Core Animation, which
/// turns it by itself. As with the pill (`IslandPillView`): the app is building the page that was asked for meanwhile, and nothing that it
/// draws itself moves until that is done.
struct CardTurn: Equatable {
    /// 0: the front is up; 1: the back.
    private(set) var from: Double
    private(set) var to: Double
    private(set) var began: TimeInterval = 0

    /// Lying still.
    init(at side: Double) { (from, to) = (side, side) }

    /// Turned to the other side from `now` on, from wherever it is.
    func turned(to side: Double, at now: TimeInterval) -> CardTurn {
        var turn = self
        (turn.from, turn.to, turn.began) = (self.side(at: now), side, now)
        return turn
    }

    /// How far round it is. A little more than 1 for a moment: it is let fall, not put down.
    func side(at now: TimeInterval) -> Double {
        let time = now - began
        if time <= 0 { return from }
        return time >= Self.duration ? to : from + (to - from) * Self.progress(time)
    }

    static let duration: TimeInterval = 0.65
    /// From 0 to 1 along `HITMotion.SpringSpec.cardTurn`.
    static func progress(_ time: TimeInterval) -> Double {
        let spring = HITMotion.SpringSpec.cardTurn, pace = 2 * Double.pi / spring.response
        let swing = pace * (1 - spring.damping * spring.damping).squareRoot()
        return 1 - exp(-spring.damping * pace * time) * (cos(swing * time) + spring.damping * pace / swing * sin(swing * time))
    }

    #if os(iOS)
    /// One for every frame of an ordinary screen: between two the card goes straight on.
    private static let steps = 39
    private func sides(_ steps: Int) -> [Double] { (0...steps).map { side(at: began + Self.duration * Double($0) / Double(steps)) } }

    /// The turn of something that lies flat when the card shows `side`, seen from as far as a card in a hand.
    func animation(from side: Double) -> CAAnimation {
        let turn = CAKeyframeAnimation(keyPath: "transform")
        turn.values = sides(Self.steps).map { NSValue(caTransform3D: Self.transform(at: $0 - side)) }
        turn.duration = Self.duration
        return turn
    }

    /// A face is seen for as long as it is turned this way: to the moment when the card stands on its edge, or from it on.
    func visibility(of side: Double) -> CAAnimation {
        let seen = CAKeyframeAnimation(keyPath: "opacity"), sides = sides(1000), isSeen = sides.map { abs($0 - side) < 0.5 }
        let edge = isSeen.firstIndex { $0 != isSeen[0] } ?? sides.count - 1
        seen.values = [isSeen[0], isSeen[edge]].map { $0 ? 1 : 0 }
        seen.keyTimes = [0, NSNumber(value: Double(edge) / 1000), 1]
        seen.calculationMode = .discrete
        seen.duration = Self.duration
        return seen
    }

    private static func transform(at turns: Double) -> CATransform3D {
        var seen = CATransform3DIdentity
        seen.m34 = -1 / 240
        return CATransform3DRotate(seen, CGFloat(turns) * .pi, 0, 1, 0)
    }
    #endif
}

#if os(iOS)
/// Two faces of one button, back to back: the one on show, and the other one on its way when `showsBack` changes.
struct TabCard: UIViewRepresentable {
    let front: TabFace
    let back: TabFace
    let showsBack: Bool
    /// Reduce Motion, or HITList's own Reduce effects: the one fades into the other.
    let isCalm: Bool

    func makeUIView(context: Context) -> TabCardView { TabCardView(front: front, back: back, showsBack: showsBack) }

    func updateUIView(_ view: TabCardView, context: Context) { view.show(front, back, showsBack: showsBack, isCalm: isCalm) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TabCardView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

final class TabCardView: UIView {
    private let front: UIHostingController<TabFace>
    private let back: UIHostingController<TabFace>
    private(set) var turn: CardTurn
    var showsBack: Bool { turn.to == 1 }

    init(front: TabFace, back: TabFace, showsBack: Bool) {
        self.front = UIHostingController(rootView: front)
        self.back = UIHostingController(rootView: back)
        turn = CardTurn(at: showsBack ? 1 : 0)
        super.init(frame: .zero)
        // The button around it takes the finger and has the name.
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        for face in [self.front, self.back] {
            face.safeAreaRegions = []
            face.view.backgroundColor = .clear
            addSubview(face.view)
        }
        settle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    /// By the middle and the size: a frame means nothing while the card turns.
    override func layoutSubviews() {
        super.layoutSubviews()
        for face in [front, back] {
            face.view.bounds.size = bounds.size
            face.view.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    func show(_ front: TabFace, _ back: TabFace, showsBack: Bool, isCalm: Bool) {
        // The front goes as it was: lit, if it was, though its page is no longer on show.
        if !showsBack { self.front.rootView = front }
        self.back.rootView = back
        guard showsBack != self.showsBack else { return }
        guard window != nil, !isCalm else {
            turn = CardTurn(at: showsBack ? 1 : 0)
            guard window != nil else { return settle() }
            return UIView.animate(withDuration: HITMotion.Role.standard.arrival, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) { self.settle() }
        }
        turn = turn.turned(to: showsBack ? 1 : 0, at: CACurrentMediaTime())
        for (face, side) in [(self.front.view!, 0.0), (self.back.view!, 1.0)] {
            face.layer.add(turn.animation(from: side), forKey: "turn")
            face.layer.add(turn.visibility(of: side), forKey: "seen")
        }
        UIView.performWithoutAnimation { settle() }
    }

    /// As it lies when nothing moves. Said while the card still turns, so that it lies so even if nobody has time to say it then.
    private func settle() {
        front.view.alpha = showsBack ? 0 : 1
        back.view.alpha = showsBack ? 1 : 0
    }
}
#else
/// The Mac has no bar.
struct TabCard: View {
    let front: TabFace
    let back: TabFace
    let showsBack: Bool
    let isCalm: Bool

    var body: some View { showsBack ? back : front }
}
#endif
