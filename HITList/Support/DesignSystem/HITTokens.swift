import SwiftUI
import HITListCore
#if canImport(UIKit)
import UIKit
#endif

// The design system's shared numbers. Components in this folder read these instead of inventing their
// own; views outside it should too. Colors stay in `Theme` and `Priority.color`; this file only adds
// the few the controls need. See README.md in this folder for which component to use where.

/// Spacing scale. Use these for padding and stack spacing; anything else is a one-off that needs a reason.
enum HITSpacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

/// Corner radii. `pill` is large enough to round any control into a capsule.
enum HITRadius {
    static let chip: CGFloat = 6
    static let field: CGFloat = 10
    static let card: CGFloat = 14
    static let pill: CGFloat = 999
}

/// Inter, the app typeface: six static 18 pt cuts from `Resources/Fonts/Inter/static`, registered through
/// Info.plist (`UIAppFonts` on iOS, `ATSApplicationFontsPath` on macOS) and loaded by PostScript name, so
/// `inter(14, .bold)` is "Inter18pt-Bold" at 14 pt. (iOS resolves only a variable font's default instance
/// by name, which is why the variable files stay out of the bundle.) Pass `relativeTo:` for Dynamic Type.
/// SF Symbols keep `.font(.system(size:weight:))`; this is for text.
enum HITFont {
    static func inter(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle? = nil) -> Font {
        let name = postScriptName(weight)
        if let style { return .custom(name, size: size, relativeTo: style) }
        return .custom(name, fixedSize: size)
    }

    /// The bundled cut for a SwiftUI weight. Thin and ultra-light fall back to Light, black to ExtraBold.
    static func postScriptName(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light: return "Inter18pt-Light"
        case .medium: return "Inter18pt-Medium"
        case .semibold: return "Inter18pt-SemiBold"
        case .bold: return "Inter18pt-Bold"
        case .heavy, .black: return "Inter18pt-ExtraBold"
        default: return "Inter18pt-Regular"
        }
    }

    /// Call once at launch, before any window draws. iOS: navigation bar titles (large and inline) in Inter;
    /// SwiftUI has no modifier for them. macOS: text drawn without font smoothing (`smoothsMacText`).
    static func installPlatformAppearance() {
        #if canImport(UIKit)
        let bars = UINavigationBar.appearance()
        if let large = UIFont(name: postScriptName(.bold), size: 34) { bars.largeTitleTextAttributes = [.font: large] }
        if let inline = UIFont(name: postScriptName(.semibold), size: 17) { bars.titleTextAttributes = [.font: inline] }
        #else
        UserDefaults.standard.register(defaults: macTextSmoothingDefaults)
        #endif
    }

    /// Whether the Mac thickens text as it draws it ("font smoothing": every stem about a third of a point
    /// thicker). Off since round 15 (brief 67): George's target row is drawn without it, and with it our Inter
    /// rows read 20% heavier than the target's (stems 2.85 px against 2.37 at 2x; 2.44 without it). Without it
    /// the Mac draws text the way the iPhone always has. Registered for this process only, as the lowest-priority
    /// default, so a smoothing choice set system-wide in Terminal still wins and nothing is written to disk.
    static let smoothsMacText = false
    static var macTextSmoothingDefaults: [String: Any] { smoothsMacText ? [:] : ["AppleFontSmoothing": 0] }
}

/// Type roles, all Inter. Sizes follow each platform's text styles (iOS Dynamic Type default / macOS),
/// except the fixed ones noted. Views use these instead of `.font(.subheadline)` and friends; the root
/// of each window sets `body`, so unstyled `Text` is Inter too.
enum HITType {
    #if os(macOS)
    static let largeTitle = HITFont.inter(26, .bold, relativeTo: .largeTitle)
    static let title1 = HITFont.inter(22, .bold, relativeTo: .title)
    static let title2 = HITFont.inter(17, .semibold, relativeTo: .title2)
    static let title2Bold = HITFont.inter(17, .bold, relativeTo: .title2)
    static let title3 = HITFont.inter(15, .semibold, relativeTo: .title3)
    static let headline = HITFont.inter(13, .bold, relativeTo: .headline)
    static let body = HITFont.inter(13, .regular, relativeTo: .body)
    static let callout = HITFont.inter(12, .regular, relativeTo: .callout)
    static let calloutMedium = HITFont.inter(12, .medium, relativeTo: .callout)
    static let calloutBold = HITFont.inter(12, .bold, relativeTo: .callout)
    static let subheadline = HITFont.inter(11, .regular, relativeTo: .subheadline)
    static let subheadlineMedium = HITFont.inter(11, .medium, relativeTo: .subheadline)
    static let subheadlineSemibold = HITFont.inter(11, .semibold, relativeTo: .subheadline)
    static let footnote = HITFont.inter(10, .regular, relativeTo: .footnote)
    static let caption = HITFont.inter(10, .regular, relativeTo: .caption)
    static let captionBold = HITFont.inter(10, .bold, relativeTo: .caption)
    static let caption2 = HITFont.inter(10, .medium, relativeTo: .caption2)
    static let caption2Semibold = HITFont.inter(10, .semibold, relativeTo: .caption2)
    /// Button and chip labels.
    static let control = HITFont.inter(13, .medium, relativeTo: .body)
    #else
    static let largeTitle = HITFont.inter(34, .bold, relativeTo: .largeTitle)
    static let title1 = HITFont.inter(28, .bold, relativeTo: .title)
    static let title2 = HITFont.inter(22, .semibold, relativeTo: .title2)
    static let title2Bold = HITFont.inter(22, .bold, relativeTo: .title2)
    static let title3 = HITFont.inter(20, .semibold, relativeTo: .title3)
    static let headline = HITFont.inter(17, .semibold, relativeTo: .headline)
    static let body = HITFont.inter(17, .regular, relativeTo: .body)
    static let callout = HITFont.inter(16, .regular, relativeTo: .callout)
    static let calloutMedium = HITFont.inter(16, .medium, relativeTo: .callout)
    static let calloutBold = HITFont.inter(16, .bold, relativeTo: .callout)
    static let subheadline = HITFont.inter(15, .regular, relativeTo: .subheadline)
    static let subheadlineMedium = HITFont.inter(15, .medium, relativeTo: .subheadline)
    static let subheadlineSemibold = HITFont.inter(15, .semibold, relativeTo: .subheadline)
    static let footnote = HITFont.inter(13, .regular, relativeTo: .footnote)
    /// Captions scale with caption2's metrics, which never shrink below the default size: relative to caption they fell
    /// to 9.7 pt at the smallest text size (brief 99: captions and meta lines never below 11 pt). Above the default the
    /// two grow alike (XL 14.2 against 14.0).
    static let caption = HITFont.inter(12, .regular, relativeTo: .caption2)
    static let captionBold = HITFont.inter(12, .bold, relativeTo: .caption2)
    static let caption2 = HITFont.inter(11, .regular, relativeTo: .caption2)
    static let caption2Semibold = HITFont.inter(11, .semibold, relativeTo: .caption2)
    /// Button and chip labels.
    static let control = HITFont.inter(15, .semibold, relativeTo: .subheadline)
    #endif
    /// Sheet and popout titles: fixed semibold 17.
    static let title = HITFont.inter(17, .semibold)
    /// Naming a task in the quick-add card: fixed bold 14 (George's spec).
    /// The quick-add card's title field: one step above `body` (the ratio of 14 pt to 12 pt), bold, so the
    /// task being typed reads larger than the tasks in the list behind it. Fixed size, like `title`.
    /// iPhone 19 (20 until build 13, a step down with the list rows' titles); the Mac stays at 15, which
    /// George chose after finding 14 too small.
    #if os(macOS)
    static let taskName = HITFont.inter(15, .bold)
    #else
    static let taskName = HITFont.inter(19, .bold)
    #endif
    /// A task's title in a list row (`TaskRow`), with `taskTitleTracking`, over its second line (`MetaItem`) in
    /// `taskMeta`. Round 15 (brief 67), measured against George's target, Todoist's Mac row (the system font,
    /// SF Pro, 14 over 12, drawn without font smoothing): Inter 14 regular spans the target's line to the pixel
    /// with no extra tracking, its x-height 2% taller and its ascenders 1.5% shorter; Inter 12 spans the target's
    /// date to the pixel. The Mac's rows were `body` (13) over `caption` (10). iPhone: 17 over 13 with build 13's
    /// −0.3 tracking, the sizes the Duo's outer display has used since brief 63 and George called solid; rows
    /// were 16 over 12 (17 until build 13: "a little too large", the kerning "too much, by like a pixel").
    #if os(macOS)
    static let taskTitleSize: CGFloat = 14
    static let taskTitleTracking: CGFloat = 0
    static let taskMetaSize: CGFloat = 12
    #else
    static let taskTitleSize: CGFloat = 17
    static let taskTitleTracking: CGFloat = -0.3
    static let taskMetaSize: CGFloat = 13
    #endif
    static let taskTitle = HITFont.inter(taskTitleSize, .regular, relativeTo: .body)
    /// Relative to caption2, as `caption`: at the smallest text size it stays 13 (relative to caption it fell to 10.7).
    static let taskMeta = HITFont.inter(taskMetaSize, .regular, relativeTo: taskMetaStyle)
    static let taskMetaStyle: Font.TextStyle = .caption2
    /// Beside the upright island (the iPhone Duo's outer display, brief 63) rows were a step larger than on
    /// other iPhones; since round 15 every iPhone uses that step, so the two are one.
    static let taskTitleSide = taskTitle
    static let taskMetaSide = taskMeta

    /// A row's title where the island stands (`\.listIslandPlacement`), chosen by where the island is, never by
    /// device model. Since round 15 both placements give the same font; the rows keep asking, so a side size
    /// can come back in one line here.
    static func taskTitle(for placement: IslandPlacement) -> Font {
        placement.isSide ? taskTitleSide : taskTitle
    }

    /// A row's meta line where the island stands, as `taskTitle(for:)`.
    static func taskMeta(for placement: IslandPlacement) -> Font {
        placement.isSide ? taskMetaSide : taskMeta
    }
    /// Section headers above a group of rows or fields.
    static let sectionHeader = caption2Semibold
    /// A task list's section headers ("Overdue", "Nov 1, Sunday", "Priority 1"), applied by `taskSectionHeader`.
    /// Mac: the rows' title size, bold, as the target's "Overdue" (Inter 14 bold matches its ink within 2%).
    /// iPhone: semibold, a step under the rows' title, as it was under 16 pt rows.
    #if os(macOS)
    static let listSectionHeaderSize: CGFloat = 14
    static let listSectionHeader = HITFont.inter(listSectionHeaderSize, .bold, relativeTo: .headline)
    #else
    static let listSectionHeaderSize: CGFloat = 16
    static let listSectionHeader = HITFont.inter(listSectionHeaderSize, .semibold, relativeTo: .subheadline)
    #endif
    /// The largest text size a dense control grows to (round 34, brief 173): what a person reads (a task's name and
    /// notes, a row's date and Group line, a Settings row, a section's header) grows through the largest size, but a
    /// control a person only operates, packed where it cannot grow without breaking (Upcoming's week strip and header,
    /// the Week layout, the theme grid, the Flipboard's tiles, quick add's chips, the task card's pills and sub-task
    /// rows), stops here: `.dynamicTypeSize(...HITType.controlSizeCap)` on the smallest container that holds it.
    /// The first accessibility size, because it is the largest at which the iPhone's pictures of every one of those
    /// still held (169's and the supervisor's, at XXXL, AX1, AX2, AX3 and AX5); from AX2 on they broke inside words
    /// ("Graphit/e"), showed "…" where the days' numbers were, and cut their pills.
    static let controlSizeCap: DynamicTypeSize = .accessibility1
    /// Filter queries and other code-like text stay in the system mono; Inter has no mono cut.
    static let mono = Font.callout.monospaced()
    static let monoCaption = Font.caption.monospaced()
}

/// Colors the controls need beyond `Theme`. `onAccent`, `text` and `trackOff` follow the theme; the thumb,
/// danger and due colors are the same in every theme.
enum HITColor {
    /// Text and icons on an accent fill: near-black in every theme, so the accent reads as a light surface.
    static var onAccent: Color { Theme.palette.onAccent }
    /// Primary text on the theme's surfaces.
    static var text: Color { Theme.palette.text }
    /// Toggle track when off (the theme's separator).
    static var trackOff: Color { Theme.separator }
    /// Toggle thumb.
    static let thumb = Color(hex: "#F4F6FA")
    /// Destructive actions and invalid input: the P1 red.
    static let danger = Priority.p1.color

    // Due dates, the same everywhere (rows, chips, Upcoming): today green, tomorrow orange, later
    // purple, overdue red.
    static let dueToday = Color(hex: "#30A46C")
    static let dueTomorrow = Color(hex: "#F5A524")
    static let dueLater = Color(hex: "#B07CF5")
    static let dueOverdue = danger

    /// The color for a due date; nil (no date) is the secondary text color.
    static func due(_ date: Date?, hasTime: Bool = false, now: Date = Date(), calendar: Calendar = .current) -> Color {
        guard let date else { return Theme.secondaryText }
        if DueFormatter.isOverdue(date, hasTime: hasTime, isCompleted: false, now: now, calendar: calendar) { return dueOverdue }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ...0: return dueToday
        case 1: return dueTomorrow
        default: return dueLater
        }
    }
}

/// Motion. Six named roles, each quick and deliberate; pick by what is happening, never by feel:
///
/// | Role | Curve | For |
/// |---|---|---|
/// | `quick` | 100 ms ease-out | hover and press feedback |
/// | `standard` | 150 ms ease-in-out | state changes (selection, focus, enabled, expanding a row) |
/// | `enter` | 200 ms ease-out | something appearing (a toast, a popout, a revealed field) |
/// | `exit` | 150 ms ease-in | something leaving (a completed row sliding away, a toast expiring) |
/// | `emphasis` | spring, response 0.28, damping 0.8 | the moving parts: toggle thumb, segment highlight |
/// | `celebrate` | the check pop (scale 1.2 in 90 ms, spring settle) | the completion check only |
///
/// Nothing outside `celebrate` bounces or takes longer than 250 ms to arrive (`Role.arrival`). Each role
/// has a `(reduceMotion:)` variant: `quick`/`standard` become instant, `enter`/`exit`/`emphasis` a 100 ms
/// ease with no overshoot, `celebrate` nil (the check just swaps). Pass
/// `@Environment(\.accessibilityReduceMotion)`, or `HITEffects.calmMotion` (which adds the app's Reduce
/// Effects switch) for the larger movements.
enum HITMotion {
    enum Role: String, CaseIterable {
        case quick, standard, enter, exit, emphasis, celebrate

        var animation: Animation {
            switch self {
            case .quick: .easeOut(duration: 0.1)
            case .standard: .easeInOut(duration: 0.15)
            case .enter: .easeOut(duration: 0.2)
            case .exit: .easeIn(duration: 0.15)
            case .emphasis: .spring(response: SpringSpec.emphasis.response, dampingFraction: SpringSpec.emphasis.damping)
            case .celebrate: .spring(response: SpringSpec.celebrate.response, dampingFraction: SpringSpec.celebrate.damping)
            }
        }

        /// The calm stand-in under Reduce Motion (or Reduce Effects, for the larger movements).
        var reducedAnimation: Animation? {
            switch self {
            case .quick, .standard, .celebrate: nil
            case .enter, .exit, .emphasis: .easeOut(duration: 0.1)
            }
        }

        func animation(reduceMotion: Bool) -> Animation? { reduceMotion ? reducedAnimation : animation }

        /// Seconds until the animated value first reaches its target: the curve's duration, or for a
        /// spring the time to its first peak (emphasis arrives at ~233 ms and overshoots 1.5%, under half
        /// a point on a 30 pt move, so it reads as a firm stop rather than a bounce).
        var arrival: TimeInterval {
            switch self {
            case .quick: 0.1
            case .standard: 0.15
            case .enter: 0.2
            case .exit: 0.15
            case .emphasis: SpringSpec.emphasis.timeToPeak
            case .celebrate: Celebrate.totalDuration
            }
        }

        /// What the gallery and the README call it.
        var usage: String {
            switch self {
            case .quick: "100 ms · hover, press"
            case .standard: "150 ms · state changes"
            case .enter: "200 ms ease-out · appearing"
            case .exit: "150 ms ease-in · leaving"
            case .emphasis: "spring 0.28 / 0.8 · thumbs, highlights"
            case .celebrate: "the completion check"
            }
        }
    }

    /// Spring parameters, kept as numbers so tests can check them.
    struct SpringSpec {
        let response: Double
        let damping: Double

        static let emphasis = SpringSpec(response: 0.28, damping: 0.8)
        /// The check's settle after its pop: a little life, still under 15% overshoot.
        static let celebrate = SpringSpec(response: 0.3, damping: 0.62)
        /// The iPhone island's pill (`tabPill`): emphasis's response, damped harder so it settles without a
        /// visible bounce (0.5% overshoot, under half a point on a tab's 80 pt move).
        static let tabPill = SpringSpec(response: 0.28, damping: 0.86)
        /// Today's button in the bar turning over (`CardTurn`): on its edge after 120 ms, flat after 330, a hair past it and back.
        static let cardTurn = SpringSpec(response: 0.5, damping: 0.8)

        /// Time to the first peak of an underdamped spring: π / ω_d, with ω_0 = 2π / response.
        var timeToPeak: TimeInterval {
            let omega0 = 2 * Double.pi / response
            let omegaD = omega0 * (1 - damping * damping).squareRoot()
            return Double.pi / omegaD
        }

        /// The fraction it overshoots its target by: e^(-ζπ / √(1-ζ²)).
        var overshoot: Double { exp(-damping * Double.pi / (1 - damping * damping).squareRoot()) }
    }

    /// The completion check's pop (`TaskRow`, `TaskPopout`): up to `peakScale` fast, then a spring settle.
    /// Crisper than build 5's (1.15 over 100 ms, then 150 ms back), and a touch bigger.
    enum Celebrate {
        static let peakScale: CGFloat = 1.2
        static let popDuration: TimeInterval = 0.09
        static let settleDuration: TimeInterval = 0.24
        static var totalDuration: TimeInterval { popDuration + settleDuration }
    }

    static let quick = Role.quick.animation
    static let standard = Role.standard.animation
    static let enter = Role.enter.animation
    static let exit = Role.exit.animation
    static let emphasis = Role.emphasis.animation
    static let celebrate = Role.celebrate.animation

    static func quick(reduceMotion: Bool) -> Animation? { Role.quick.animation(reduceMotion: reduceMotion) }
    static func standard(reduceMotion: Bool) -> Animation? { Role.standard.animation(reduceMotion: reduceMotion) }
    static func enter(reduceMotion: Bool) -> Animation? { Role.enter.animation(reduceMotion: reduceMotion) }
    static func exit(reduceMotion: Bool) -> Animation? { Role.exit.animation(reduceMotion: reduceMotion) }
    static func emphasis(reduceMotion: Bool) -> Animation? { Role.emphasis.animation(reduceMotion: reduceMotion) }
    static func celebrate(reduceMotion: Bool) -> Animation? { Role.celebrate.animation(reduceMotion: reduceMotion) }

    // MARK: The iPhone island (brief 58, after George's Todoist recording)

    /// The selected tab's pill sliding to the tapped tab (`IslandPill`, by Core Animation): within 2% of its place in 200 ms,
    /// settled without a bounce. The icon and label of the new tab are lit in its first frame (round 43).
    static let tabPill = Animation.spring(response: SpringSpec.tabPill.response, dampingFraction: SpringSpec.tabPill.damping)
    /// Under Reduce Motion the pill jumps (nil: no animation).
    static func tabPill(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : tabPill }

    /// The pill's stretch along its travel: a little longer mid-way, back to its size as it arrives.
    enum TabPill {
        static let stretch: CGFloat = 1.1
        static let stretchDuration: TimeInterval = 0.09
        static let settleDuration: TimeInterval = 0.16
    }

    /// The iPhone screens on a change of tab (`MobileShell`): the incoming screen fades in over `duration` on top of the outgoing one,
    /// which stays as it was underneath and is taken away when it can't be seen any more; no slide, no scale (the Todoist frames
    /// show none). Quick at the start, and shorter than the 0.2 s it was until round 43: by then the new screen has been waited for
    /// already, while it was built. Reduce Motion: the same over `reducedDuration`.
    ///
    /// Until round 44 the new screen also rose 6 pt into place and the old one faded out. The rise took the page off the top
    /// safe area: it was drawn first 16 pt too low, its list 65 pt too short, and laid out again in every frame. And each layer of
    /// a page (its ground, its bar, the glass) was faded by itself, so that what the two pages have in common, the bar's buttons
    /// above all, lost half its light for a moment. As one picture (`compositingGroup`) over a page that stays it loses none.
    enum TabSwitch {
        static let duration: TimeInterval = 0.16
        static let reducedDuration: TimeInterval = 0.12
        /// The outgoing screen at the end of the change: as good as opaque, but not the 1 it starts from, or there would be nothing to
        /// animate and it would be gone in the first frame.
        static let heldOpacity = 0.999
    }

    static func tabSwitch(reduceMotion: Bool) -> Animation {
        .easeOut(duration: reduceMotion ? TabSwitch.reducedDuration : TabSwitch.duration)
    }

    /// The incoming screen must be the upper one (`zIndex`): the outgoing one is as opaque as before.
    static let tabSwitchTransition = AnyTransition.asymmetric(
        insertion: .opacity,
        removal: .modifier(active: HeldPage(isLeaving: true), identity: HeldPage(isLeaving: false)))

    /// A page that waits under the next one: seen, but neither tapped nor read out any more.
    struct HeldPage: ViewModifier {
        let isLeaving: Bool

        func body(content: Content) -> some View {
            content
                .opacity(isLeaving ? TabSwitch.heldOpacity : 1)
                .allowsHitTesting(!isLeaving)
                .accessibilityHidden(isLeaving)
        }
    }

    /// The celebrate keyframes: a fast pop to `Celebrate.peakScale`, then a spring settle back to 1.
    @KeyframesBuilder<CGFloat>
    static func celebrateKeyframes() -> some Keyframes<CGFloat> {
        SpringKeyframe(Celebrate.peakScale, duration: Celebrate.popDuration, spring: .snappy)
        SpringKeyframe(1.0, duration: Celebrate.settleDuration,
                       spring: Spring(response: SpringSpec.celebrate.response, dampingRatio: SpringSpec.celebrate.damping))
    }

    /// Build 5's name for `emphasis`, kept so code written against it still compiles.
    @available(*, deprecated, renamed: "emphasis")
    static var spring: Animation { emphasis }
    @available(*, deprecated, renamed: "emphasis(reduceMotion:)")
    static func spring(reduceMotion: Bool) -> Animation? { emphasis(reduceMotion: reduceMotion) }
}

extension View {
    /// The `celebrate` pop, played each time `trigger` changes. Only the completion check uses it; skip
    /// changing the trigger under Reduce Motion.
    ///
    ///     Image(systemName: "checkmark.circle.fill").hitCelebratePop(trigger: pops)
    func hitCelebratePop<T: Equatable>(trigger: T) -> some View {
        keyframeAnimator(initialValue: CGFloat(1), trigger: trigger) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            HITMotion.celebrateKeyframes()
        }
    }
}

extension Color {
    /// This color with each sRGB channel scaled by `1 - fraction` (0.08 = 8% darker). Opacity is kept.
    func darkened(by fraction: Double) -> Color {
        let r = resolve(in: EnvironmentValues())
        let k = Float(max(0, 1 - fraction))
        return Color(Color.Resolved(colorSpace: .sRGB, red: r.red * k, green: r.green * k, blue: r.blue * k, opacity: r.opacity))
    }
}
