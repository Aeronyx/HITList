import SwiftUI

/// The dot that says an update waits: small, orange, still. On the gear everywhere (`SettingsGearButton`), and on the Mac at the end of
/// the sidebar's Settings row (`AppUpdateDot`).
struct AppUpdateMark: View {
    static let diameter: CGFloat = 8
    static let color = HITColor.dueTomorrow
    /// What VoiceOver adds to "Settings".
    static let words = "An update is out"

    /// Whether the gear has one: from the moment an update is out until it is in, whatever was said to the card.
    @MainActor static var isShown: Bool { AppUpdate.shared?.state.isNone == false }

    var body: some View {
        Circle().fill(Self.color).frame(width: Self.diameter, height: Self.diameter)
            .accessibilityHidden(true)
    }
}

#if os(macOS)
/// Brief 186's dot: at the trailing end of the sidebar's Settings row while an update is ready or out.
/// A control of its own: its click opens a small card anchored to it, never Settings. Still at rest: no pulse, no glow.
struct AppUpdateDot: View {
    let state: AppUpdateState
    let running: AppBuild
    var problem: AppUpdateProblem?
    var act: () -> Void = {}
    /// The card opened: the last click's problem is not said again (`AppUpdate.cardOpened`).
    var opened: () -> Void = {}
    @State private var showsCard = false

    static let diameter = AppUpdateMark.diameter
    /// The hit area around the dot: a 20 pt square, as the sidebar's other small controls.
    static let target: CGFloat = 20

    var body: some View {
        Button {
            opened()
            showsCard = true
        } label: {
            AppUpdateMark()
                .frame(width: Self.target, height: Self.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(AppUpdateWords.dotLabel(state, running: running))
        .accessibilityLabel(AppUpdateWords.dotLabel(state, running: running))
        .accessibilityHint("Opens a card about the update")
        .accessibilityIdentifier("sidebar-update-dot")
        .popover(isPresented: $showsCard, arrowEdge: .trailing) {
            AppUpdateCard(state: state, running: running, problem: problem, act: act)
                .frame(width: AppUpdateCard.width)
                .presentationBackground(Theme.elevated)
                .preferredColorScheme(.dark)
        }
    }
}

/// The dot's card: the sentence, what it means, and the one button (Update and Restart, Open TestFlight or Open App
/// Store). When the button could not do its work, the reason is the card's last line.
struct AppUpdateCard: View {
    let state: AppUpdateState
    let running: AppBuild
    var problem: AppUpdateProblem?
    var act: () -> Void

    static let width: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.m) {
            VStack(alignment: .leading, spacing: HITSpacing.xs) {
                Text(AppUpdateWords.title(state, running: running))
                    .font(HITType.headline)
                    .foregroundStyle(HITColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("update-card-title")
                Text(AppUpdateWords.detail(state))
                    .font(HITType.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let button = AppUpdateWords.button(state) {
                Button(button, action: act)
                    .buttonStyle(.hitPrimary)
                    .accessibilityIdentifier("update-card-button")
            }
            if let problem, let version = AppUpdateWords.versionText(state, running: running) {
                Text(problem.sentence(version: version))
                    .font(HITType.caption)
                    .foregroundStyle(problem == .typing ? Theme.secondaryText : HITColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("update-card-problem")
            }
        }
        .padding(HITSpacing.l)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.elevated)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("update-card")
    }
}

/// The live dot: what `AppUpdate.shared` says, and its actions.
struct AppUpdateLiveDot: View {
    var body: some View {
        if let update = AppUpdate.shared, !update.state.isNone {
            AppUpdateDot(state: update.state, running: AppUpdate.runningBuild, problem: update.shownProblem, act: { update.act() },
                         opened: { update.cardOpened() })
        }
    }
}
#endif

/// The row at the top of Settings, on the iPhone's first screen and on every page of the Mac's: nothing when there is nothing;
/// otherwise the card's words and its button, until the update is in. No switch, no "Check now": nothing here is a setting.
struct AppUpdateRow: View {
    let state: AppUpdateState
    let running: AppBuild
    var problem: AppUpdateProblem?
    var act: () -> Void

    var body: some View {
        if !state.isNone {
            VStack(alignment: .leading, spacing: 0) {
                HITMenuRow(AppUpdateWords.cardTitle(state, running: running), subtitle: AppUpdateWords.detail(state),
                           systemImage: "arrow.down.circle.fill", iconTint: AppUpdateMark.color, trailing: {
                    Button(AppUpdateWords.update, action: act)
                        .buttonStyle(HITButtonStyle(.primary, size: .small))
                        .fixedSize()
                        .accessibilityIdentifier("settings-update-button")
                })
                if let problem, let version = AppUpdateWords.versionText(state, running: running) {
                    Text(problem.sentence(version: version))
                        .font(HITType.caption)
                        .foregroundStyle(problem == .typing ? Theme.secondaryText : HITColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, HITRowMetrics.titleInset)
                        .padding(.horizontal, HITSpacing.l)
                        .padding(.bottom, HITSpacing.m)
                        .accessibilityIdentifier("settings-update-problem")
                }
            }
            .accessibilityIdentifier("settings-update")
        }
    }
}

/// The live row, a card of its own.
struct AppUpdateLiveRow: View {
    /// What it shows; the app's own unless a test gives one.
    var update: AppUpdate? = AppUpdate.shared

    var body: some View {
        if let update, !update.state.isNone {
            HITGroup {
                AppUpdateRow(state: update.state, running: AppUpdate.runningBuild, problem: update.shownProblem, act: { update.act() })
            }
            // As the dot's card does when it opens (round 3): Settings shows the row afresh.
            .onAppear { update.cardOpened() }
        }
    }
}

extension AppUpdate {
    /// This process's own build.
    static var runningBuild: AppBuild { AppBuild(version: AppInfo.version, build: Int(AppInfo.build) ?? 0) }
}

extension View {
    /// The update's dot at a gear's shoulder, where the glyph is a view of ours (the Mac's toolbar pill, the Duo's title row).
    func updateMark(_ isShown: Bool) -> some View {
        overlay(alignment: .topTrailing) {
            if isShown { AppUpdateMark().offset(x: AppUpdateMark.overhang, y: -AppUpdateMark.overhang) }
        }
    }
}

extension AppUpdateMark {
    /// How far it stands out over the glyph's corner.
    static let overhang: CGFloat = 2

    #if os(iOS)
    /// `glyph` with the dot at its shoulder, drawn into the image: the system's toolbar group draws an item's image and nothing laid
    /// over it. The image grows by the overhang on every side, and its alignment rectangle stays where it was, so the pill keeps its
    /// width. A hair of the gear is cut away round the dot, as iOS cuts its own badges free.
    static func marked(_ glyph: UIImage, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let insets = glyph.alignmentRectInsets
        let size = CGSize(width: glyph.size.width + 2 * overhang, height: glyph.size.height + 2 * overhang)
        let ink = CGRect(x: overhang, y: overhang, width: glyph.size.width, height: glyph.size.height)
        let dot = CGRect(x: ink.maxX - diameter + overhang, y: ink.minY - overhang, width: diameter, height: diameter)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            glyph.draw(in: ink)
            renderer.cgContext.setBlendMode(.clear)
            renderer.cgContext.fillEllipse(in: dot.insetBy(dx: -1.5, dy: -1.5))
            renderer.cgContext.setBlendMode(.normal)
            renderer.cgContext.setFillColor(UIColor(color).cgColor)
            renderer.cgContext.fillEllipse(in: dot)
        }
        return image.withRenderingMode(.alwaysOriginal)
            .withAlignmentRectInsets(UIEdgeInsets(top: insets.top + overhang, left: insets.left + overhang,
                                                  bottom: insets.bottom + overhang, right: insets.right + overhang))
    }
    #endif
}
